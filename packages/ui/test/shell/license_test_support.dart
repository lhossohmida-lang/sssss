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
