import '../app/school_directory.dart';
import '../app/school_password_check.dart';
import '../auth/auth_gateway.dart';

/// خدمات دخول وهمية: تقبل كلمة السر في المدارس التي يعطيها [passwords]، وترفض في غيرها.
class FakeSchoolPasswordCheck implements SchoolPasswordCheck {
  FakeSchoolPasswordCheck([Map<String, String>? passwords])
    : passwords = passwords ?? {};

  /// عنوان خادم المدرسة → كلمة السر التي تقبلها.
  final Map<String, String> passwords;

  /// جواب ثابت لخادم بعينه (لا يجيب، محاولات كثيرة).
  final Map<String, PasswordCheck> answers = {};
  final List<String> asked = [];
  final List<String> closed = [];

  @override
  Future<PasswordCheck> check(
    DirectorySchool school, {
    required String email,
    required String password,
  }) async {
    asked.add(school.url);
    return answers[school.url] ??
        (passwords[school.url] == password
            ? PasswordAccepted(
                OpenedSession(
                  refreshToken: 'refresh-${school.id}',
                  accessToken: 'access-${school.id}',
                ),
              )
            : const PasswordRejected());
  }

  @override
  Future<void> close(DirectorySchool school, OpenedSession session) async =>
      closed.add(school.url);
}
