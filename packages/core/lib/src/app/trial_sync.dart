import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;

import '../data/local/app_database.dart';
import '../data/remote/remote_store.dart';
import '../data/remote/sync_engine.dart';
import '../data/remote/sync_profile.dart';
import '../domain/device_preferences.dart';
import 'directory_rpc.dart';
import 'private_text.dart';
import 'school_directory.dart';

/// تغيير صف يُرفع إلى مرحّل التجارب.
class TrialRelayChange {
  const TrialRelayChange({
    required this.table,
    required this.key,
    required this.updatedAt,
    required this.data,
  });

  final String table;

  /// مفتاح الصف كما في طابور الإرسال: قيمة المفتاح، أو JSON للمفتاح المركّب.
  final String key;
  final int updatedAt;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => {
    't': table,
    'k': key,
    'u': updatedAt,
    'd': data,
  };
}

/// صف من مرحّل التجارب بجدوله ورقمه المتزايد.
class TrialRelayRow {
  const TrialRelayRow({
    required this.table,
    required this.data,
    required this.seq,
  });

  final String table;
  final Map<String, Object?> data;
  final int seq;
}

/// صفحة سحب: حساب التجربة الحالي لهذا الجهاز وصفوفه بعد المؤشر.
class TrialRelayPage {
  const TrialRelayPage({
    required this.account,
    required this.rows,
    required this.more,
  });

  final String account;
  final List<TrialRelayRow> rows;
  final bool more;
}

/// مرحّل بيانات التجارب المربوطة عند الدليل: كل أجهزة حساب التجربة الواحد ترفع إليه صفوفها وتسحب منه صفوف غيرها.
/// الأخطاء [RemoteException] مؤقتة دائماً (تُعاد الجولة لاحقاً).
abstract interface class TrialRelay {
  Future<void> push(List<TrialRelayChange> changes);

  Future<TrialRelayPage> pull({required int after, required int limit});
}

/// الدالتان `trial_sync_push` و`trial_sync_pull` عبر REST بالمفتاح العام للدليل، باسم الجهاز [device] (بصمته الأولى).
class HttpTrialRelay implements TrialRelay {
  HttpTrialRelay(
    this.config, {
    required this.device,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Future<String> Function() device;
  final Duration timeout;
  final http.Client _client;

  Future<Map<Object?, Object?>> _call(
    String function,
    Map<String, Object?> body,
  ) async {
    final http.Response response;
    try {
      response = await directoryRpc(_client, config, function, {
        'p_device': await device(),
        ...body,
      }, timeout: timeout);
    } on DirectoryException {
      throw const RemoteException('لا يوجد اتصال بالإنترنت', permanent: false);
    }
    if (directoryRateLimited(response)) {
      throw const RemoteException(
        'طلبات كثيرة، تُعاد بعد قليل',
        permanent: false,
      );
    }
    if (response.statusCode != 200) {
      throw RemoteException(
        'مزامنة التجربة غير متاحة (${response.statusCode})',
        permanent: false,
      );
    }
    final Object? json;
    try {
      json = directoryJson(response);
    } on DirectoryException {
      throw const RemoteException('رد غير مفهوم من الخادم', permanent: false);
    }
    if (json is! Map) {
      throw const RemoteException('رد غير مفهوم من الخادم', permanent: false);
    }
    final error = json['error'];
    if (error != null) {
      throw RemoteException(switch (error) {
        'no_trial' => 'لا يعرف الخادم تجربة هذا الجهاز بعد',
        'full' => 'بلغت بيانات التجربة حدّها على الخادم',
        'rate_limited' => 'طلبات كثيرة، تُعاد بعد قليل',
        _ => 'رفض الخادم مزامنة التجربة: $error',
      }, permanent: false);
    }
    return json;
  }

  @override
  Future<void> push(List<TrialRelayChange> changes) async {
    if (changes.isEmpty) return;
    await _call('trial_sync_push', {
      'p_changes': [for (final c in changes) c.toJson()],
    });
  }

  @override
  Future<TrialRelayPage> pull({required int after, required int limit}) async {
    final json = await _call('trial_sync_pull', {
      'p_after': after,
      'p_limit': limit,
    });
    final account = json['account'];
    final raw = json['rows'];
    if (account is! String || raw is! List) {
      throw const RemoteException('رد غير مفهوم من الخادم', permanent: false);
    }
    return TrialRelayPage(
      account: account,
      more: json['more'] == true,
      rows: [
        for (final row in raw.whereType<Map<Object?, Object?>>())
          if (row['t'] is String && row['d'] is Map && row['s'] is num)
            TrialRelayRow(
              table: row['t']! as String,
              data: (row['d']! as Map).cast<String, Object?>(),
              seq: (row['s']! as num).toInt(),
            ),
      ],
    );
  }

  void close() => _client.close();
}

/// مزامنة تجربة مربوطة بأجهزة أخرى عبر [TrialRelay]: كل جداول المدرسة وكلمات سر حساباتها المحلية، بقاعدة «آخر تعديل
/// يفوز» كالمدرسة الحقيقية. يُستعمل مع [SyncCoordinator] كأي محرك.
///
/// - **أول جولة** على الجهاز تضع كل صفوفه في طابور الإرسال (ما كُتب قبل الربط يصل الأجهزة الأخرى أيضاً).
/// - **الدفع**: الطابور على دفعات من 200 في طلب واحد.
/// - **السحب**: طلب واحد لكل الجداول بعد آخر رقم رآه الجهاز؛ وإن أعلن الخادم حساباً غير الذي عرفه الجهاز (دُمج حسابه
///   بربط جديد) يُسحب كل شيء من أوله.
class TrialSyncEngine extends SyncEngine {
  TrialSyncEngine(AppDatabase db, this.relay, {super.clock, this.batch = 200})
    : _now = clock ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
      super(db, const _NoRemote(), tables: const []);

  final TrialRelay relay;
  final int batch;
  final int Function() _now;

  /// جداول المزامنة: جداول المدرسة كلها، وكلمات سر الحسابات المحلية (فيدخل كل حساب بكلمة سره نفسها على كل جهاز).
  static final Set<String> syncedTables = {
    ...SyncProfile.tableNames,
    'local_credentials',
  };

  /// حُفظ أن صفوف الجهاز وُضعت في الطابور مرة.
  static const String seededKey = 'trial_sync_seeded';
  static const String accountKey = 'trial_sync_account';
  static const String cursorKey = 'trial_sync_cursor';

  /// هل بدأت مزامنة التجربة على هذه القاعدة من قبل؟ (تبقى بعدها ما دامت التجربة.)
  static Future<bool> isEnabled(AppDatabase db) async =>
      await DevicePreferences(db).read(seededKey) == '1';

  @override
  Future<SyncReport> syncOnce() async {
    await seed();
    final push = await pushOutbox();
    if (push.error != null) return push;
    final pull = await pullAll();
    return SyncReport(
      pushed: push.pushed,
      pulled: pull.pulled,
      pending: push.pending,
      error: pull.error,
    );
  }

  /// يضع كل صفوف الجهاز في الطابور مرة واحدة (ويستبدل ما تراكم فيه أيام التجربة المحلية وحدها).
  Future<void> seed() async {
    final preferences = DevicePreferences(db);
    if (await preferences.read(seededKey) == '1') return;
    await db.transaction(() async {
      await db.customUpdate(
        'DELETE FROM outbox',
        updates: {db.outbox},
        updateKind: UpdateKind.delete,
      );
      var stamp = _now();
      for (final table in db.allTables) {
        final name = table.actualTableName;
        if (!syncedTables.contains(name)) continue;
        final keys = [for (final c in table.$primaryKey) c.name];
        final rows = await db
            .customSelect('SELECT * FROM "$name"', readsFrom: {table})
            .get();
        for (final row in rows) {
          final data = row.data;
          await db
              .into(db.outbox)
              .insert(
                OutboxCompanion.insert(
                  targetTable: name,
                  rowId: keys.length == 1
                      ? '${data[keys.single]}'
                      : jsonEncode({for (final k in keys) k: data[k]}),
                  payload: jsonEncode(data),
                  createdAt: stamp++,
                ),
              );
        }
      }
      await preferences.write(seededKey, '1');
    });
  }

  @override
  Future<SyncReport> pushOutbox() async {
    var pushed = 0;
    String? error;
    while (true) {
      final now = _now();
      final rows =
          await (db.select(db.outbox)
                ..where((o) => o.nextAttemptAt.isSmallerOrEqualValue(now))
                ..orderBy([(o) => OrderingTerm(expression: o.seq)])
                ..limit(batch))
              .get();
      if (rows.isEmpty) break;
      final changes = <TrialRelayChange>[];
      for (final row in rows) {
        if (!syncedTables.contains(row.targetTable)) continue;
        final Object? data;
        try {
          data = jsonDecode(row.payload);
        } on FormatException {
          continue;
        }
        if (data is! Map) continue;
        final map = data.cast<String, Object?>();
        changes.add(
          TrialRelayChange(
            table: row.targetTable,
            key: row.rowId,
            updatedAt: (map['updated_at'] as num?)?.toInt() ?? 0,
            data: map,
          ),
        );
      }
      try {
        await relay.push(changes);
      } on RemoteException catch (e) {
        await _backoff(rows, e.message);
        error = e.message;
        break;
      }
      // صف عُدّل أثناء إرساله يبقى في مكانه بوقت أحدث (`created_at`): لا يُحذف مع ما أُرسل.
      await db.customUpdate(
        'DELETE FROM outbox WHERE (seq, created_at) IN '
        '(VALUES ${rows.map((r) => '(${r.seq}, ${r.createdAt})').join(', ')})',
        updates: {db.outbox},
        updateKind: UpdateKind.delete,
      );
      pushed += changes.length;
    }
    return SyncReport(
      pushed: pushed,
      pending: await pendingCount(),
      error: error,
    );
  }

  Future<void> _backoff(List<OutboxRow> rows, String message) async {
    final now = _now();
    for (final row in rows) {
      final attempts = row.attempts + 1;
      final shift = attempts > 6 ? 6 : attempts;
      await (db.update(db.outbox)..where(
            (o) => o.seq.equals(row.seq) & o.createdAt.equals(row.createdAt),
          ))
          .write(
            OutboxCompanion(
              attempts: Value(attempts),
              lastError: Value(message),
              nextAttemptAt: Value(now + 5000 * (1 << (shift - 1))),
            ),
          );
    }
  }

  @override
  Future<SyncReport> pullAll() async {
    final preferences = DevicePreferences(db);
    var pulled = 0;
    var cursor = int.tryParse(await preferences.read(cursorKey) ?? '') ?? 0;
    final known = await preferences.read(accountKey);
    await db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      while (true) {
        final page = await relay.pull(after: cursor, limit: 500);
        if (page.account != known && cursor != 0) {
          // حساب جديد (ربط دمج حسابين): صفوف الحساب الباقي قد تكون أقدم رقماً من المؤشر، فيُسحب كل شيء.
          cursor = 0;
          await preferences.write(accountKey, page.account);
          await preferences.write(cursorKey, '0');
          continue;
        }
        await db.transaction(() async {
          for (final row in page.rows) {
            if (syncedTables.contains(row.table) &&
                await _acceptAccount(row) &&
                await applyRemoteChange(row.table, row.data)) {
              pulled++;
            }
            if (row.seq > cursor) cursor = row.seq;
          }
          await preferences.write(accountKey, page.account);
          await preferences.write(cursorKey, '$cursor');
        });
        if (!page.more || page.rows.isEmpty) break;
      }
    } on RemoteException catch (e) {
      return SyncReport(pulled: pulled, error: e.message);
    } on Object catch (e) {
      return SyncReport(pulled: pulled, error: withoutPrivateData(e));
    } finally {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }
    return SyncReport(pulled: pulled);
  }

  /// اسم الدخول فريد في القاعدة المحلية، وتجربتان بدأتا على جهازين لصاحب واحد تحملان حسابَي مالك برقمه نفسه. يبقى
  /// الأقدم إنشاءً على كل الأجهزة (فتتطابق): حساب قادم أحدث من حساب محلي بالاسم نفسه يُترك، وأقدم منه يحلّ محله وتنتقل
  /// إليه جلسة هذا الجهاز فيبقى صاحبه داخلاً (وكلمة سره بعدها كلمة سر الحساب الأقدم).
  Future<bool> _acceptAccount(TrialRelayRow row) async {
    if (row.table != 'user_accounts') return true;
    final id = row.data['id'];
    final email = row.data['email'];
    if (id is! String || email is! String) return true;
    final remoteCreated = (row.data['created_at'] as num?)?.toInt() ?? 0;
    final clashes = await db
        .customSelect(
          'SELECT id, created_at FROM user_accounts WHERE email = ? AND id <> ?',
          variables: [Variable<String>(email), Variable<String>(id)],
          readsFrom: {db.userAccounts},
        )
        .get();
    for (final local in clashes) {
      final localId = local.read<String>('id');
      final localCreated = local.read<int>('created_at');
      final localFirst =
          localCreated < remoteCreated ||
          (localCreated == remoteCreated && localId.compareTo(id) < 0);
      if (localFirst) return false;
    }
    for (final local in clashes) {
      await db.customUpdate(
        'UPDATE device_session SET account_id = ? WHERE account_id = ?',
        variables: [
          Variable<String>(id),
          Variable<String>(local.read<String>('id')),
        ],
        updates: {db.deviceSession},
      );
    }
    return true;
  }
}

/// المحرك الأب لا يستعمل خادماً هنا: الدفع والسحب عبر [TrialRelay].
class _NoRemote implements RemoteStore {
  const _NoRemote();

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    bool insertOnly = false,
  }) async => throw UnsupportedError('trial relay');

  @override
  Future<List<Map<String, Object?>>> pull(
    String table, {
    required int afterSyncedAt,
    required int limit,
  }) async => throw UnsupportedError('trial relay');
}
