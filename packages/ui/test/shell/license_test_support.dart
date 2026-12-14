import 'package:school_core/school_core.dart';

/// ساعة اختبار يقدّمها الاختبار.
class TestClock {
  TestClock([DateTime? start]) : now = start ?? DateTime.utc(2026, 12, 6, 10);

  DateTime now;

  DateTime call() => now;
}

/// يعيد ما يطلبه الدليل الوهمي من ترخيص، أو يرمي عند «انقطاع الإنترنت».
class FakeLicenseService implements LicenseService {
  LicenseInfo? info;
  bool offline = false;
  final List<String> asked = [];

  /// التطبيق الذي سأل في كل طلب (لآخر الظهور).
  final List<String?> apps = [];

  @override
  Future<LicenseInfo?> fetch(String schoolUrl, {String? app}) async {
    asked.add(schoolUrl);
    apps.add(app);
    if (offline) throw const DirectoryException(DirectoryFailure.offline);
    return info;
  }
}

/// تسجيل تجارب الدليل الوهمي: يعيد وقت أول بدء لبصمة، أو الآن إن كانت أول مرة.
class FakeTrialClaims implements TrialClaimService {
  /// ما يعيده الدليل؛ `null` = يعيد وقت الطلب (أول مرة).
  DateTime? firstStart;

  /// مدة التجربة التي يعيدها الدليل؛ `null` = لا يعيد مدة (الافتراضية).
  int? days;
  bool offline = false;

  /// جهاز لم يجرّب: السؤال دون بدء يعيد «لا تجربة» (الافتراضي). `false` = جهاز جرّب من قبل (ولو فُرمت).
  bool unknownDevice = true;

  /// أجهزة الحساب ومعرفة الاسم والتحويل كما يعيدها الدليل.
  int devices = 1;
  bool contactKnown = false;
  TrialConversion? converted;

  /// البصمة الأولى في كل طلب.
  final List<String> claimed = [];

  /// كل طلب بمعاملاته.
  final List<
    ({
      TrialDeviceIdentity identity,
      bool start,
      String? schoolName,
      Map<String, int>? stats,
    })
  >
  calls = [];

  @override
  Future<TrialClaim?> claim(
    TrialDeviceIdentity identity, {
    required bool start,
    String? schoolName,
    Map<String, int>? stats,
    String? appVersion,
  }) async {
    claimed.add(identity.primary);
    calls.add((
      identity: identity,
      start: start,
      schoolName: schoolName,
      stats: stats,
    ));
    if (offline) throw const DirectoryException(DirectoryFailure.offline);
    if (!start && unknownDevice) return const TrialClaim.none();
    // بدأ الجهاز تجربته: صار معروفاً للدليل.
    if (start) unknownDevice = false;
    return TrialClaim(
      firstStart ?? DateTime.now(),
      days: days,
      devices: devices,
      contactKnown: contactKnown,
      converted: converted,
    );
  }
}

/// إرسال أسماء من يجرّب إلى الدليل الوهمي.
class FakeTrialContacts implements TrialContactService {
  bool offline = false;
  final List<({String device, String name, String phone})> sent = [];

  @override
  Future<bool> send({
    required String device,
    required String name,
    required String phone,
  }) async {
    if (offline) throw const DirectoryException(DirectoryFailure.offline);
    sent.add((device: device, name: name, phone: phone));
    return true;
  }
}

/// ربط التجارب الوهمي عند الدليل.
class FakeTrialLinks implements TrialLinkService {
  /// ما يعيده «إدخال رمز»: الحساب الذي رُبط به الجهاز، أو سبب الفشل.
  TrialLinkOutcome outcome = const TrialLinkOutcome.failed(
    TrialLinkFailure.invalid,
  );

  /// هل استُعمل الرمز في الجهاز الآخر؟
  bool used = false;
  String? usedLabel = 'Samsung A51';
  bool offline = false;

  final List<String> created = [];
  final List<String> redeemed = [];
  int polled = 0;

  @override
  Future<TrialLinkCode> create(String device) async {
    if (offline) throw const TrialLinkException(TrialLinkFailure.offline);
    created.add(device);
    final now = DateTime.now();
    return TrialLinkCode(
      code: '123456',
      expiresAt: now.add(const Duration(minutes: 10)),
      serverNow: now,
    );
  }

  @override
  Future<TrialLinkOutcome> redeem(
    TrialDeviceIdentity identity,
    String code, {
    String? appVersion,
  }) async {
    redeemed.add(code);
    return outcome;
  }

  @override
  Future<TrialLinkStatus> status(String device) async {
    polled++;
    return TrialLinkStatus(
      devices: const [],
      codeUsed: used,
      usedLabel: usedLabel,
    );
  }
}
