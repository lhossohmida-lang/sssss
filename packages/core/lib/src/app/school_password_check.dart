import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/auth_gateway.dart';
import 'school_directory.dart';

/// جواب خدمة دخول مدرسة واحدة عن الاسم وكلمة السر.
sealed class PasswordCheck {
  const PasswordCheck();
}

/// قبلتهما، ومعها الجلسة التي فتحتها.
class PasswordAccepted extends PasswordCheck {
  const PasswordAccepted(this.session);

  final OpenedSession session;
}

/// رفضتهما (كلمة خاطئة، أو لا حساب، أو حساب موقوف).
class PasswordRejected extends PasswordCheck {
  const PasswordRejected();
}

/// محاولات كثيرة من هذا العنوان.
class PasswordLimited extends PasswordCheck {
  const PasswordLimited();
}

/// لم تجب: لا يُعرف هل تقبل.
class PasswordUnreachable extends PasswordCheck {
  const PasswordUnreachable();
}

/// يسأل خدمة دخول المدرسة (Supabase Auth) نفسها عن كلمة السر قبل أن يرتبط الجهاز بها. لا تمر كلمة السر على خادم آخر.
abstract interface class SchoolPasswordCheck {
  Future<PasswordCheck> check(
    DirectorySchool school, {
    required String email,
    required String password,
  });

  /// يغلق جلسة فُتحت للتحقق ولن تُستعمل.
  Future<void> close(DirectorySchool school, OpenedSession session);
}

class HttpSchoolPasswordCheck implements SchoolPasswordCheck {
  HttpSchoolPasswordCheck({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  @override
  Future<PasswordCheck> check(
    DirectorySchool school, {
    required String email,
    required String password,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('${school.url}/auth/v1/token?grant_type=password'),
            headers: {'apikey': school.key, 'Content-Type': 'application/json'},
            body: jsonEncode({'email': email, 'password': password}),
          )
          .timeout(timeout);
    } on TimeoutException {
      return const PasswordUnreachable();
    } on SocketException {
      return const PasswordUnreachable();
    } on http.ClientException {
      return const PasswordUnreachable();
    }
    if (response.statusCode == 429) return const PasswordLimited();
    if (response.statusCode >= 500) return const PasswordUnreachable();
    if (response.statusCode != 200) return const PasswordRejected();
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body case {
        'access_token': final String access,
        'refresh_token': final String refresh,
      }) {
        return PasswordAccepted(
          OpenedSession(refreshToken: refresh, accessToken: access),
        );
      }
    } on FormatException {
      // ليس جواب خدمة الدخول (صفحة شبكة عامة مثلاً).
    }
    return const PasswordUnreachable();
  }

  @override
  Future<void> close(DirectorySchool school, OpenedSession session) async {
    try {
      await _client
          .post(
            Uri.parse('${school.url}/auth/v1/logout?scope=local'),
            headers: {
              'apikey': school.key,
              'Authorization': 'Bearer ${session.accessToken}',
            },
          )
          .timeout(timeout);
    } on Object {
      // تنتهي وحدها.
    }
  }
}
