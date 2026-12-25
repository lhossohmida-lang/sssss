import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// نتيجة طلب استعادة كلمة السر من شاشة الدخول.
enum RecoveryResult {
  /// الجواب نفسه سواء طابق الاسم والرقم حساباً أم لا، فلا يُعرف منه من له حساب.
  sent(
    'إن كان الاسم والرقم مطابقين لحسابك فقد وصل طلبك إلى المطوّر، ويرسل لك كلمة '
    'سر مؤقتة عبر واتساب. إن لم تصلك رسالة، راجع كتابة الاسم والرقم وأعد الطلب '
    'بعد عشر دقائق، أو اتصل بإدارة المدرسة.',
  ),
  busy('طلبات كثيرة الآن، أعد المحاولة بعد عشر دقائق.'),
  unavailable(
    'لا يستطيع خادم مدرستك إيصال الطلب الآن. اطلب من إدارة المدرسة إعادة ضبط كلمة سرك.',
  ),
  offline('تعذّر الاتصال، تحقق من الإنترنت ثم أعد المحاولة.');

  const RecoveryResult(this.message);

  final String message;

  bool get success => this == sent;

  static RecoveryResult fromCode(Object? code) => switch (code) {
    // الأخيران من خوادم لم يصلها الترحيل 0028 بعد.
    'sent' || 'no_match' || 'already' => sent,
    'busy' => busy,
    _ => unavailable,
  };
}

/// يطلب استعادة كلمة السر من خادم المدرسة: إن طابق الاسم ورقم الهاتف حساباً
/// وصل المطوّر إشعار ليرسل كلمة سر مؤقتة.
class PasswordRecoveryClient {
  PasswordRecoveryClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final Duration timeout;
  final http.Client _client;

  Future<RecoveryResult> request({
    required String schoolUrl,
    required String key,
    required String name,
    required String phone,
  }) async {
    final url = schoolUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (url.isEmpty || key.isEmpty) return RecoveryResult.unavailable;
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$url/rest/v1/rpc/request_password_recovery'),
            headers: {
              'apikey': key,
              if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'p_name': name.trim(),
              'p_phone': phone.trim(),
              'p_school_url': url,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      return RecoveryResult.offline;
    } on SocketException {
      return RecoveryResult.offline;
    } on http.ClientException {
      return RecoveryResult.offline;
    }
    if (response.statusCode != 200) return RecoveryResult.unavailable;
    try {
      return RecoveryResult.fromCode(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
    } on FormatException {
      return RecoveryResult.unavailable;
    }
  }

  void close() => _client.close();
}
