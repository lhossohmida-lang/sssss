import '../app/school_directory.dart';
import '../domain/phone.dart';

/// دليل مدارس وهمي للاختبارات: قائمة مُعلنة، وطاقم كل رقم، وعطل اختياري.
class FakeSchoolDirectory implements SchoolDirectory {
  FakeSchoolDirectory({
    this.schools = const [],
    Map<String, List<DirectorySchool>> staff = const {},
    this.failure,
    this.logins,
    this.codes = const {},
  }) : staff = {
         for (final entry in staff.entries)
           PhoneNumbers.normalize(entry.key): entry.value,
       };

  /// المدارس المُعلنة.
  List<DirectorySchool> schools;

  /// مدارس طاقم كل رقم هاتف (بصيغة محلية).
  Map<String, List<DirectorySchool>> staff;

  /// إن وُجد يرميه كل استدعاء كأن الاتصال تعذّر.
  DirectoryFailure? failure;

  /// خوادم كل اسم دخول (بريده الداخلي)؛ `null` دليل بالطريقة القديمة.
  Map<String, List<DirectorySchool>>? logins;

  /// مدرسة كل رمز.
  Map<String, DirectorySchool> codes;

  int listCalls = 0;
  final List<String> resolved = [];

  @override
  Future<List<DirectorySchool>> listSchools() async {
    listCalls++;
    final failed = failure;
    if (failed != null) throw DirectoryException(failed);
    return schools;
  }

  @override
  Future<List<DirectorySchool>> resolveByPhone(String phone) async {
    resolved.add(phone);
    final failed = failure;
    if (failed != null) throw DirectoryException(failed);
    return staff[PhoneNumbers.normalize(phone)] ?? const [];
  }

  @override
  Future<bool> unifiedLogin() async => logins != null;

  @override
  Future<List<DirectorySchool>?> resolveByLogin(String email) async {
    final failed = failure;
    if (failed != null) throw DirectoryException(failed);
    final known = logins;
    if (known == null) return null;
    resolved.add(email);
    return known[email] ?? const [];
  }

  @override
  Future<DirectorySchool?> resolveByCode(String code) async {
    final failed = failure;
    if (failed != null) throw DirectoryException(failed);
    return codes[code.trim().toUpperCase()];
  }

  @override
  Future<String?> schoolCode(String schoolUrl) async => codes.entries
      .where((entry) => entry.value.url == schoolUrl)
      .firstOrNull
      ?.key;
}
