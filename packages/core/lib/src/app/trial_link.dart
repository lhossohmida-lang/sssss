import 'package:http/http.dart' as http;

import 'directory_rpc.dart';
import 'school_directory.dart';
import 'school_license.dart';
import 'trial_signals.dart';

/// رمز ربط من 6 أرقام لحساب تجربة هذا الجهاز، يُكتب في جهاز آخر فيصيران حساب تجربة واحداً.
class TrialLinkCode {
  const TrialLinkCode({
    required this.code,
    required this.expiresAt,
    required this.serverNow,
  });

  /// ستة أرقام لاتينية.
  final String code;

  /// موعد انتهائه بساعة الدليل.
  final DateTime expiresAt;

  /// وقت الدليل عند إنشائه: المدة الباقية تُحسب منه لا من ساعة الجهاز.
  final DateTime serverNow;

  /// مدة صلاحيته عند إنشائه (عشر دقائق عادةً).
  Duration get validFor {
    final left = expiresAt.difference(serverNow);
    return left.isNegative ? Duration.zero : left;
  }

  /// `123 456` للعرض.
  String get display => '${code.substring(0, 3)} ${code.substring(3)}';
}

/// سبب تعذّر الربط.
enum TrialLinkFailure {
  /// الرمز غير صحيح أو مستعمل أو انتهت صلاحيته.
  invalid,

  /// محاولات خاطئة كثيرة من هذا العنوان: ينتظر 10 دقائق.
  rateLimited,

  /// لا إنترنت.
  offline,

  /// دليل لم يُحدَّث بعد (أو عطل فيه): الربط غير متاح.
  unavailable,

  /// لا تجربة لهذا الجهاز عند الدليل بعد.
  noTrial;

  /// نص الواجهة.
  String get message => switch (this) {
    TrialLinkFailure.invalid => 'الرمز غير صحيح أو انتهت صلاحيته',
    TrialLinkFailure.rateLimited => 'محاولات كثيرة، انتظر 10 دقائق',
    TrialLinkFailure.offline => 'لا اتصال بالإنترنت. أعد المحاولة بعد الاتصال',
    TrialLinkFailure.unavailable => 'ربط الأجهزة غير متاح بعد',
    TrialLinkFailure.noTrial => 'ابدأ التجربة على هذا الجهاز أولاً',
  };
}

/// تعذّر إنشاء رمز أو قراءة حالة الربط.
class TrialLinkException implements Exception {
  const TrialLinkException(this.failure);

  final TrialLinkFailure failure;

  @override
  String toString() => failure.message;
}

/// نتيجة إدخال رمز: الحساب الذي صار له هذا الجهاز، أو سبب الرفض.
class TrialLinkOutcome {
  const TrialLinkOutcome.linked(TrialClaim this.claim) : failure = null;

  const TrialLinkOutcome.failed(TrialLinkFailure this.failure) : claim = null;

  /// حساب التجربة بعد الربط (الأقدم بدءاً): وقته ومدته وأجهزته، وهل حُوِّل إلى مدرسة.
  final TrialClaim? claim;
  final TrialLinkFailure? failure;

  bool get linked => claim != null;
}

/// جهاز في حساب التجربة كما يراه صاحبه.
class TrialLinkDevice {
  const TrialLinkDevice({this.platform, this.label, this.lastSeenAt});

  final String? platform;

  /// طراز الهاتف أو اسم الحاسوب.
  final String? label;
  final DateTime? lastSeenAt;
}

/// أجهزة حساب تجربة هذا الجهاز، وهل استُعمل آخر رمز أنشأه.
class TrialLinkStatus {
  const TrialLinkStatus({
    required this.devices,
    required this.codeUsed,
    this.usedLabel,
  });

  /// يقرأ ردّ `trial_link_status`، أو `null` لتالف.
  static TrialLinkStatus? tryParse(Object? json) {
    if (json is! Map || json['error'] != null) return null;
    final raw = json['devices'];
    return TrialLinkStatus(
      devices: [
        if (raw is List)
          for (final d in raw.whereType<Map<Object?, Object?>>())
            TrialLinkDevice(
              platform: _text(d['platform']),
              label: _text(d['label']),
              lastSeenAt: DateTime.tryParse('${d['last_seen_at']}'),
            ),
      ],
      codeUsed: json['code_used'] == true,
      usedLabel: _text(json['used_label']),
    );
  }

  final List<TrialLinkDevice> devices;

  /// استُعمل آخر رمز أنشأه هذا الجهاز.
  final bool codeUsed;

  /// وصف الجهاز الذي استعمله، إن عُرف.
  final String? usedLabel;
}

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// رمز الربط كما كتبه المستخدم بعد تحويل الأرقام العربية والهندية وحذف المسافات، أو `null` إن لم يكن 6 أرقام.
String? normalizeLinkCode(String raw) {
  final out = StringBuffer();
  for (final rune in raw.runes) {
    if (rune >= 0x30 && rune <= 0x39) {
      out.writeCharCode(rune);
    } else if (rune >= 0x660 && rune <= 0x669) {
      // ٠١٢٣٤٥٦٧٨٩
      out.writeCharCode(0x30 + rune - 0x660);
    } else if (rune >= 0x6F0 && rune <= 0x6F9) {
      // ۰۱۲۳۴۵۶۷۸۹
      out.writeCharCode(0x30 + rune - 0x6F0);
    } else if (rune == 0x20 ||
        rune == 0xA0 ||
        rune == 0x2D ||
        rune == 0x200F ||
        rune == 0x200E) {
      continue;
    } else {
      return null;
    }
  }
  final code = out.toString();
  return RegExp(r'^[0-9]{6}$').hasMatch(code) ? code : null;
}

/// ربط أجهزة التجربة برمز من 6 أرقام عند الدليل.
abstract interface class TrialLinkService {
  /// ينشئ رمزاً لحساب تجربة الجهاز [device] (يُلغي ما سبقه). يرمي [TrialLinkException].
  Future<TrialLinkCode> create(String device);

  /// يربط هذا الجهاز بحساب صاحب [code]. لا يرمي: النتيجة أو سبب الرفض في [TrialLinkOutcome].
  Future<TrialLinkOutcome> redeem(
    TrialDeviceIdentity identity,
    String code, {
    String? appVersion,
  });

  /// أجهزة حساب [device] وهل استُعمل آخر رمز أنشأه. يرمي [TrialLinkException].
  Future<TrialLinkStatus> status(String device);
}

/// الدوال `trial_link_create` و`trial_link_redeem` و`trial_link_status` عبر REST بالمفتاح العام للدليل.
class HttpTrialLinkService implements TrialLinkService {
  HttpTrialLinkService(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  Future<Object?> _call(String function, Map<String, Object?> body) async {
    final http.Response response;
    try {
      response = await directoryRpc(
        _client,
        config,
        function,
        body,
        timeout: timeout,
      );
    } on DirectoryException {
      throw const TrialLinkException(TrialLinkFailure.offline);
    }
    if (directoryRateLimited(response)) {
      throw const TrialLinkException(TrialLinkFailure.rateLimited);
    }
    if (response.statusCode != 200) {
      // 404: دليل بلا دوال الربط بعد.
      throw const TrialLinkException(TrialLinkFailure.unavailable);
    }
    try {
      return directoryJson(response);
    } on DirectoryException {
      throw const TrialLinkException(TrialLinkFailure.unavailable);
    }
  }

  static TrialLinkFailure? _error(Object? json) =>
      json is Map ? _failureOf(json['error']) : TrialLinkFailure.unavailable;

  static TrialLinkFailure? _failureOf(Object? error) => switch (error) {
    null => null,
    'invalid' => TrialLinkFailure.invalid,
    'rate_limited' => TrialLinkFailure.rateLimited,
    'no_trial' => TrialLinkFailure.noTrial,
    _ => TrialLinkFailure.unavailable,
  };

  @override
  Future<TrialLinkCode> create(String device) async {
    final json = await _call('trial_link_create', {'p_device': device});
    final failure = _error(json);
    if (failure != null) throw TrialLinkException(failure);
    final map = json! as Map;
    final code = normalizeLinkCode('${map['code']}');
    final expires = DateTime.tryParse('${map['expires_at']}');
    final now = DateTime.tryParse('${map['now']}');
    if (code == null || expires == null || now == null) {
      throw const TrialLinkException(TrialLinkFailure.unavailable);
    }
    return TrialLinkCode(code: code, expiresAt: expires, serverNow: now);
  }

  @override
  Future<TrialLinkOutcome> redeem(
    TrialDeviceIdentity identity,
    String code, {
    String? appVersion,
  }) async {
    final clean = normalizeLinkCode(code);
    if (clean == null) {
      return const TrialLinkOutcome.failed(TrialLinkFailure.invalid);
    }
    try {
      final json = await _call('trial_link_redeem', {
        'p_device': identity.primary,
        'p_code': clean,
        'p_signals': identity.signalsJson(),
        'p_platform': identity.platform,
        'p_label': identity.label,
        'p_app_version': appVersion,
      });
      final failure = _error(json);
      if (failure != null) return TrialLinkOutcome.failed(failure);
      final claim = TrialClaim.tryParse(json);
      if (claim == null || !claim.isTrial) {
        return const TrialLinkOutcome.failed(TrialLinkFailure.unavailable);
      }
      return TrialLinkOutcome.linked(claim);
    } on TrialLinkException catch (e) {
      return TrialLinkOutcome.failed(e.failure);
    }
  }

  @override
  Future<TrialLinkStatus> status(String device) async {
    final json = await _call('trial_link_status', {'p_device': device});
    final failure = _error(json);
    if (failure != null) throw TrialLinkException(failure);
    final status = TrialLinkStatus.tryParse(json);
    if (status == null) {
      throw const TrialLinkException(TrialLinkFailure.unavailable);
    }
    return status;
  }

  void close() => _client.close();
}
