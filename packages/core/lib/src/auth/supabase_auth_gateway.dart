import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../i18n/app_language.dart';
import 'auth_gateway.dart';

/// [AuthGateway] على Supabase Auth (بريد + كلمة سر).
///
/// مكتبة Supabase تحفظ الجلسة وتجدّد رمز الدخول بنفسها، فتبقى الجلسة بين
/// التشغيلات. هذا الغلاف رقيق ويُتحقق منه على المشروع الحقيقي في المهمة 8.2؛
/// منطق المصادقة نفسه يُختبر عبر الواجهة المجرّدة.
class SupabaseAuthGateway implements AuthGateway {
  SupabaseAuthGateway(this.client);

  final SupabaseClient client;

  @override
  AuthIdentity? get currentIdentity {
    final user = client.auth.currentUser;
    if (user == null || client.auth.currentSession == null) return null;
    return AuthIdentity(id: user.id, email: user.email ?? '');
  }

  @override
  Future<AuthIdentity> signIn({
    required String email,
    required String password,
    OpenedSession? opened,
  }) async {
    try {
      final response = opened == null
          ? await client.auth.signInWithPassword(
              email: email,
              password: password,
            )
          : await client.auth.setSession(
              opened.refreshToken,
              accessToken: opened.accessToken,
            );
      final user = response.user;
      if (user == null) {
        throw const AuthFailureException(AuthFailure.invalidCredentials);
      }
      return AuthIdentity(id: user.id, email: user.email ?? email);
    } on AuthException catch (e) {
      throw mapException(e);
    } on SocketException {
      throw const AuthFailureException(AuthFailure.network);
    } on TimeoutException {
      throw const AuthFailureException(AuthFailure.network);
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await client.auth.signOut();
    } on AuthException {
      // الخروج المحلي يتم حتى لو تعذّر إبلاغ الخادم.
    } on SocketException {
      // دون إنترنت: تُمحى الجلسة المحلية فقط.
    }
  }

  @override
  Future<void> changePassword({required String newPassword}) async {
    if (client.auth.currentSession == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    try {
      await client.auth.updateUser(UserAttributes(password: newPassword));
    } on AuthException catch (e) {
      throw mapException(e);
    } on SocketException {
      throw const AuthFailureException(AuthFailure.network);
    } on TimeoutException {
      throw const AuthFailureException(AuthFailure.network);
    }
  }

  @override
  Future<AuthIdentity> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) async {
    final user = client.auth.currentUser;
    if (user == null || client.auth.currentSession == null) {
      throw const AuthFailureException(AuthFailure.notSignedIn);
    }
    try {
      await client.functions.invoke(
        'change-login',
        body: {'new_email': newEmail, 'current_password': currentPassword},
      );
      // الجلسة القديمة تحمل البريد القديم: تُجدَّد ليصير بريدها الجديد.
      await client.auth.refreshSession();
    } on FunctionException catch (e) {
      throw mapChangeLogin(e);
    } on AuthException catch (e) {
      throw mapException(e);
    } on SocketException {
      throw const AuthFailureException(AuthFailure.network);
    } on TimeoutException {
      throw const AuthFailureException(AuthFailure.network);
    }
    return AuthIdentity(id: user.id, email: newEmail);
  }

  /// يحوّل رفض دالة `change-login` إلى رسالة. يُقرأ رمز الخطأ من ردّها، فلا يُنسب كل رفض 403 إلى كلمة السر.
  @visibleForTesting
  static AuthFailureException mapChangeLogin(FunctionException e) {
    final details = e.details;
    final code = details is Map ? '${details['error'] ?? ''}' : '';
    return switch ((e.status, code)) {
      (403, 'wrong_password') => const AuthFailureException(
        AuthFailure.invalidCredentials,
        message: 'كلمة السر الحالية غير صحيحة',
      ),
      (403, _) || (401, _) => const AuthFailureException(
        AuthFailure.unknown,
        message: 'رفض الخادم حسابك: اخرج ثم ادخل من جديد وأعد المحاولة',
      ),
      (409, _) => const AuthFailureException(
        AuthFailure.unknown,
        message: 'رقم الهاتف مستعمل في حساب آخر',
      ),
      (429, _) => const AuthFailureException(
        AuthFailure.unknown,
        message: 'محاولات كثيرة بكلمة سر خاطئة؛ أعد المحاولة بعد 10 دقائق',
      ),
      (502, 'directory_unavailable') => const AuthFailureException(
        AuthFailure.network,
        message:
            'لم يقبل دليل المدارس الرقم الجديد فبقي رقمك القديم. أعد المحاولة بعد قليل، '
            'وإن تكرّر فأخبر المطوّر',
      ),
      (>= 500, _) => const AuthFailureException(
        AuthFailure.network,
        message: 'تعذّر تغيير رقم الدخول الآن، أعد المحاولة بعد قليل',
      ),
      _ => const AuthFailureException(
        AuthFailure.unknown,
        message: 'تعذّر تغيير رقم الدخول',
      ),
    };
  }

  /// يحوّل رفض Supabase إلى سبب يفهمه المستخدم. يفرّق بين كلمة سر أو رقم خاطئ (400 برمز
  /// `invalid_credentials`) ومفتاح ربط مرفوض (401) فلا تُنسب كل الأعطال إلى كلمة السر.
  @visibleForTesting
  static AuthFailureException mapException(AuthException e) {
    final status = int.tryParse(e.statusCode ?? '');
    final code = e.code ?? '';
    if (code == 'weak_password') {
      return const AuthFailureException(AuthFailure.weakPassword);
    }
    // حساب معطَّل (0028): لا يُقال أكثر من جواب كلمة السر الخاطئة.
    if (code == 'invalid_credentials' || code == 'user_banned') {
      return const AuthFailureException(AuthFailure.invalidCredentials);
    }
    // 401: رفض الخادم المفتاح العام المحفوظ على الجهاز (قديم أو مُلغى) لا كلمة السر.
    if (status == 401 ||
        code == 'invalid_api_key' ||
        code == 'no_authorization' ||
        code == 'bad_jwt') {
      return const AuthFailureException(AuthFailure.serverRejected);
    }
    if (status == 429 || code == 'over_request_rate_limit') {
      return const AuthFailureException(
        AuthFailure.unknown,
        message: 'محاولات دخول كثيرة، انتظر دقيقة ثم أعد المحاولة',
      );
    }
    if (status != null && status >= 500) {
      return const AuthFailureException(AuthFailure.network);
    }
    if (status == 400) {
      // 400 آخر (بريد غير مؤكد، بيانات غير صالحة...): يُذكر رمزه ليُعرف سببه بدل «كلمة سر خاطئة».
      return AuthFailureException(
        AuthFailure.unknown,
        message: tr('تعذّر الدخول ({0})، أعد المحاولة', [
          if (code.isEmpty) '400' else code,
        ]),
      );
    }
    return const AuthFailureException(AuthFailure.unknown);
  }
}
