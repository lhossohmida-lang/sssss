import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/private_text.dart';
import 'remote_store.dart';

/// جواب الخادم حين يطلب هاتف الإرسال نص رسالة بيانات دخول.
enum LoginSmsTextStatus {
  ok,

  /// أُرسلت أو أُلغيت أو انتهت مدتها، فمُحي نصها.
  gone,

  /// هذا الحساب ليس حساب هاتف الإرسال.
  denied,
}

/// نص رسالة بيانات دخول: فيه كلمة سر مؤقتة، فلا يُحفظ على الجهاز ولا يُسجَّل.
class LoginSmsText {
  const LoginSmsText(this.status, [this.text = '']);

  final LoginSmsTextStatus status;
  final String text;
}

/// يطلب من الخادم نص الرسالة [smsId] لحظة إرسالها (`login_sms_text`، ترحيل 0028). يرمي [RemoteException].
Future<LoginSmsText> readLoginSmsText(
  SupabaseClient client,
  String smsId,
) async {
  try {
    final answer = await client
        .rpc<Object?>('login_sms_text', params: {'p_id': smsId})
        .timeout(const Duration(seconds: 20));
    if (answer is Map) {
      final text = answer['text'];
      if (answer['status'] == 'ok' && text is String && text.isNotEmpty) {
        return LoginSmsText(LoginSmsTextStatus.ok, text);
      }
      if (answer['status'] == 'denied') {
        return const LoginSmsText(LoginSmsTextStatus.denied);
      }
    }
    return const LoginSmsText(LoginSmsTextStatus.gone);
  } on PostgrestException catch (e) {
    throw RemoteException(withoutPrivateData(e.message), permanent: false);
  } on SocketException {
    throw const RemoteException('لا يوجد اتصال بالإنترنت', permanent: false);
  } on TimeoutException {
    throw const RemoteException('انتهت مهلة الاتصال', permanent: false);
  }
}
