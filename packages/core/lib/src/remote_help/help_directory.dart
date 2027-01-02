import 'package:http/http.dart' as http;

import '../app/directory_rpc.dart';
import '../app/school_directory.dart';
import '../i18n/app_language.dart';

/// مرحلة جلسة المساعدة كما في الدليل (`0017_remote_help.sql`).
enum HelpStage { waiting, asked, live, ended }

/// سبب رفض طلب مساعدة.
enum HelpFailure {
  off('المساعدة من بعيد غير مشغّلة لهذه المدرسة'),
  busy('توجد جلسة مساعدة مفتوحة، أنهِها أولاً'),
  limit('اكتمل سقف المساعدة لهذا الشهر'),
  denied('كلمة سر المطوّر غير صحيحة'),
  rateLimited('محاولات كثيرة، انتظر قليلاً ثم أعد المحاولة'),
  offline('تعذّر الاتصال، تحقق من الإنترنت ثم أعد المحاولة'),
  unavailable('الخادم غير متاح الآن، أعد المحاولة بعد قليل');

  const HelpFailure(this._message);

  final String _message;

  String get message => tr(_message);

  static HelpFailure fromCode(String code) => switch (code) {
    'off' => off,
    'busy' => busy,
    'limit' => limit,
    'denied' || 'not_configured' => denied,
    'rate_limited' => rateLimited,
    _ => unavailable,
  };
}

class HelpException implements Exception {
  const HelpException(this.failure);

  final HelpFailure failure;

  @override
  String toString() => 'HelpException(${failure.name})';
}

/// حال الجلسة كما يراها الطرفان.
class HelpStatus {
  const HelpStatus({
    required this.stage,
    this.number,
    this.topic,
    this.secondsLeft,
    this.reason,
  });

  factory HelpStatus.parse(Map<String, Object?> json) => HelpStatus(
    stage:
        HelpStage.values.asNameMap()[json['stage']] ??
        (throw const HelpException(HelpFailure.unavailable)),
    number: json['number'] as String?,
    topic: json['topic'] as String?,
    secondsLeft: (json['seconds_left'] as num?)?.toInt(),
    reason: json['reason'] as String?,
  );

  final HelpStage stage;

  /// الرقم الذي يظهر عند الطرفين ليتأكد كلٌّ أنه مع صاحبه.
  final String? number;

  /// اسم قناة البث؛ لا يصل إلا بعد القبول.
  final String? topic;
  final int? secondsLeft;

  /// سبب النهاية: refused وcustomer وdeveloper وtime وlost.
  final String? reason;
}

/// جلسة فتحها هذا الجهاز وينتظر المطوّر. السرّ في الذاكرة وحدها.
class HelpTicket {
  const HelpTicket(this.id, this.secret);

  final String id;
  final String secret;
}

/// من ينتظر المساعدة، في واجهة المطوّر.
class HelpWaiting {
  const HelpWaiting({
    required this.id,
    required this.name,
    required this.label,
    required this.trial,
    required this.stage,
  });

  final String id;
  final String name;

  /// الجهاز: هاتف أو حاسوب.
  final String label;
  final bool trial;
  final HelpStage stage;
}

/// ما يراه المطوّر: المنتظرون، والمفتاحان، وما استُهلك من سقف الشهر.
class HelpOverview {
  const HelpOverview({
    required this.waiting,
    required this.enabled,
    required this.trials,
    required this.monthBytes,
    required this.monthLimit,
  });

  factory HelpOverview.parse(Map<String, Object?> json) => HelpOverview(
    waiting: [
      for (final row in (json['sessions'] as List? ?? const []))
        if (row is Map)
          HelpWaiting(
            id: '${row['id']}',
            name: '${row['name'] ?? ''}',
            label: '${row['label'] ?? ''}',
            trial: row['trial'] == true,
            stage:
                HelpStage.values.asNameMap()[row['stage']] ?? HelpStage.waiting,
          ),
    ],
    enabled: json['enabled'] == true,
    trials: json['trials'] == true,
    monthBytes: (json['month_bytes'] as num? ?? 0).toInt(),
    monthLimit: (json['month_limit'] as num? ?? 0).toInt(),
  );

  final List<HelpWaiting> waiting;
  final bool enabled;
  final bool trials;
  final int monthBytes;
  final int monthLimit;
}

/// الطلب والقبول والانتهاء عبر الدليل. الصورة واللمس لا يمرّان من هنا بل من [HelpLink].
class HelpDirectory {
  HelpDirectory(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  final DirectoryConfig config;
  final http.Client _client;

  void close() => _client.close();

  /// صاحب المدرسة ([schoolUrl]) أو التجربة ([trialDevice]) ينتظر المطوّر.
  Future<HelpTicket> open({
    String? schoolUrl,
    String? trialDevice,
    required String label,
  }) async {
    final json = await _call('help_open', {
      'p_school': schoolUrl,
      'p_device': trialDevice,
      'p_label': label,
    });
    return HelpTicket('${json['id']}', '${json['secret']}');
  }

  /// حال الجلسة، وما زال صاحبها حاضراً. [action] قراره: accept أو refuse أو extend أو end.
  Future<HelpStatus> sync(
    HelpTicket ticket, {
    String? action,
    int bytes = 0,
    int messages = 0,
  }) async => HelpStatus.parse(
    await _call('help_sync', {
      'p_id': ticket.id,
      'p_secret': ticket.secret,
      'p_do': action,
      'p_bytes': bytes,
      'p_messages': messages,
    }),
  );

  Future<HelpOverview> overview(String password) async =>
      HelpOverview.parse(await _call('dev_help_list', {'p_key': password}));

  Future<HelpOverview> configure(
    String password, {
    bool? enabled,
    bool? trials,
  }) async => HelpOverview.parse(
    await _call('dev_help_config', {
      'p_key': password,
      'p_enabled': enabled,
      'p_trials': trials,
    }),
  );

  /// المطوّر: [action] هو ask أو end، ودونه حال الجلسة.
  Future<HelpStatus> developer(
    String password,
    String id, {
    String? action,
  }) async => HelpStatus.parse(
    await _call('dev_help', {'p_key': password, 'p_id': id, 'p_do': action}),
  );

  Future<Map<String, Object?>> _call(
    String function,
    Map<String, Object?> body,
  ) async {
    final Object? json;
    try {
      final response = await directoryRpc(_client, config, function, body);
      if (directoryRateLimited(response)) {
        throw const HelpException(HelpFailure.rateLimited);
      }
      if (response.statusCode != 200) {
        throw const HelpException(HelpFailure.unavailable);
      }
      json = directoryJson(response);
    } on DirectoryException catch (e) {
      throw HelpException(
        e.failure == DirectoryFailure.offline
            ? HelpFailure.offline
            : HelpFailure.unavailable,
      );
    }
    if (json is! Map) throw const HelpException(HelpFailure.unavailable);
    final error = json['error'];
    if (error is String) throw HelpException(HelpFailure.fromCode(error));
    return json.cast<String, Object?>();
  }
}
