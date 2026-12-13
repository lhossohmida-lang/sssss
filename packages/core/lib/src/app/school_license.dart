import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../domain/phone.dart';
import 'local_state.dart';
import 'school_directory.dart';
import 'school_feature_keys.dart';

/// ثمن البرنامج وشروط التجربة والعربون.
///
/// مدرسة التجربة تعمل ثلاثة أيام على الجهاز وحده (تطبيق الإدارة)، ثم يدفع الزبون عربوناً (20% من الثمن) فتُنشأ له
/// مدرسة حقيقية مربوطة بالتطبيقات الثلاثة شهراً، ثم تتوقف التطبيقات إلى أن يدفع الباقي فيصير البرنامج له للأبد.
/// المدارس المدفوعة كاملة (ومنها مدرسة العرض) لا يظهر لها شيء من هذا.
abstract final class LicenseTerms {
  /// الثمن الكامل بالدينار.
  static const int price = 45000;

  /// نسبة العربون.
  static const int depositPercent = 20;

  /// العربون بالدينار.
  static const int deposit = price * depositPercent ~/ 100;

  /// الباقي بعد العربون.
  static const int remainder = price - deposit;

  /// أيام التجربة المحلية.
  static const int trialDays = 3;

  /// رقم واتساب الذي تصله طلبات الدفع، بصيغة wa.me (دون + ولا أصفار).
  static const String whatsappNumber = '213774752368';

  /// الرقم كما يُعرض للمستخدم.
  static const String whatsappDisplay = '+213774752368';

  /// رابط واتساب بنص طلب جاهز.
  static Uri whatsappLink(String message) =>
      Uri.https('wa.me', '/$whatsappNumber', {'text': message});

  /// طلب إنشاء مدرسة حقيقية بعد التجربة (دفع العربون).
  static String depositRequest({
    required String schoolName,
    required String ownerPhone,
  }) =>
      'السلام عليكم، أريد إنشاء مدرسة حقيقية في برنامج إدارة المدرسة بعد '
      'التجربة.\n'
      'اسم المدرسة: ${schoolName.trim()}\n'
      'هاتف المدير: ${ownerPhone.trim()}\n'
      'سأدفع العربون $depositدج ($depositPercent% من $priceدج).';

  /// طلب دفع الباقي ليصير البرنامج للمدرسة للأبد.
  static String remainderRequest({required String schoolName}) =>
      'السلام عليكم، أريد دفع باقي ثمن برنامج إدارة المدرسة ليصير لمدرستي '
      'للأبد.\n'
      'المدرسة: ${schoolName.trim()}\n'
      'المبلغ المتبقي: $remainderدج (من $priceدج، دُفع منها $depositدج).';
}

/// حال التجربة المحلية.
enum TrialPhase {
  /// لم تبدأ على هذا الجهاز.
  none,

  /// جارية.
  active,

  /// انتهت أيامها.
  ended,
}

/// حال التجربة ومتبقّيها.
class TrialStatus {
  const TrialStatus(this.phase, [this.remaining = Duration.zero]);

  final TrialPhase phase;

  /// المتبقي (صفر إن لم تبدأ أو انتهت).
  final Duration remaining;

  /// الأيام المتبقية بالتقريب إلى الأعلى (يومان وخمس ساعات = 3).
  int get daysLeft => remaining.inMinutes <= 0
      ? 0
      : (remaining.inMinutes / Duration.minutesPerDay).ceil();

  @override
  bool operator ==(Object other) =>
      other is TrialStatus &&
      other.phase == phase &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(phase, remaining);
}

/// ساعة لا ترجع إلى الوراء: أكبر وقت رآه الجهاز، فتأخير ساعة الجهاز لا يطيل تجربة ولا ترخيصاً.
int _advance(int now, int seen) => now > seen ? now : seen;

/// بدء التجربة المحلية ومتبقّيها. تُحفظ خارج ربط المدرسة وقاعدتها فلا يمسحها «تغيير المدرسة» ولا مسح بيانات الجهاز.
///
/// التجربة مرة واحدة على الجهاز: حذف التطبيق وإعادة تثبيته يمسح هذا الملف، فيسجّل الدليل بصمة الجهاز عند أول بدء
/// ([TrialClaimService]) ويعيد وقت أول بدء، فتُعاد به التجربة إلى حالها ([adopt]).
class TrialStore {
  TrialStore(this._box, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final JsonBox _box;
  final DateTime Function() _clock;

  static const Duration length = Duration(days: LicenseTerms.trialDays);

  /// مدة تجربة قد يغيّرها المطوّر لصاحبها: من 1 إلى 365 يوماً، وإلا فالافتراضية.
  static int? validDays(Object? days) =>
      days is int && days >= 1 && days <= 365 ? days : null;

  /// أقل فارق بين وقتين يُعاد حفظ «آخر وقت رُئي» عنده، لئلا تُكتب القيمة في كل فحص.
  static const int _saveEveryMs = 60 * 1000;

  Future<TrialStatus> status() async {
    final record = await _box.read();
    // استُهلكت التجربة (دفع الزبون وصارت بياناتها في مدرسته): لا تعود ولا تتجدد.
    if (record?['ended'] == true) return const TrialStatus(TrialPhase.ended);
    final start = record?['start'];
    if (start is! int) return const TrialStatus(TrialPhase.none);
    final seenRaw = record?['seen'];
    final seen = seenRaw is int ? seenRaw : start;
    final days = validDays(record?['days']);
    final now = _advance(_clock().millisecondsSinceEpoch, seen);
    if (now - seen >= _saveEveryMs) {
      await _box.write({'v': 1, 'start': start, 'seen': now, 'days': ?days});
    }
    final total = days == null ? length : Duration(days: days);
    final remaining = total - Duration(milliseconds: now - start);
    return remaining <= Duration.zero
        ? const TrialStatus(TrialPhase.ended)
        : TrialStatus(TrialPhase.active, remaining);
  }

  /// يبدأ التجربة إن لم تكن بدأت (مرة واحدة على الجهاز)، ويعيد حالها. [firstStart] وقت أول بدء سجّله الدليل لهذا
  /// الجهاز إن كان أقدم من الآن (تثبيت جديد على جهاز جرّب من قبل).
  Future<TrialStatus> start({DateTime? firstStart, int? days}) async {
    final current = await status();
    if (current.phase != TrialPhase.none) return current;
    final now = _clock().millisecondsSinceEpoch;
    final begin = firstStart != null && firstStart.millisecondsSinceEpoch < now
        ? firstStart.millisecondsSinceEpoch
        : now;
    await _box.write({
      'v': 1,
      'start': begin,
      'seen': now,
      'days': ?validDays(days),
    });
    return status();
  }

  /// يقبل وقت أول بدء سجّله الدليل إن كان أقدم من المحفوظ (أو لم يُحفظ شيء)، ومدة التجربة التي يقرّرها الدليل
  /// لصاحبها ([days]: قد يمدّدها المطوّر أو يقصّرها)، ويعيد الحال الجديدة. لا أثر لتجربة استُهلكت.
  Future<TrialStatus> adopt(DateTime firstStart, {int? days}) async {
    final record = await _box.read();
    if (record?['ended'] != true) {
      final saved = record?['start'];
      final first = firstStart.millisecondsSinceEpoch;
      final start = saved is int && saved <= first ? saved : first;
      final savedDays = validDays(record?['days']);
      final newDays = validDays(days) ?? savedDays;
      if (saved is! int || start != saved || newDays != savedDays) {
        final now = _clock().millisecondsSinceEpoch;
        final seen = record?['seen'];
        await _box.write({
          'v': 1,
          'start': start,
          'seen': seen is int && seen > now ? seen : now,
          'days': ?newDays,
        });
      }
    }
    return status();
  }

  /// يُنهي التجربة نهائياً (دفع الزبون ونُقلت بياناته إلى مدرسته).
  Future<void> consume() async {
    final record = await _box.read();
    final start = record?['start'];
    final seen = record?['seen'];
    final now = _clock().millisecondsSinceEpoch;
    await _box.write({
      'v': 1,
      'start': start is int ? start : now,
      'seen': seen is int ? seen : now,
      'ended': true,
    });
  }
}

/// بصمة الجهاز التي تُرسل إلى الدليل: تشفير أحادي الاتجاه لمعرّف الجهاز، فلا يغادر المعرّف نفسه الجهاز.
String trialDeviceHash({required String platform, required String deviceId}) =>
    sha256.convert(utf8.encode('school-trial|$platform|$deviceId')).toString();

/// ما يعرفه الدليل عن تجربة جهاز: وقت أول بدء، ومدتها بالأيام (الافتراضية ثلاثة، ويغيّرها المطوّر لصاحبها).
class TrialClaim {
  const TrialClaim(this.startedAt, {this.days});

  final DateTime startedAt;

  /// مدة التجربة بالأيام عند الدليل، أو `null` لدليل لا يعيدها (فالمحفوظ أو الافتراضية).
  final int? days;
}

/// يسجّل بدء التجربة على جهاز عند الدليل، ويعيد وقت أول بدء له ومدة تجربته.
abstract interface class TrialClaimService {
  /// تجربة هذه البصمة (وقتها الآن إن كانت أول مرة)، أو `null` إن لم يدعم الدليل ذلك (فلا قيد).
  ///
  /// يرمي [DirectoryException] عند تعذّر الاتصال.
  Future<TrialClaim?> claim(String deviceHash);
}

/// اسم صاحب التجربة ورقمه، يتركهما مرة واحدة فيراهما المطوّر في واجهته ويتصل به (10.69).
class TrialContact {
  const TrialContact({
    required this.name,
    required this.phone,
    required this.sent,
  });

  final String name;

  /// بالصيغة المحلية (0XXXXXXXXX).
  final String phone;

  /// هل وصل الدليل؟ وإلا يُعاد إرساله كلما فُتح التطبيق.
  final bool sent;

  /// سبب رفض الاسم، أو `null` إن صلح.
  static String? nameProblem(String raw) {
    final name = raw.trim();
    return name.length < 2 || name.length > 80 ? 'أدخل اسمك' : null;
  }

  /// سبب رفض الرقم، أو `null` إن صلح.
  static String? phoneProblem(String raw) => PhoneNumbers.isValid(raw)
      ? null
      : 'أدخل رقم هاتف صحيحاً (مثل 0550123456)';
}

/// يحفظ اسم صاحب التجربة ورقمه على الجهاز (خارج قاعدة التجربة) وهل وصلا الدليل، ومعرّفاً عشوائياً لجهاز بلا معرّف ثابت.
class TrialContactStore {
  TrialContactStore(this._box);

  final JsonBox _box;

  Future<TrialContact?> read() async {
    final map = await _box.read();
    final name = map?['name'];
    final phone = map?['phone'];
    if (name is! String || phone is! String) return null;
    return TrialContact(name: name, phone: phone, sent: map?['sent'] == true);
  }

  Future<void> save({required String name, required String phone}) async {
    final map = await _box.read();
    await _box.write({
      'v': 1,
      'name': name.trim(),
      'phone': PhoneNumbers.normalize(phone),
      'sent': false,
      if (map?['id'] is String) 'id': map!['id'],
    });
  }

  Future<void> markSent() async {
    final map = await _box.read();
    if (map == null) return;
    await _box.write({...map, 'sent': true});
  }

  /// معرّف ثابت لهذا الجهاز عند الدليل حين لا بصمة له (المتصفح): 64 خانة سداسية عشوائية تُحفظ مرة.
  Future<String> localId() async {
    final map = await _box.read() ?? {};
    final saved = map['id'];
    if (saved is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(saved)) {
      return saved;
    }
    final random = Random.secure();
    final id = [
      for (var i = 0; i < 32; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await _box.write({...map, 'id': id});
    return id;
  }
}

/// يرسل اسم صاحب التجربة ورقمه إلى الدليل.
abstract interface class TrialContactService {
  /// `true` إن حفظهما الدليل.
  ///
  /// يرمي [DirectoryException] عند تعذّر الاتصال.
  Future<bool> send({
    required String device,
    required String name,
    required String phone,
  });
}

/// الدالة `trial_contact` عبر REST بالمفتاح العام للدليل.
class HttpTrialContactService implements TrialContactService {
  HttpTrialContactService(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  @override
  Future<bool> send({
    required String device,
    required String name,
    required String phone,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(
              '${config.url.replaceAll(RegExp(r'/+$'), '')}'
              '/rest/v1/rpc/trial_contact',
            ),
            headers: {
              'apikey': config.key,
              if (config.key.startsWith('eyJ'))
                'Authorization': 'Bearer ${config.key}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'p_device': device,
              'p_name': name,
              'p_phone': phone,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on SocketException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on http.ClientException {
      throw const DirectoryException(DirectoryFailure.offline);
    }
    if (response.statusCode == 429 || response.body.contains('rate_limited')) {
      throw const DirectoryException(DirectoryFailure.rateLimited);
    }
    if (response.statusCode != 200) {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
    return response.body.trim() == 'true';
  }

  void close() => _client.close();
}

/// نوع ترخيص المدرسة عند الدليل.
enum LicenseKind {
  /// دفعت العربون: تعمل حتى موعد معلوم ثم تتوقف حتى يُدفع الباقي.
  deposit,

  /// دفعت الثمن كاملاً: لا يظهر لها شيء ولا تنتهي.
  perpetual,
}

/// ما يعيده الدليل لمدرسة: النوع وموعد الانتهاء ووقت الدليل، ومفاتيح ميزاتها.
class LicenseInfo {
  const LicenseInfo({
    required this.kind,
    this.until,
    required this.serverNow,
    this.features = SchoolFeatureSwitches.none,
  });

  /// يقرأ ردّ `school_license`، أو يعيد `null` لتالف أو لـ`null` (خادم غير مسجَّل: لا قيد عليه).
  static LicenseInfo? tryParse(Object? json) {
    if (json is! Map) return null;
    final kind = switch (json['state']) {
      'perpetual' => LicenseKind.perpetual,
      'deposit' => LicenseKind.deposit,
      _ => null,
    };
    final now = DateTime.tryParse('${json['now']}');
    if (kind == null || now == null) return null;
    final untilRaw = json['until'];
    final until = untilRaw is String ? DateTime.tryParse(untilRaw) : null;
    // عربون بلا موعد ردّ تالف لا يُحجب به أحد.
    if (kind == LicenseKind.deposit && until == null) return null;
    return LicenseInfo(
      kind: kind,
      until: until,
      serverNow: now,
      features: SchoolFeatureSwitches.parse(json['features']),
    );
  }

  final LicenseKind kind;
  final DateTime? until;
  final DateTime serverNow;

  /// ما غيّره المطوّر لهذه المدرسة من الميزات (دليل قديم لا يعيدها: لا استثناء).
  final SchoolFeatureSwitches features;
}

/// يقرأ ترخيص مدرسة من الدليل بعنوان خادمها.
abstract interface class LicenseService {
  /// ترخيص المدرسة، أو `null` إن لم تُسجَّل في الدليل (فلا قيد عليها).
  ///
  /// يرمي [DirectoryException] عند تعذّر الاتصال.
  Future<LicenseInfo?> fetch(String schoolUrl);
}

/// الدالة `school_license` عبر REST بالمفتاح العام للدليل.
class HttpLicenseService implements LicenseService {
  HttpLicenseService(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  @override
  Future<LicenseInfo?> fetch(String schoolUrl) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(
              '${config.url.replaceAll(RegExp(r'/+$'), '')}'
              '/rest/v1/rpc/school_license',
            ),
            headers: {
              'apikey': config.key,
              if (config.key.startsWith('eyJ'))
                'Authorization': 'Bearer ${config.key}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'p_url': schoolUrl}),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on SocketException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on http.ClientException {
      throw const DirectoryException(DirectoryFailure.offline);
    }
    if (response.statusCode == 404) {
      // دليل لم يُطبَّق عليه ترخيص بعد: لا قيد.
      return null;
    }
    if (response.statusCode == 429 || response.body.contains('rate_limited')) {
      throw const DirectoryException(DirectoryFailure.rateLimited);
    }
    if (response.statusCode != 200) {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
    try {
      return LicenseInfo.tryParse(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
  }

  void close() => _client.close();
}

/// الدالة `claim_trial` عبر REST بالمفتاح العام للدليل.
class HttpTrialClaimService implements TrialClaimService {
  HttpTrialClaimService(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  @override
  Future<TrialClaim?> claim(String deviceHash) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(
              '${config.url.replaceAll(RegExp(r'/+$'), '')}'
              '/rest/v1/rpc/claim_trial',
            ),
            headers: {
              'apikey': config.key,
              if (config.key.startsWith('eyJ'))
                'Authorization': 'Bearer ${config.key}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'p_device': deviceHash}),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on SocketException {
      throw const DirectoryException(DirectoryFailure.offline);
    } on http.ClientException {
      throw const DirectoryException(DirectoryFailure.offline);
    }
    if (response.statusCode == 404) return null;
    if (response.statusCode == 429 || response.body.contains('rate_limited')) {
      throw const DirectoryException(DirectoryFailure.rateLimited);
    }
    if (response.statusCode != 200) {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is! Map) return null;
      final started = DateTime.tryParse('${json['started_at']}');
      if (started == null) return null;
      final days = json['days'];
      return TrialClaim(
        started,
        days: TrialStore.validDays(days is num ? days.toInt() : null),
      );
    } on FormatException {
      throw const DirectoryException(DirectoryFailure.unavailable);
    }
  }

  void close() => _client.close();
}

/// وضع ترخيص مدرسة الآن.
enum LicensePhase {
  /// مدفوعة كاملة: لا قيد ولا ظهور.
  perpetual,

  /// عربون سارٍ.
  active,

  /// انتهى شهر العربون: تتوقف التطبيقات.
  expired,
}

class LicenseStanding {
  const LicenseStanding(this.phase, [this.remaining = Duration.zero]);

  final LicensePhase phase;
  final Duration remaining;

  bool get blocked => phase == LicensePhase.expired;

  int get daysLeft => remaining.inMinutes <= 0
      ? 0
      : (remaining.inMinutes / Duration.minutesPerDay).ceil();

  @override
  bool operator ==(Object other) =>
      other is LicenseStanding &&
      other.phase == phase &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(phase, remaining);
}

/// يحفظ آخر ترخيص قرأه الجهاز من الدليل، فيعمل فحصه دون إنترنت، ويحسب الموعد بوقت الدليل لا بساعة الجهاز وحدها.
class LicenseKeeper {
  LicenseKeeper({
    required this.service,
    required this.box,
    required this.schoolUrl,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LicenseService service;
  final String schoolUrl;
  final JsonBox box;
  final DateTime Function() _clock;

  static const int _saveEveryMs = 60 * 1000;

  LicenseKind? _kind;
  int? _untilMs;
  int _offsetMs = 0;
  int _seenMs = 0;
  bool _restored = false;
  SchoolFeatureSwitches _features = SchoolFeatureSwitches.none;

  /// مفاتيح ميزات المدرسة كما قرأها الجهاز آخر مرة من الدليل (تبقى دون إنترنت).
  SchoolFeatureSwitches get features => _features;

  /// يقرأ المحفوظ ويعيد وضعه، أو `null` إن لم يُعرف ترخيص (جهاز لم يقرأه بعد: لا قيد).
  Future<LicenseStanding?> restore() async {
    if (_restored) return standing();
    _restored = true;
    final map = await box.read();
    final kind = switch (map?['k']) {
      'perpetual' => LicenseKind.perpetual,
      'deposit' => LicenseKind.deposit,
      _ => null,
    };
    final until = map?['u'];
    final offset = map?['o'];
    final seen = map?['s'];
    if (kind == null || offset is! int || seen is! int) return null;
    _features = SchoolFeatureSwitches.parse(map?['f']);
    if (kind == LicenseKind.deposit && until is! int) return null;
    _kind = kind;
    _untilMs = until is int ? until : null;
    _offsetMs = offset;
    _seenMs = seen;
    return standing();
  }

  /// يسأل الدليل ويحفظ الجواب. يعيد الوضع الجديد، أو `null` إن لم تُسجَّل المدرسة (لا قيد).
  ///
  /// إن تعذّر الاتصال يرمي [DirectoryException] ويبقى المحفوظ كما هو (فيستمر الحجب بعد الانتهاء ولو دون إنترنت).
  Future<LicenseStanding?> refresh() async {
    await restore();
    final info = await service.fetch(schoolUrl);
    if (info == null) {
      _kind = null;
      _untilMs = null;
      _features = SchoolFeatureSwitches.none;
      await box.write(const {});
      return null;
    }
    final device = _clock().millisecondsSinceEpoch;
    _kind = info.kind;
    _untilMs = info.until?.millisecondsSinceEpoch;
    _offsetMs = info.serverNow.millisecondsSinceEpoch - device;
    _seenMs = info.serverNow.millisecondsSinceEpoch;
    _features = info.features;
    await _save();
    return standing();
  }

  /// الوضع من المحفوظ الآن (يتقدّم مع الوقت)، أو `null` إن لم يُعرف ترخيص.
  LicenseStanding? standing() {
    final kind = _kind;
    if (kind == null) return null;
    if (kind == LicenseKind.perpetual) {
      return const LicenseStanding(LicensePhase.perpetual);
    }
    final now = _advance(_clock().millisecondsSinceEpoch + _offsetMs, _seenMs);
    final advanced = now - _seenMs >= _saveEveryMs;
    _seenMs = now;
    if (advanced) unawaited(_save());
    final remaining = Duration(milliseconds: _untilMs! - now);
    return remaining <= Duration.zero
        ? const LicenseStanding(LicensePhase.expired)
        : LicenseStanding(LicensePhase.active, remaining);
  }

  Future<void> _save() => box.write({
    'v': 1,
    'k': _kind!.name,
    'u': _untilMs,
    'o': _offsetMs,
    's': _seenMs,
    if (_features.overrides.isNotEmpty) 'f': _features.toJson(),
  });
}
