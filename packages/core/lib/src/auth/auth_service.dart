import 'dart:async';

import 'package:drift/drift.dart';

import '../app_identity.dart';
import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import '../domain/enums.dart';
import '../domain/phone.dart';
import '../i18n/app_language.dart';
import 'account_directory.dart';
import 'auth_gateway.dart';
import 'auth_session.dart';
import 'credentials.dart';
import 'session_store.dart';

/// المصادقة كما تستعملها التطبيقات الثلاثة: دخول بالبريد وكلمة السر، حفظ
/// الجلسة، تحديد الدور والصلاحيات، وتغيير كلمة السر عند أول دخول.
///
/// الدور يُقرأ من `user_accounts`: من القاعدة المحلية إن كانت مزامَنة، وإلا
/// من الخادم عند أول دخول على جهاز جديد.
class AuthService {
  AuthService({
    required this.gateway,
    required this.store,
    required this.directories,
    required this.writer,
    this.app,
    this.beforeSignIn,
    this.beforeSignOut,
    this.afterSignOut,
  });

  final AuthGateway gateway;
  final SessionStore store;

  /// مصادر الحساب بالترتيب: المحلي أولاً ثم الخادم.
  final List<AccountDirectory> directories;

  /// نقطة الكتابة الموحّدة؛ تُؤخذ عند الحاجة لأن صاحب العملية هو هذه الجلسة.
  final SyncWriter Function() writer;

  /// التطبيق الذي يعمل فيه هذا الحساب؛ إن حُدّد مُنع دخول دور لا يخصه.
  final AppIdentity? app;

  /// يهيّئ بيانات الجهاز لحساب قُبل دخوله، قبل أن تبدأ جلسته؛ ما يرميه يُلغي الدخول.
  final Future<void> Function(AuthSession session)? beforeSignIn;

  /// قبل الخروج والجلسة ما زالت صالحة (لإرسال ما ينتظر).
  final Future<void> Function()? beforeSignOut;

  /// بعد الخروج (لمسح بيانات من خرج).
  final Future<void> Function()? afterSignOut;

  final StreamController<AuthSession?> _sessions =
      StreamController<AuthSession?>.broadcast();

  AuthSession? _current;

  /// الجلسة الحالية، أو `null` إن لم يسجّل أحد الدخول.
  AuthSession? get current => _current;

  /// هل سُجّل الدخول وانتهى تغيير كلمة السر الأول؟
  bool get isReady => _current != null && !_current!.mustChangePassword;

  /// تغيّرات الجلسة: دخول، تغيير صلاحيات، خروج (`null`).
  Stream<AuthSession?> get changes => _sessions.stream;

  /// يستعيد الجلسة المحفوظة عند تشغيل التطبيق.
  ///
  /// يُبقي الجلسة المحفوظة حتى دون إنترنت، ويمحوها إن كانت جلسة الخادم
  /// قد انتهت أو حُذف الحساب.
  Future<AuthSession?> restore() async {
    final saved = await store.read();
    if (saved == null) {
      _emit(null);
      return null;
    }
    if (gateway.currentIdentity == null) {
      await store.clear();
      _emit(null);
      return null;
    }
    final fresh = await _lookupLocal(saved.accountId);
    final session = AuthSession(fresh ?? saved.account);
    if (fresh != null) await store.write(session);
    _emit(session);
    return session;
  }

  /// يسجّل الدخول بالاسم وكلمة السر (R28).
  ///
  /// [email] هو ما كتبه المستخدم في خانة الدخول: اسمه، أو رقم هاتف جزائري بأي صيغة
  /// (صاحب المدرسة)، أو بريد كامل.
  ///
  /// يرمي [AuthFailureException] إن رُفضت البيانات، أو لم يوجد حساب
  /// للمستخدم، أو كان دوره لا يدخل من هذا التطبيق.
  Future<AuthSession> signIn({
    required String email,
    required String password,
    OpenedSession? opened,
  }) async {
    final address = LoginCredentials.emailFromIdentifier(email);
    if (address == null) {
      throw const AuthFailureException(AuthFailure.invalidEmail);
    }
    if (password.isEmpty) {
      throw const AuthFailureException(AuthFailure.invalidCredentials);
    }
    final identity = await gateway.signIn(
      email: address,
      password: password,
      opened: opened,
    );
    final AccountRecord? record;
    try {
      record = await _lookup(identity.id);
    } on AuthFailureException {
      await gateway.signOut();
      rethrow;
    }
    if (record == null) {
      await gateway.signOut();
      throw const AuthFailureException(AuthFailure.noAccount);
    }
    final session = AuthSession(record);
    final target = app;
    if (target != null && !session.allowsApp(target)) {
      await gateway.signOut();
      throw AuthFailureException(
        AuthFailure.wrongApp,
        message: tr('حساب {0} لا يدخل من تطبيق {1}', [
          tr(record.role.label),
          tr(target.displayName),
        ]),
      );
    }
    try {
      await beforeSignIn?.call(session);
    } on Object {
      await gateway.signOut();
      rethrow;
    }
    await store.write(session);
    _emit(session);
    return session;
  }

  /// يخرج ويمحو الجلسة المحفوظة على الجهاز.
  Future<void> signOut() async {
    final signedIn = _current != null;
    if (signedIn) await beforeSignOut?.call();
    await gateway.signOut();
    await store.clear();
    _emit(null);
    if (signedIn) await afterSignOut?.call();
  }

  /// يغيّر كلمة السر، ويرفع علامة «يجب تغيير كلمة السر» عند أول دخول.
  ///
  /// يرمي [AuthFailureException] إن لم يُسجَّل الدخول أو كانت كلمة السر
  /// الجديدة غير مقبولة.
  Future<AuthSession> changePassword({required String newPassword}) async {
    final session = _current;
    if (session == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    final problem = LoginCredentials.passwordProblem(newPassword);
    if (problem != null) {
      throw AuthFailureException(AuthFailure.weakPassword, message: problem);
    }
    await gateway.changePassword(newPassword: newPassword);
    if (!session.mustChangePassword) return session;
    final updated = AuthSession(
      session.account.copyWith(mustChangePassword: false),
    );
    await _saveAccountRow(updated);
    await store.write(updated);
    _emit(updated);
    return updated;
  }

  /// يتحقق أن [password] كلمة سر صاحب الجلسة، بإعادة الدخول بها. الجلسة تبقى كما هي.
  ///
  /// يرمي [AuthFailureException]: `invalidCredentials` إن أخطأ، و`network` عند انقطاع الاتصال،
  /// و`notSignedIn` إن لم يُسجَّل الدخول.
  Future<void> verifyPassword(String password) async {
    final session = _current;
    if (session == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    if (password.isEmpty) {
      throw const AuthFailureException(
        AuthFailure.invalidCredentials,
        message: 'أدخل كلمة السر الحالية',
      );
    }
    try {
      await gateway.signIn(email: session.email, password: password);
    } on AuthFailureException catch (e) {
      if (e.failure != AuthFailure.invalidCredentials) rethrow;
      throw const AuthFailureException(
        AuthFailure.invalidCredentials,
        message: 'كلمة السر الحالية غير صحيحة',
      );
    }
  }

  /// تغيير كلمة السر باختيار المستخدم من «حسابي»: يتحقق من كلمة السر
  /// الحالية أولاً (بإعادة الدخول بها) ثم يغيّرها.
  ///
  /// يرمي [AuthFailureException]: `invalidCredentials` إن أخطأ في الحالية،
  /// و`weakPassword` إن كانت الجديدة غير مقبولة أو مثل الحالية، و`network`
  /// عند انقطاع الاتصال، و`notSignedIn` إن لم يُسجَّل الدخول.
  Future<AuthSession> updatePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final session = _current;
    if (session == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    if (currentPassword.isEmpty) {
      throw const AuthFailureException(
        AuthFailure.invalidCredentials,
        message: 'أدخل كلمة السر الحالية',
      );
    }
    final problem = LoginCredentials.passwordProblem(newPassword);
    if (problem != null) {
      throw AuthFailureException(AuthFailure.weakPassword, message: problem);
    }
    if (newPassword == currentPassword) {
      throw const AuthFailureException(
        AuthFailure.weakPassword,
        message: 'كلمة السر الجديدة يجب أن تختلف عن الحالية',
      );
    }
    await verifyPassword(currentPassword);
    return changePassword(newPassword: newPassword);
  }

  /// يغيّر رقم دخول صاحب الجلسة (هاتفه) بعد التحقق من كلمة سره الحالية.
  ///
  /// لصاحب المدرسة (وعامل لم يُحوَّل بعد إلى الدخول بالاسم)؛ غيرهما يدخل باسمه. يرمي [AuthFailureException] برسالة عربية إن كان
  /// الرقم غير صالح أو هو الحالي أو لحساب آخر أو كانت كلمة السر خاطئة. يُحدَّث
  /// صف الحساب محلياً فيصل الخادم بالمزامنة، وتبقى الجلسة مفتوحة بالرقم الجديد.
  Future<AuthSession> changeLoginPhone({
    required String currentPassword,
    required String newPhone,
  }) async {
    final session = _current;
    if (session == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    final unconverted =
        session.role == UserRole.worker &&
        LoginCredentials.phoneOfEmail(session.email) != null;
    if (session.role != UserRole.owner && !unconverted) {
      throw const AuthFailureException(
        AuthFailure.unknown,
        message: 'تغيير رقم الدخول لصاحب المدرسة؛ غيره يدخل باسمه',
      );
    }
    if (currentPassword.isEmpty) {
      throw const AuthFailureException(
        AuthFailure.invalidCredentials,
        message: 'أدخل كلمة السر الحالية',
      );
    }
    final problem = newPhone.trim().isEmpty
        ? 'أدخل رقم الهاتف'
        : newPhone.contains('@')
        ? 'أدخل رقم هاتف لا بريداً إلكترونياً'
        : PhoneNumbers.isValid(newPhone)
        ? null
        : 'رقم الهاتف غير صحيح: يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام';
    if (problem != null) {
      throw AuthFailureException(AuthFailure.invalidEmail, message: problem);
    }
    final newEmail = LoginCredentials.emailForPhone(newPhone);
    if (newEmail == session.email) {
      throw const AuthFailureException(
        AuthFailure.unknown,
        message: 'هذا هو رقم دخولك الحالي',
      );
    }
    final identity = await gateway.changeEmail(
      currentPassword: currentPassword,
      newEmail: newEmail,
    );
    final sync = writer();
    await sync.patch(
      sync.db.userAccounts,
      key: {'id': session.accountId},
      values: {'email': identity.email},
    );
    final updated = AuthSession(
      session.account.copyWith(email: identity.email),
    );
    await store.write(updated);
    _emit(updated);
    return updated;
  }

  /// يعيد قراءة الحساب محلياً بعد المزامنة (تغيّر صلاحيات أو اسم أو حذف).
  ///
  /// يخرج إن حُذف الحساب من النظام.
  Future<AuthSession?> refresh() async {
    final session = _current;
    if (session == null) return null;
    final record = await _lookupLocal(session.accountId);
    if (record == null) return session;
    if (record == session.account) return session;
    final updated = AuthSession(record);
    await store.write(updated);
    _emit(updated);
    return updated;
  }

  /// يُغلق بث التغيّرات.
  Future<void> dispose() => _sessions.close();

  /// يكتب صف الحساب محلياً بعد تغيير كلمة السر، فيُدفع إلى الخادم.
  Future<void> _saveAccountRow(AuthSession session) async {
    final account = session.account;
    final sync = writer();
    await sync.save(
      sync.db.userAccounts,
      UserAccountsCompanion.insert(
        id: account.id,
        createdAt: sync.now(),
        updatedAt: sync.now(),
        email: account.email,
        role: account.role.code,
        entityId: Value(account.entityId),
        displayName: Value(account.displayName),
        mustChangePassword: const Value(false),
      ),
      key: {'id': account.id},
    );
  }

  Future<AccountRecord?> _lookup(String accountId) async {
    for (final directory in directories) {
      final record = await directory.find(accountId);
      if (record != null) return record;
    }
    return null;
  }

  /// يقرأ الحساب من المصادر المحلية فقط (لا شبكة).
  Future<AccountRecord?> _lookupLocal(String accountId) async {
    for (final directory in directories) {
      if (directory is! LocalAccountDirectory) continue;
      final record = await directory.find(accountId);
      if (record != null) return record;
    }
    return null;
  }

  void _emit(AuthSession? session) {
    _current = session;
    if (!_sessions.isClosed) _sessions.add(session);
  }
}
