import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

const _url = 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co';

Future<List<Map<String, Object?>>> _open(
  WidgetTester tester,
  String reply,
) async {
  final sent = <Map<String, Object?>>[];
  final client = PasswordRecoveryClient(
    client: MockClient((request) async {
      sent.add(jsonDecode(request.body) as Map<String, Object?>);
      return http.Response(jsonEncode(reply), 200);
    }),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [passwordRecoveryClientProvider.overrideWithValue(client)],
      child: ClayApp(
        app: AppIdentity.teacher,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPasswordRecoveryDialog(
                context,
                schoolUrl: _url,
                schoolKey: 'sb_publishable_school',
              ),
              child: const Text('افتح'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('افتح'));
  await tester.pumpAndSettle();
  return sent;
}

Finder _field(String label) => find.widgetWithText(ClayTextField, label);

void main() {
  testWidgets('اسم ورقم صحيحان: يصل الطلب ويُخبر صاحبه بما سيحدث', (
    tester,
  ) async {
    final sent = await _open(tester, 'sent');
    expect(find.text('نسيت كلمة السر؟'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: _field('الاسم'), matching: find.byType(TextField)),
      'أحمد بن علي',
    );
    await tester.enterText(
      find.descendant(
        of: _field('رقم الهاتف'),
        matching: find.byType(TextField),
      ),
      '0661234567',
    );
    await tester.tap(find.text('إرسال الطلب'));
    await tester.pumpAndSettle();
    expect(sent.single, {
      'p_name': 'أحمد بن علي',
      'p_phone': '0661234567',
      'p_school_url': _url,
    });
    expect(find.text('وصل طلبك'), findsOneWidget);
    expect(find.text(RecoveryResult.sent.message), findsOneWidget);
    await tester.tap(find.text('حسناً'));
    await tester.pumpAndSettle();
    expect(find.text('وصل طلبك'), findsNothing);
  });

  testWidgets('خانات ناقصة لا تُرسل، ونتيجة «لا يطابق» تبقى للتصحيح', (
    tester,
  ) async {
    final sent = await _open(tester, 'no_match');
    await tester.tap(find.text('إرسال الطلب'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.text('اكتب اسمك الكامل'), findsOneWidget);
    expect(find.text('اكتب رقم هاتفك (مثل 0550123456)'), findsOneWidget);

    await tester.enterText(
      find.descendant(of: _field('الاسم'), matching: find.byType(TextField)),
      'أحمد',
    );
    await tester.enterText(
      find.descendant(
        of: _field('رقم الهاتف'),
        matching: find.byType(TextField),
      ),
      '+213 661 23 45 67',
    );
    await tester.tap(find.text('إرسال الطلب'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(find.text(RecoveryResult.noMatch.message), findsOneWidget);
    expect(find.text('إرسال الطلب'), findsOneWidget);
  });
}
