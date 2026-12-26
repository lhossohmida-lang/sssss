import '../auth/auth_gateway.dart';

/// خدمة مصادقة وهمية للاختبارات (في هذه الحزمة وفي التطبيقات): حسابات في
/// الذاكرة، وجلسة تُحفظ كما يفعل Supabase.
class FakeAuthGateway implements AuthGateway {
  FakeAuthGateway(this.accounts);

  /// بريد → (معرّف، كلمة سر).
  final Map<String, ({String id, String password})> accounts;

  AuthIdentity? _identity;
  bool offline = false;
  int signOuts = 0;
  String? lastPasswordSet;
  String? lastEmailSet;

  /// يحاكي جلسة محفوظة من تشغيل سابق.
  void restoreIdentity(AuthIdentity? identity) => _identity = identity;

  @override
  AuthIdentity? get currentIdentity => _identity;

  @override
  Future<AuthIdentity> signIn({
    required String email,
    required String password,
    OpenedSession? opened,
  }) async {
    if (offline) throw const AuthFailureException(AuthFailure.network);
    final account = accounts[email];
    if (account == null || account.password != password) {
      throw const AuthFailureException(AuthFailure.invalidCredentials);
    }
    return _identity = AuthIdentity(id: account.id, email: email);
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    _identity = null;
  }

  @override
  Future<void> changePassword({required String newPassword}) async {
    if (offline) throw const AuthFailureException(AuthFailure.network);
    final identity = _identity;
    if (identity == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    accounts[identity.email] = (id: identity.id, password: newPassword);
    lastPasswordSet = newPassword;
  }

  @override
  Future<AuthIdentity> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) async {
    if (offline) throw const AuthFailureException(AuthFailure.network);
    final identity = _identity;
    if (identity == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    final account = accounts[identity.email];
    if (account == null || account.password != currentPassword) {
      throw const AuthFailureException(AuthFailure.invalidCredentials);
    }
    if (accounts.containsKey(newEmail)) {
      throw const AuthFailureException(
        AuthFailure.unknown,
        message: 'رقم الهاتف مستعمل في حساب آخر',
      );
    }
    accounts
      ..remove(identity.email)
      ..[newEmail] = account;
    lastEmailSet = newEmail;
    return _identity = AuthIdentity(id: identity.id, email: newEmail);
  }
}
