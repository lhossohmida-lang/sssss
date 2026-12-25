import 'package:drift/drift.dart';

import '../auth/account_provisioner.dart';
import '../auth/auth_gateway.dart';
import '../auth/credentials.dart';
import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'enums.dart';
import 'phone.dart';
import 'setting_keys.dart';
import 'sms_kind_policy.dart';
import 'sms_templates.dart';

/// حساب دخول أُنشئ للتو: بياناته تُعرض للمدير مرة واحدة وتُرسل برسالة.
class ProvisionedAccount {
  const ProvisionedAccount({
    required this.accountId,
    required this.email,
    required this.password,
    required this.created,
    this.smsQueued = false,
    this.pending = false,
    this.name = '',
  });

  /// اسم صاحب الحساب (اسم دخوله).
  final String name;

  final String accountId;
  final String email;

  /// كلمة السر المؤقتة؛ فارغة إن كان الحساب موجوداً من قبل ولم يُنشأ جديد.
  final String password;

  /// `false` إن رُبط بحساب موجود (وليّ له أبناء سابقون بنفس الهاتف).
  final bool created;

  /// هل وُضعت رسالة بيانات الدخول في طابور الإرسال؟
  final bool smsQueued;

  /// `true`: لا إنترنت الآن، فحُفظ كل شيء محلياً ويُنشأ الحساب على الخادم (أو تُغيَّر كلمة سره)
  /// وتُرسل رسالته وحدها عند عودة الاتصال. كلمة السر المعروضة هي التي ستُعتمد.
  final bool pending;
}

/// نتيجة معالجة طابور الحسابات المنتظرة.
class PendingAccountsReport {
  const PendingAccountsReport({this.done = 0, this.left = 0, this.blocked = 0});

  final int done;
  final int left;
  final int blocked;
}

/// نتيجة تحويل الحسابات القائمة إلى الدخول بالاسم.
class NameLoginReport {
  const NameLoginReport({
    this.staff = const [],
    this.students = const [],
    this.skipped = const [],
  });

  /// أساتذة وعمال صار دخولهم بالاسم بكلمات سرهم نفسها.
  final List<String> staff;

  /// تلاميذ أُنشئ لكلٍّ منهم حساب باسمه، مع كلمة سره الجديدة (تُعرض مرة واحدة).
  final List<({String name, String password})> students;

  /// من لم يُحوَّل وسببه.
  final List<String> skipped;
}

/// إنشاء حسابات الدخول لأصحابها (أستاذ، عامل، تلميذ): بريد من الاسم، كلمة سر عشوائية، صف في
/// `user_accounts`، ورسالة SMS إلى الهاتف تحملهما (إجابة ب1، وR28).
class AccountService {
  AccountService(this.db, this.writer, this.provisioner);

  final AppDatabase db;
  final SyncWriter writer;
  final AccountProvisioner provisioner;

  /// حقل الهاتف في أخطاء التحقق.
  static const String fieldPhone = 'phone';

  /// حقل الاسم في أخطاء التحقق.
  static const String fieldName = 'name';

  /// يتحقق من هاتف الرسائل، أو يرمي [ValidationException]. لا يلزم أن يكون فريداً (R29).
  static void checkPhone(String phone) {
    if (!PhoneNumbers.isValid(phone)) {
      throw ValidationException.field(
        fieldPhone,
        'رقم الهاتف يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام',
      );
    }
  }

  static const String _create = 'create';
  static const String _reset = 'reset';

  /// الحساب الحي صاحب هذا البريد، أو `null`. يشمل حساباً أُنشئ دون إنترنت ولم يصل الخادم بعد.
  Future<UserAccountRow?> findByEmail(String email) async {
    final row =
        await (db.select(db.userAccounts)
              ..where((t) => t.email.equals(email) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (row != null) return row;
    final pending = await _pendingCreate(email);
    if (pending == null) return null;
    return UserAccountRow(
      id: pending.id,
      createdAt: pending.createdAt,
      updatedAt: pending.createdAt,
      email: pending.email,
      role: pending.role,
      entityId: pending.entityId,
      displayName: pending.displayName,
      mustChangePassword: true,
    );
  }

  Future<PendingAccountRow?> _pendingCreate(String email) =>
      (db.select(db.pendingAccounts)
            ..where((t) => t.email.equals(email) & t.kind.equals(_create))
            ..limit(1))
          .getSingleOrNull();

  /// عدد الحسابات التي تنتظر الخادم (للعرض).
  Stream<int> watchPendingCount() => db.pendingAccounts.count().watchSingle();

  /// ينشئ حساباً دخوله باسم صاحبه [displayName]، وتُرسل بياناته إلى [phone].
  ///
  /// يرمي [ValidationException] إن كان الهاتف غير صالح أو للاسم حساب قائم. الاتصال الخارجي
  /// (إنشاء المستخدم) يتم قبل الكتابة المحلية، فإن فشلت الكتابة بقي مستخدم بلا صف محلي، ويُعاد
  /// إنشاؤه بإعادة المحاولة.
  Future<ProvisionedAccount> create({
    required UserRole role,
    required String entityId,
    required String displayName,
    required String phone,
  }) async {
    checkPhone(phone);
    final credentials = LoginCredentials.generateFor(displayName);
    final existing = await findByEmail(credentials.email);
    if (existing != null) {
      // حساب أُنشئ ثم تعذّرت كتابة صاحبه (تسجيل لم يكتمل): تعاد المحاولة فيُربط به.
      if (existing.role == role.code && await _isOrphan(existing)) {
        return _adopt(existing, entityId, displayName.trim(), phone);
      }
      throw ValidationException.field(
        fieldName,
        'يوجد حساب دخول بهذا الاسم من قبل',
      );
    }

    final requestedId = writer.newId();
    final String accountId;
    try {
      accountId = await provisioner.provision(
        email: credentials.email,
        password: credentials.password,
        role: role,
        id: requestedId,
      );
    } on AuthFailureException catch (e) {
      if (e.failure != AuthFailure.network) rethrow;
      // دون إنترنت: يُحفظ الحساب محلياً بمعرّفه المطلوب، ويُنشأ على الخادم بعد عودة الاتصال.
      await db
          .into(db.pendingAccounts)
          .insert(
            PendingAccountsCompanion.insert(
              id: requestedId,
              kind: _create,
              email: credentials.email,
              password: credentials.password,
              role: role.code,
              entityId: Value(entityId),
              displayName: Value(displayName),
              createdAt: writer.now(),
            ),
          );
      return ProvisionedAccount(
        name: displayName,
        accountId: requestedId,
        email: credentials.email,
        password: credentials.password,
        created: true,
        pending: true,
      );
    }
    final message = await _message(
      SmsTemplateKeys.accountCreated,
      name: displayName,
      credentials: credentials,
    );
    var smsQueued = false;
    await db.transaction(() async {
      final now = writer.now();
      await writer.save(
        db.userAccounts,
        UserAccountsCompanion.insert(
          id: accountId,
          createdAt: now,
          updatedAt: now,
          email: credentials.email,
          role: role.code,
          entityId: Value(entityId),
          displayName: Value(displayName),
          mustChangePassword: const Value(true),
        ),
        key: {'id': accountId},
      );
      smsQueued = await _queueSms(
        accountId,
        phone,
        message,
        SmsTemplateKeys.accountCreated,
      );
    });
    return ProvisionedAccount(
      name: displayName,
      accountId: accountId,
      email: credentials.email,
      password: credentials.password,
      created: true,
      smsQueued: smsQueued,
    );
  }

  /// هل الحساب بلا صفّ صاحب أصلاً (لا حيّ ولا محذوف)؟
  Future<bool> _isOrphan(UserAccountRow account) async {
    final entityId = account.entityId;
    final table = switch (UserRole.fromCode(account.role)) {
      UserRole.teacher => 'teachers',
      UserRole.worker => 'workers',
      UserRole.parent => 'parents',
      UserRole.owner => null,
    };
    if (entityId == null || table == null) return false;
    final row = await db
        .customSelect(
          'SELECT 1 FROM $table WHERE id = ?',
          variables: [Variable<String>(entityId)],
          readsFrom: {db.teachers, db.workers, db.parents},
        )
        .getSingleOrNull();
    return row == null;
  }

  /// يربط حساباً بلا صاحب بصاحبه الجديد بكلمة سر جديدة ورسالة واحدة صحيحة.
  Future<ProvisionedAccount> _adopt(
    UserAccountRow existing,
    String entityId,
    String name,
    String phone,
  ) async {
    // رسالة قديمة بلا مفتاح حساب: تُعرف باسمه في نصها.
    final stale =
        await (db.select(db.smsQueue)..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.status.equals(SmsStatus.pending.code) &
                  t.kind.equals(SmsTemplateKeys.accountCreated) &
                  t.phone.equals(PhoneNumbers.toInternational(phone)) &
                  t.message.contains(name),
            ))
            .get();
    for (final message in stale) {
      await writer.softDelete(db.smsQueue, key: {'id': message.id});
    }
    await _dropLoginSms(existing.id);
    final waiting = await _pendingCreate(existing.email);
    if (waiting != null) {
      await (db.update(db.pendingAccounts)
            ..where((t) => t.id.equals(waiting.id)))
          .write(PendingAccountsCompanion(entityId: Value(entityId)));
      return ProvisionedAccount(
        name: name,
        accountId: waiting.id,
        email: waiting.email,
        password: waiting.password,
        created: true,
        pending: true,
      );
    }
    await writer.patch(
      db.userAccounts,
      key: {'id': existing.id},
      values: {'entity_id': entityId, 'display_name': name},
    );
    final reset = await resetPassword(existing.id);
    var smsQueued = reset.smsQueued;
    // صاحب الحساب لم يُكتب بعد، فلا يُعرف هاتفه من جدوله.
    if (!reset.pending && !smsQueued) {
      smsQueued = await _queueSms(
        existing.id,
        phone,
        await _message(
          SmsTemplateKeys.accountCreated,
          name: name,
          credentials: GeneratedCredentials(
            email: existing.email,
            password: reset.password,
          ),
        ),
        SmsTemplateKeys.accountCreated,
      );
    }
    return ProvisionedAccount(
      name: name,
      accountId: existing.id,
      email: existing.email,
      password: reset.password,
      created: true,
      smsQueued: smsQueued,
      pending: reset.pending,
    );
  }

  /// يولّد كلمة سر جديدة لحساب ويرسلها لصاحبه، ويجعله يغيّرها عند الدخول.
  Future<ProvisionedAccount> resetPassword(String accountId) async {
    final password = LoginCredentials.generatePassword();
    // حساب لم يصل الخادم بعد: تتغير كلمة السر التي سيُنشأ بها.
    final waiting =
        await (db.select(db.pendingAccounts)
              ..where((t) => t.id.equals(accountId) & t.kind.equals(_create)))
            .getSingleOrNull();
    if (waiting != null) {
      await (db.update(db.pendingAccounts)
            ..where((t) => t.id.equals(accountId)))
          .write(PendingAccountsCompanion(password: Value(password)));
      return ProvisionedAccount(
        name: waiting.displayName,
        accountId: accountId,
        email: waiting.email,
        password: password,
        created: false,
        pending: true,
      );
    }
    final account =
        await (db.select(db.userAccounts)
              ..where((t) => t.id.equals(accountId) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (account == null) {
      throw ArgumentError.value(accountId, 'accountId', 'حساب غير موجود');
    }
    final phone = await _phoneOf(account);
    try {
      await provisioner.resetPassword(accountId: accountId, password: password);
    } on AuthFailureException catch (e) {
      if (e.failure != AuthFailure.network) rethrow;
      await db
          .into(db.pendingAccounts)
          .insertOnConflictUpdate(
            PendingAccountsCompanion.insert(
              id: accountId,
              kind: _reset,
              email: account.email,
              password: password,
              role: account.role,
              entityId: Value(account.entityId),
              displayName: Value(account.displayName),
              createdAt: writer.now(),
            ),
          );
      await writer.patch(
        db.userAccounts,
        key: {'id': accountId},
        values: {'must_change_password': 1},
      );
      return ProvisionedAccount(
        name: account.displayName,
        accountId: accountId,
        email: account.email,
        password: password,
        created: false,
        pending: true,
      );
    }
    final message = await _message(
      SmsTemplateKeys.passwordReset,
      name: account.displayName,
      credentials: GeneratedCredentials(
        email: account.email,
        password: password,
      ),
    );
    var smsQueued = false;
    await db.transaction(() async {
      await writer.patch(
        db.userAccounts,
        key: {'id': accountId},
        values: {'must_change_password': 1},
      );
      if (phone != null) {
        smsQueued = await _queueSms(
          accountId,
          phone,
          message,
          SmsTemplateKeys.passwordReset,
        );
      }
    });
    return ProvisionedAccount(
      name: account.displayName,
      accountId: accountId,
      email: account.email,
      password: password,
      created: false,
      smsQueued: smsQueued,
    );
  }

  /// ينشئ على الخادم ما أُنشئ دون إنترنت (ويغيّر كلمات السر المنتظرة)، بالترتيب. يتوقف عند أول
  /// انقطاع ويُعاد بعد الجولة التالية؛ والرفض النهائي (البريد مستعمل) يُعلَّم ولا يُعاد.
  /// تستدعيه المزامنة بعد كل جولة ناجحة.
  Future<PendingAccountsReport> processPending() async {
    final rows =
        await (db.select(db.pendingAccounts)
              ..where((t) => t.blocked.equals(false))
              ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
            .get();
    var done = 0;
    var blocked = 0;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      try {
        if (row.kind == _create) {
          await _finishCreate(row);
        } else {
          await _finishReset(row);
        }
        done++;
      } on AuthFailureException catch (e) {
        final permanent = e.failure != AuthFailure.network;
        await (db.update(
          db.pendingAccounts,
        )..where((t) => t.id.equals(row.id))).write(
          PendingAccountsCompanion(
            attempts: Value(row.attempts + 1),
            lastError: Value(e.message),
            blocked: Value(permanent),
          ),
        );
        if (permanent) {
          blocked++;
          continue;
        }
        return PendingAccountsReport(
          done: done,
          left: rows.length - i,
          blocked: blocked,
        );
      }
    }
    return PendingAccountsReport(done: done, blocked: blocked);
  }

  Future<void> _finishCreate(PendingAccountRow row) async {
    final accountId = await provisioner.provision(
      email: row.email,
      password: row.password,
      role: UserRole.fromCode(row.role),
      id: row.id,
    );
    final message = await _message(
      SmsTemplateKeys.accountCreated,
      name: row.displayName,
      credentials: GeneratedCredentials(
        email: row.email,
        password: row.password,
      ),
    );
    await db.transaction(() async {
      final now = writer.now();
      await writer.save(
        db.userAccounts,
        UserAccountsCompanion.insert(
          id: accountId,
          createdAt: now,
          updatedAt: now,
          email: row.email,
          role: row.role,
          entityId: Value(row.entityId),
          displayName: Value(row.displayName),
          mustChangePassword: const Value(true),
        ),
        key: {'id': accountId},
      );
      // خادم أعاد معرّفاً غير المطلوب: يُصحَّح ربط صاحب الحساب به.
      if (accountId != row.id) {
        final owners = <TableInfo<Table, Object?>>[
          db.parents,
          db.teachers,
          db.workers,
        ];
        for (final table in owners) {
          final linked = await db
              .customSelect(
                'SELECT id FROM ${table.actualTableName} '
                'WHERE auth_user_id = ?',
                variables: [Variable<String>(row.id)],
                readsFrom: {table},
              )
              .get();
          for (final owner in linked) {
            await writer.patch(
              table,
              key: {'id': owner.read<String>('id')},
              values: {'auth_user_id': accountId},
            );
          }
        }
      }
      final phone = await _phoneFor(row.role, row.entityId);
      if (phone != null) {
        await _queueSms(row.id, phone, message, SmsTemplateKeys.accountCreated);
      }
      await (db.delete(
        db.pendingAccounts,
      )..where((t) => t.id.equals(row.id))).go();
    });
  }

  Future<void> _finishReset(PendingAccountRow row) async {
    await provisioner.resetPassword(accountId: row.id, password: row.password);
    final message = await _message(
      SmsTemplateKeys.passwordReset,
      name: row.displayName,
      credentials: GeneratedCredentials(
        email: row.email,
        password: row.password,
      ),
    );
    await db.transaction(() async {
      final phone = await _phoneFor(row.role, row.entityId);
      if (phone != null) {
        await _queueSms(row.id, phone, message, SmsTemplateKeys.passwordReset);
      }
      await (db.delete(
        db.pendingAccounts,
      )..where((t) => t.id.equals(row.id))).go();
    });
  }

  /// يعطّل الحساب (حذف ناعم): لا يدخل صاحبه بعد الآن. حساب دخوله بالاسم يُنقل أولاً إلى عنوان
  /// معطَّل، فيُتاح الاسم لغيره.
  Future<bool> disable(String accountId) async {
    final account = await (db.select(
      db.userAccounts,
    )..where((t) => t.id.equals(accountId))).getSingleOrNull();
    if (account != null && LoginCredentials.isNameEmail(account.email)) {
      await writer.patch(
        db.userAccounts,
        key: {'id': accountId},
        values: {'email': 'x-$accountId@${LoginCredentials.disabledDomain}'},
      );
    }
    await _dropLoginSms(accountId);
    return writer.softDelete(db.userAccounts, key: {'id': accountId});
  }

  /// يعطّل حسابات صاحبٍ حُذف ([entityId] صفّه)، ويلغي ما ينتظر الخادم منها، فيُتاح اسمه.
  /// [onlyNameLogin]: تبقى الحسابات القديمة التي دخولها بالهاتف.
  Future<void> release(String entityId, {bool onlyNameLogin = false}) async {
    await (db.delete(
      db.pendingAccounts,
    )..where((t) => t.entityId.equals(entityId) & t.kind.equals(_create))).go();
    final accounts = await (db.select(
      db.userAccounts,
    )..where((t) => t.entityId.equals(entityId) & t.deletedAt.isNull())).get();
    for (final account in accounts) {
      if (onlyNameLogin && !LoginCredentials.isNameEmail(account.email)) {
        continue;
      }
      await disable(account.id);
    }
  }

  /// يتبع اسمُ الدخول اسمَ صاحب الحساب بعد تعديله: [entityId] صفّه (أستاذ أو عامل أو وليّ تلميذ).
  /// حساب لم يُحوَّل بعد (دخوله بالهاتف) يتغيّر اسمه المعروض فقط.
  Future<void> rename(String entityId, String name) async {
    final trimmed = name.trim();
    final waiting =
        await (db.select(db.pendingAccounts)..where(
              (t) => t.entityId.equals(entityId) & t.kind.equals(_create),
            ))
            .getSingleOrNull();
    if (waiting != null) {
      await (db.update(
        db.pendingAccounts,
      )..where((t) => t.id.equals(waiting.id))).write(
        PendingAccountsCompanion(
          displayName: Value(trimmed),
          email: Value(
            LoginCredentials.isNameEmail(waiting.email)
                ? LoginCredentials.emailForName(trimmed)
                : waiting.email,
          ),
        ),
      );
    }
    final account =
        await (db.select(db.userAccounts)
              ..where((t) => t.entityId.equals(entityId) & t.deletedAt.isNull())
              ..limit(1))
            .getSingleOrNull();
    if (account == null) return;
    final email = LoginCredentials.isNameEmail(account.email)
        ? LoginCredentials.emailForName(trimmed)
        : account.email;
    if (email == account.email && account.displayName == trimmed) return;
    await _setLogin(account, email, trimmed);
  }

  /// يكتب بريد الدخول واسم الحساب، وبريد صفّ صاحبه.
  Future<void> _setLogin(
    UserAccountRow account,
    String email,
    String name,
  ) async {
    await db.transaction(() async {
      await writer.patch(
        db.userAccounts,
        key: {'id': account.id},
        values: {'email': email, 'display_name': name},
      );
      final entityId = account.entityId;
      if (entityId == null || email == account.email) return;
      final TableInfo<Table, Object?>? table = switch (UserRole.fromCode(
        account.role,
      )) {
        UserRole.teacher => db.teachers,
        UserRole.worker => db.workers,
        UserRole.parent => db.parents,
        UserRole.owner => null,
      };
      if (table != null) {
        await writer.patch(
          table,
          key: {'id': entityId},
          values: {'email': email},
        );
      }
    });
  }

  /// يحوّل الحسابات القائمة إلى الدخول بالاسم (R28): الأساتذة والعمال بكلمات سرهم نفسها، وكل
  /// تلميذ بحساب خاص باسمه وكلمة سر جديدة، وتُعطَّل الحسابات المشتركة القديمة التي لم يبقَ لها
  /// تلميذ. لا يمس صاحب المدرسة. آمن عند إعادة تشغيله.
  Future<NameLoginReport> convertToNameLogin() async {
    if (!await provisioner.supportsNameLogin()) {
      throw ValidationException.field(
        fieldName,
        'الخادم لم يُحدَّث بعد للدخول بالاسم، أو لا اتصال. أعد المحاولة لاحقاً.',
      );
    }
    final staff = <String>[];
    final students = <({String name, String password})>[];
    final skipped = <String>[];

    final accounts =
        await (db.select(db.userAccounts)..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.role.isIn([UserRole.teacher.code, UserRole.worker.code]),
            ))
            .get();
    for (final account in accounts) {
      if (LoginCredentials.phoneOfEmail(account.email) == null) continue;
      final table = account.role == UserRole.teacher.code
          ? 'teachers'
          : 'workers';
      final owner = await db
          .customSelect(
            'SELECT name FROM $table WHERE id = ? AND deleted_at IS NULL',
            variables: [Variable<String>(account.entityId ?? '')],
            readsFrom: {db.teachers, db.workers},
          )
          .getSingleOrNull();
      if (owner == null) continue;
      final name = owner.read<String>('name').trim();
      final email = LoginCredentials.emailForName(name);
      if (await findByEmail(email) != null) {
        skipped.add('$name: يوجد حساب آخر بهذا الاسم');
        continue;
      }
      await _setLogin(account, email, name);
      staff.add(name);
    }

    final rows =
        await (db.select(db.students)
              ..where((s) => s.deletedAt.isNull() & s.singleUse.equals(false))
              ..orderBy([
                (s) => OrderingTerm(expression: s.lastName),
                (s) => OrderingTerm(expression: s.firstName),
              ]))
            .get();
    final replaced = <String>{};
    for (final student in rows) {
      final name = '${student.firstName} ${student.lastName}'.trim();
      final email = LoginCredentials.emailForName(name);
      final parentId = student.parentAccountId;
      final existing = await findByEmail(email);
      if (existing != null) {
        if (existing.entityId != parentId) {
          skipped.add('$name: يوجد حساب آخر بهذا الاسم');
        }
        continue;
      }
      // تلميذ سُجِّل بلا وليّ ولا هاتف: لا حساب له عمداً، يدخل ببطاقته.
      if (parentId == null && student.parentPhone.isEmpty) continue;
      if (!PhoneNumbers.isValid(student.parentPhone)) {
        skipped.add('$name: رقم هاتفه غير صالح');
        continue;
      }
      final old = parentId == null
          ? null
          : await (db.select(
              db.parents,
            )..where((p) => p.id.equals(parentId))).getSingleOrNull();
      final newParent = writer.newId();
      final ProvisionedAccount account;
      try {
        account = await create(
          role: UserRole.parent,
          entityId: newParent,
          displayName: name,
          phone: student.parentPhone,
        );
      } on AuthFailureException catch (e) {
        skipped.add('$name: ${e.message}');
        continue;
      }
      await db.transaction(() async {
        await saveParent(
          id: newParent,
          phone: student.parentPhone,
          name: old?.name ?? name,
          account: account,
        );
        await writer.patch(
          db.students,
          key: {'id': student.id},
          values: {'parent_account_id': newParent},
        );
      });
      if (parentId != null) replaced.add(parentId);
      students.add((name: name, password: account.password));
    }
    for (final parentId in replaced) {
      final left =
          await (db.select(db.students)..where(
                (s) =>
                    s.parentAccountId.equals(parentId) & s.deletedAt.isNull(),
              ))
              .get();
      if (left.isNotEmpty) continue;
      final old =
          await (db.select(db.userAccounts)..where(
                (t) => t.entityId.equals(parentId) & t.deletedAt.isNull(),
              ))
              .get();
      for (final account in old) {
        await disable(account.id);
      }
    }
    return NameLoginReport(staff: staff, students: students, skipped: skipped);
  }

  /// صفّ صاحب حساب التلميذ: هاتف الرسائل واسم الوليّ وبريد الدخول.
  Future<void> saveParent({
    required String id,
    required String phone,
    required String name,
    required ProvisionedAccount account,
  }) => writer.save(
    db.parents,
    ParentsCompanion.insert(
      id: id,
      createdAt: 0,
      updatedAt: 0,
      phone: PhoneNumbers.normalize(phone),
      email: account.email,
      name: Value(name),
      authUserId: Value(account.accountId),
      deletedAt: const Value(null),
    ),
    key: {'id': id},
  );

  /// رقم هاتف صاحب الحساب من جدول دوره.
  Future<String?> _phoneOf(UserAccountRow account) =>
      _phoneFor(account.role, account.entityId);

  Future<String?> _phoneFor(String role, String? entityId) async {
    if (entityId == null) return null;
    final table = switch (UserRole.fromCode(role)) {
      UserRole.teacher => 'teachers',
      UserRole.worker => 'workers',
      UserRole.parent => 'parents',
      UserRole.owner => null,
    };
    if (table == null) return null;
    final row = await db
        .customSelect(
          'SELECT phone FROM $table WHERE id = ?',
          variables: [Variable<String>(entityId)],
          readsFrom: {db.teachers, db.workers, db.parents},
        )
        .getSingleOrNull();
    return row?.read<String>('phone');
  }

  Future<String> _message(
    String key, {
    required String name,
    required GeneratedCredentials credentials,
  }) async {
    final school =
        await (db.select(db.settings)..where(
              (t) =>
                  t.key.equals(SettingKeys.schoolName) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    final schoolName = school?.value.trim() ?? '';
    return SmsTemplateRenderer(db).render(key, {
      'name': name,
      'school': schoolName.isEmpty ? 'المدرسة' : schoolName,
      'phone': LoginCredentials.displayLogin(credentials.email, name: name),
      'email': credentials.email,
      'password': credentials.password,
    });
  }

  /// يضع الرسالة في الطابور، ويعيد `false` إن أوقف المدير هذا النوع فلم توضع.
  Future<bool> _queueSms(
    String accountId,
    String phone,
    String message,
    String kind,
  ) async {
    await _dropLoginSms(accountId);
    if (!await SmsKindPolicy(db, writer).isEnabled(kind)) return false;
    final stamp = writer.now();
    final id = writer.newId();
    await writer.save(
      db.smsQueue,
      SmsQueueCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        phone: PhoneNumbers.toInternational(phone),
        message: message,
        status: Value(SmsStatus.pending.code),
        kind: Value(kind),
        createdBy: Value(writer.actor().userId),
        eventKey: Value('$_loginSmsPrefix$accountId:$id'),
      ),
      key: {'id': id},
    );
    return true;
  }

  static const String _loginSmsPrefix = 'login:';

  /// ما لم يُرسل من رسائل دخول هذا الحساب يحمل كلمة سر لم تعد تصلح: يُلغى قبل الجديدة.
  Future<void> _dropLoginSms(String accountId) async {
    final stale =
        await (db.select(db.smsQueue)..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.status.isIn([
                    SmsStatus.pending.code,
                    SmsStatus.failed.code,
                  ]) &
                  t.eventKey.like('$_loginSmsPrefix$accountId:%'),
            ))
            .get();
    for (final message in stale) {
      await writer.softDelete(db.smsQueue, key: {'id': message.id});
    }
  }
}
