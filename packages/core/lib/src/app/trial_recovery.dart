import 'dart:math';

import 'package:http/http.dart' as http;

import 'directory_rpc.dart';
import 'school_directory.dart';

/// حال طلب «نسيت كلمة السر؟» في التجربة.
enum TrialRecoveryStatus {
  /// ينتظر المطوّر.
  pending,

  /// وافق المطوّر: يختار صاحب التجربة كلمة سر جديدة.
  approved,

  /// لم يوافق.
  dismissed,

  /// انتظر الطلب أكثر من 3 أيام، أو مضى يوم على الموافقة.
  expired,

  /// لا طلب لهذا الجهاز، أو استُعملت موافقته.
  none,
}

/// طلب هذا الجهاز كما يعرفه الدليل.
class TrialRecovery {
  const TrialRecovery(this.status, {this.code = '', this.phoneHint});

  TrialRecovery._parse(Map<Object?, Object?> json)
    : this(
        TrialRecoveryStatus.values.asNameMap()['${json['status']}'] ??
            TrialRecoveryStatus.none,
        code: '${json['code'] ?? ''}',
        phoneHint: json['phone_hint'] as String?,
      );

  final TrialRecoveryStatus status;

  /// أربعة أرقام يقولها صاحب الطلب للمطوّر ليعرف أي طلب هو. لا تفتح شيئاً.
  final String code;

  /// `05•••••456`: الرقم الذي بدأت به التجربة، أو `null` إن لم يُسجَّل.
  final String? phoneHint;

  /// رسالة واتساب الجاهزة إلى المطوّر.
  String get message =>
      'السلام عليكم، نسيت كلمة السر في تجربة برنامج إدارة المدرسة.\n'
      'رقم الطلب: $code';
}

/// «نسيت كلمة السر؟» في التجربة: يطلب الجهاز إذن المطوّر عبر الدليل، ثم تُكتب الكلمة الجديدة على الجهاز نفسه. لا تصل
/// الدليل كلمة سر ولا بصمتها.
///
/// كل دالة ترمي [DirectoryException] عند تعذّر الاتصال أو الرفض.
class TrialRecoveryClient {
  TrialRecoveryClient(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  /// رمز يثبت أن الموافقة لمن طلبها: يبقى على الجهاز، وعند الدليل بصمته.
  static String newToken() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 32; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  Future<TrialRecovery> request(String device, String token) async =>
      TrialRecovery._parse(
        await _call('trial_recovery_request', device, token),
      );

  Future<TrialRecovery> status(String device, String token) async =>
      TrialRecovery._parse(await _call('trial_recovery_status', device, token));

  /// يستهلك الموافقة قبل حفظ الكلمة الجديدة؛ `false` إن لم تعد صالحة.
  Future<bool> use(String device, String token) async =>
      (await _call('trial_recovery_use', device, token))['ok'] == true;

  Future<Map<Object?, Object?>> _call(
    String function,
    String device,
    String token,
  ) async {
    final response = await directoryRpc(_client, config, function, {
      'p_device': device,
      'p_token': token,
    }, timeout: timeout);
    if (directoryRateLimited(response)) {
      throw const DirectoryException(DirectoryFailure.rateLimited);
    }
    final json = response.statusCode == 200 ? directoryJson(response) : null;
    if (json is! Map || json['error'] != null) {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
    return json;
  }

  void close() => _client.close();
}
