import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../support/fixtures.dart';

/// يسجّل كل خادم يُطلب، ولا يصل أي طلب إلى الشبكة.
class _RecordingNetwork extends HttpOverrides {
  final List<Uri> asked = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) {
          asked.add(uri);
          throw const SocketException('offline');
        };
}

/// رابط يحمل جلسة جاهزة (`#access_token=…`) لا يبدّل حساب الجهاز: من يرسله يُدخل صاحب الجهاز بحساب غيره دون أن يدري.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String part(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

  test('جلسة في رابط تُهمل: لا يُسأل الخادم عنها ولا يدخل بها أحد', () async {
    final network = _RecordingNetwork();
    final previous = HttpOverrides.current;
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = previous);
    SharedPreferences.setMockInitialValues({});
    final photos = Directory.systemTemp.createTempSync('school_photos_');
    addTearDown(() => photos.deleteSync(recursive: true));
    final env = TestEnv();
    addTearDown(env.close);

    final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final token =
        '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'exp': expires, 'sub': 'x'})}.c2ln';

    // ما ترسله المنصة حين يُفتح التطبيق برابط.
    const links = EventChannel('com.llfbandit.app_links/events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      links,
      MockStreamHandler.inline(
        onListen: (_, sink) => sink.success(
          'school://open#access_token=$token&refresh_token=r&expires_in=3600&token_type=bearer',
        ),
      ),
    );
    addTearDown(() => messenger.setMockStreamHandler(links, null));

    final runtime = await AppRuntime.start(
      app: AppIdentity.admin,
      config: const AppConfig(
        supabaseUrl: 'https://abcdefghijklmnopqrst.supabase.co',
        supabaseAnonKey: 'public',
      ),
      database: env.db,
      photosDirectory: photos,
    );
    addTearDown(runtime.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(network.asked, isEmpty);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(runtime.auth.current, isNull);
  });
}
