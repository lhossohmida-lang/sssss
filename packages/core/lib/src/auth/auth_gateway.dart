import '../i18n/app_language.dart';

/// سبب فشل عملية مصادقة، مع نصه العربي الظاهر للمستخدم.
enum AuthFailure {
  invalidCredentials('الاسم أو كلمة السر غير صحيحة'),
  weakPassword('كلمة السر غير مقبولة'),
  invalidEmail('رقم الهاتف غير مكتوب بصيغة صحيحة'),
  network('لا يوجد اتصال بالإنترنت'),
  serverRejected(
    'رفض خادم المدرسة الطلب لأن مفتاح ربط هذا الجهاز غير صالح. '
    'اضغط «ربط الجهاز بمدرسة أخرى» وأعد الربط، أو حدّث التطبيق',
  ),
  notSignedIn('لم يُسجَّل الدخول'),
  noAccount('لا يوجد حساب لهذا المستخدم في النظام'),
  wrongApp('هذا الحساب لا يدخل من هذا التطبيق'),
  unknown('تعذّر إتمام العملية، أعد المحاولة');

  const AuthFailure(this.message);

  /// النص العربي الافتراضي.
  final String message;

  /// هل يُعاد المحاولة تلقائياً؟ (عطل شبكة فقط)
  bool get transient => this == network;
}

/// فشل في المصادقة. [failure] يحدد السبب و[message] نصه للمستخدم.
class AuthFailureException implements Exception {
  const AuthFailureException(this.failure, {this._message});

  final AuthFailure failure;
  final String? _message;

  /// النص الظاهر للمستخدم بلغة التطبيق.
  String get message => tr(_message ?? failure.message);

  /// هل العطل مؤقت فيُعاد المحاولة؟
  bool get transient => failure.transient;

  @override
  String toString() => message;
}

/// مستخدم مصادَق عليه كما يعرفه الخادم، قبل معرفة دوره.
class AuthIdentity {
  const AuthIdentity({required this.id, required this.email});

  /// معرّف المستخدم على الخادم، وهو نفسه `user_accounts.id`.
  final String id;

  final String email;

  @override
  bool operator ==(Object other) =>
      other is AuthIdentity && other.id == id && other.email == email;

  @override
  int get hashCode => Object.hash(id, email);

  @override
  String toString() => 'AuthIdentity($id, $email)';
}

/// جلسة فتحها خادم المدرسة بعد أن قبل كلمة السر، تُسلَّم إلى التطبيق حين يبدأ عليها ولا تُحفظ.
class OpenedSession {
  const OpenedSession({required this.refreshToken, required this.accessToken});

  final String refreshToken;
  final String accessToken;

  @override
  String toString() => 'OpenedSession';
}

/// خدمة المصادقة (بريد + كلمة سر) كما يراها التطبيق.
///
/// واجهة مجرّدة: يُنفّذها [AuthGateway] على Supabase في الإنتاج، وخادم وهمي
/// في الاختبارات. الجلسة تُحفظ في التنفيذ نفسه فلا يُطلب الدخول كل مرة.
abstract interface class AuthGateway {
  /// المستخدم المصادَق عليه حالياً، أو `null` إن لم تُحفظ جلسة.
  AuthIdentity? get currentIdentity;

  /// يسجّل الدخول ويحفظ الجلسة. مع [opened] تُستعمل جلسة فتحها خادم المدرسة لهذه الكلمة قبل لحظة، بلا دخول ثانٍ.
  ///
  /// يرمي [AuthFailureException] عند الرفض أو عند عطل الشبكة.
  Future<AuthIdentity> signIn({
    required String email,
    required String password,
    OpenedSession? opened,
  });

  /// يخرج ويمحو الجلسة المحفوظة.
  Future<void> signOut();

  /// يغيّر كلمة سر المستخدم الحالي.
  Future<void> changePassword({required String newPassword});

  /// يغيّر بريد دخول المستخدم الحالي (رقم هاتفه) بعد التحقق من كلمة سره الحالية،
  /// ويعيد هويته الجديدة.
  ///
  /// يرمي [AuthFailureException]: `invalidCredentials` إن أخطأ في كلمة السر،
  /// و`notSignedIn` دون جلسة، و`unknown` برسالة إن كان الرقم لحساب آخر.
  Future<AuthIdentity> changeEmail({
    required String currentPassword,
    required String newEmail,
  });
}
