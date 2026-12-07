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

  @override
  Future<LicenseInfo?> fetch(String schoolUrl) async {
    asked.add(schoolUrl);
    if (offline) throw const DirectoryException(DirectoryFailure.offline);
    return info;
  }
}

/// تسجيل تجارب الدليل الوهمي: يعيد وقت أول بدء لبصمة، أو الآن إن كانت أول مرة.
class FakeTrialClaims implements TrialClaimService {
  /// ما يعيده الدليل؛ `null` = يعيد وقت الطلب (أول مرة).
  DateTime? firstStart;
  bool offline = false;
  final List<String> claimed = [];

  @override
  Future<DateTime?> claim(String deviceHash) async {
    claimed.add(deviceHash);
    if (offline) throw const DirectoryException(DirectoryFailure.offline);
    return firstStart ?? DateTime.now();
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
