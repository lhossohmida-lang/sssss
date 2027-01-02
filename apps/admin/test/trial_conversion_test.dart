import 'dart:convert';

import 'package:admin/developer/developer_links.dart';
import 'package:admin/developer/developer_screen.dart';
import 'package:admin/developer/trial_conversion_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// دليل مزيَّف لمعالج التحويل.
class _Directory {
  final calls = <String, List<Map<String, Object?>>>{};
  bool registered = false;
  Map<String, Object?> conversion = {};

  Map<String, Object?> school() => {
    'slug': 'nour',
    'name': 'مدرسة النور',
    'url': 'https://abcdefghijklmnopqrst.supabase.co',
    'key': 'sb_publishable_xxxxxxxxxxxx',
    'license_state': 'deposit',
    'license_until': '2027-01-14T10:00:00Z',
    'paid': 0,
    'payments': <Object>[],
    'last_seen_at': null,
    'last_seen': {'admin': null},
  };

  Map<String, Object?> account({bool converted = false}) => {
    'id': 'acc-1',
    'device': 'c' * 64,
    'name': 'كريم',
    'phone': '0550123456',
    'school_name': 'مدرسة النور',
    'started_at': '2026-12-10T08:00:00Z',
    'converted': converted
        ? {'slug': 'nour', 'name': 'مدرسة النور', 'at': '2026-12-14T10:00:00Z'}
        : null,
    'conversion': conversion,
    'devices': <Object>[],
  };

  http.Response reply(http.Request request) {
    final name = request.url.pathSegments.last;
    final body = jsonDecode(request.body) as Map<String, Object?>;
    calls.putIfAbsent(name, () => []).add(body);
    switch (name) {
      case 'dev_overview':
        return _json({
          'now': '2026-12-14T10:00:00Z',
          'schools': [if (registered) school()],
          'recoveries': <Object>[],
        });
      case 'dev_trial_recoveries':
        return _json({'requests': <Object>[]});
      case 'dev_trial_conversion':
        final progress = body['p_progress']! as Map<String, Object?>;
        final text = jsonEncode(progress);
        if (text.contains('sb_secret_') || text.contains('sbp_')) {
          return _json({'error': 'invalid'});
        }
        conversion = {...conversion, ...progress};
        return _json({'ok': true, 'conversion': conversion});
      case 'dev_convert_trial':
        if (!registered) return _json({'error': 'not_found'});
        return _json({'ok': true, 'account': account(converted: true)});
      case 'dev_record_payment':
        return _json({'ok': true, 'school': school()});
    }
    return _json({'error': 'invalid'});
  }
}

http.Response _json(Object? body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<(_Directory, List<Uri>, List<String>)> _open(
  WidgetTester tester, {
  Map<String, Object?> conversion = const {},
  List<Map<String, Object?>> devices = const [],
}) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final directory = _Directory()..conversion = {...conversion};
  final opened = <Uri>[];
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  final console = DeveloperConsole(
    const DirectoryConfig(
      url: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
      key: 'sb_publishable_directory',
    ),
    client: MockClient((request) async => directory.reply(request)),
  );
  final account = TrialAccount.tryParse({
    ...directory.account(),
    'devices': devices,
  })!;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        developerConsoleProvider.overrideWithValue(console),
        developerUrlOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
      child: ClayApp(
        app: AppIdentity.admin,
        home: TrialConversionScreen(
          account: account,
          overview: DeveloperOverview(
            now: DateTime.utc(2026, 12, 14, 10),
            schools: const [],
            recoveries: const [],
          ),
          password: 'developer-secret',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (directory, opened, copied);
}

Future<void> _tapIn(WidgetTester tester, int step, Finder inner) async {
  final finder = find.descendant(
    of: find.byKey(ValueKey('conversion-step-$step')),
    matching: inner,
  );
  await tester.ensureVisible(finder.first);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String value) async {
  final field = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

void main() {
  group('أدوات المعالج', () {
    test('الاسم المختصر من اسم عربي، ويتجنّب المستعمل', () {
      expect(suggestSlug('مدرسة النور'), 'nwr');
      expect(suggestSlug('Ecole Ibn Sina'), 'ecole-ibn-sina');
      expect(suggestSlug('مدرسة النور', taken: {'nwr'}), 'nwr-2');
      expect(validSlug(suggestSlug('')), isTrue);
    });

    test('المفتاح السرّي يُرفض برسالة صريحة', () {
      expect(publishableKeyProblem('sb_publishable_abcdefghijk'), isNull);
      expect(publishableKeyProblem('sb_secret_abcdefghijk'), contains('سرّي'));
      expect(
        publishableKeyProblem('eyJhbGciOi.service_role'),
        contains('سرّي'),
      );
      expect(publishableKeyProblem('hello'), isNotNull);
    });

    test('كلمات السر المولَّدة بطولها ودون حروف ملتبسة', () {
      final p = generatePassword(24);
      expect(p, hasLength(24));
      expect(p, isNot(matches(RegExp('[0O1lI]'))));
    });

    test('آخر ظهور نسبي', () {
      final now = DateTime.utc(2026, 12, 14, 10);
      expect(lastSeenLabel(null, now), 'لم يُرَ بعد');
      expect(lastSeenLabel(now, now), 'الآن');
      expect(
        lastSeenLabel(now.subtract(const Duration(minutes: 5)), now),
        'منذ 5 د',
      );
      expect(
        lastSeenLabel(now.subtract(const Duration(hours: 3)), now),
        'منذ 3 س',
      );
      expect(
        lastSeenLabel(now.subtract(const Duration(hours: 30)), now),
        'أمس',
      );
      expect(
        lastSeenLabel(now.subtract(const Duration(days: 12)), now),
        'منذ 12 يوماً',
      );
    });
  });

  testWidgets('الخطوات تفتح الروابط الصحيحة وتنسخ القيم', (tester) async {
    final (_, opened, copied) = await _open(tester);
    expect(
      find.byKey(const ValueKey('conversion-secret-warning')),
      findsOneWidget,
    );
    await _tapIn(tester, 2, find.text('فتح صفحة التسجيل'));
    await _tapIn(tester, 3, find.text('فتح مشروع جديد'));
    await _tapIn(tester, 4, find.text('فتح الرموز'));
    await _tapIn(tester, 6, find.text('إنشاء Environment'));
    await _tapIn(tester, 7, find.text('فتح preflight'));
    await _tapIn(tester, 8, find.text('فتح supabase-deploy'));
    expect(opened, [
      DeveloperLinks.supabaseSignUp,
      DeveloperLinks.supabaseNewProject,
      DeveloperLinks.supabaseTokens,
      DeveloperLinks.newEnvironment,
      DeveloperLinks.preflight,
      DeveloperLinks.deploy,
    ]);

    await _type(tester, 'conversion-ref', 'abcdefghijklmnopqrst');
    await _tapIn(tester, 5, find.text('فتح مفاتيح المشروع'));
    expect(
      opened.last.toString(),
      'https://supabase.com/dashboard/project/abcdefghijklmnopqrst/settings/api-keys',
    );
    await _tapIn(tester, 3, find.text('نسخ الاسم المختصر'));
    expect(copied.last, 'nwr');
    expect(
      find.text('SUPABASE_URL = https://abcdefghijklmnopqrst.supabase.co'),
      findsOneWidget,
    );

    // كلمة سر القاعدة تظهر مرة ولا تُرسل إلى الدليل.
    await _tapIn(tester, 3, find.text('توليد كلمة سر قاعدة'));
    expect(
      find.byKey(const ValueKey('secret-SUPABASE_DB_PASSWORD')),
      findsWidgets,
    );
  });

  testWidgets('المفتاح السرّي يُرفض، والتقدّم المحفوظ بلا أسرار', (
    tester,
  ) async {
    final (directory, _, _) = await _open(tester);
    await _type(tester, 'conversion-key', 'sb_secret_abcdefghijklmn');
    await _tapIn(tester, 5, find.byKey(const ValueKey('conversion-done-5')));
    expect(find.textContaining('هذا مفتاح سرّي'), findsOneWidget);
    expect(directory.calls['dev_trial_conversion'], isNull);

    await _tapIn(tester, 3, find.text('توليد كلمة سر قاعدة'));
    await _type(tester, 'conversion-key', 'sb_publishable_abcdefghijklmn');
    await _tapIn(tester, 5, find.byKey(const ValueKey('conversion-done-5')));
    final sent = directory.calls['dev_trial_conversion']!.single;
    final progress = sent['p_progress']! as Map<String, Object?>;
    expect(progress['publishable_key'], 'sb_publishable_abcdefghijklmn');
    expect(progress['steps'], {'5': true});
    expect(progress['slug'], 'nwr');
    expect(progress['owner_phone'], '0550123456');
    // لا كلمة سر في ما يُحفظ.
    expect(jsonEncode(sent), isNot(contains('password')));
  });

  testWidgets('اسم مختصر خاطئ يُرفض قبل «تمّت»', (tester) async {
    final (directory, _, _) = await _open(tester);
    await _type(tester, 'conversion-slug', 'Bad Slug!');
    await _tapIn(tester, 0, find.byKey(const ValueKey('conversion-done-0')));
    expect(find.textContaining('حروف لاتينية صغيرة'), findsOneWidget);
    expect(directory.calls['dev_trial_conversion'], isNull);
  });

  testWidgets('يُستأنف من تقدّم محفوظ', (tester) async {
    await _open(
      tester,
      conversion: {
        'slug': 'nour',
        'project_ref': 'abcdefghijklmnopqrst',
        'steps': {'0': true, '1': true, '2': true},
      },
    );
    expect(find.text('تمّت 3 من 14 خطوة'), findsOneWidget);
    expect(find.text('nour'), findsWidgets);
    final done = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('conversion-done-2')),
    );
    expect(done.value, isTrue);
  });

  testWidgets('التحقق والتحويل والعربون دون تمديد ورسالة التسليم', (
    tester,
  ) async {
    final (directory, opened, _) = await _open(
      tester,
      conversion: {'slug': 'nour'},
    );
    await _tapIn(tester, 9, find.text('تحقق الآن'));
    expect(find.textContaining('لم تُسجَّل بعد'), findsOneWidget);

    directory.registered = true;
    await _tapIn(tester, 9, find.text('تحقق الآن'));
    expect(
      find.text('سُجّلت المدرسة: شهر العربون حتى 2027/1/14'),
      findsOneWidget,
    );

    await _tapIn(tester, 10, find.text('ربط حساب التجربة بهذه المدرسة'));
    expect(directory.calls['dev_convert_trial']!.single, {
      'p_key': 'developer-secret',
      'p_account': 'acc-1',
      'p_slug': 'nour',
    });
    expect(find.text('محوّلة إلى مدرسة النور ✓'), findsOneWidget);

    await _tapIn(tester, 11, find.byKey(const ValueKey('conversion-deposit')));
    await tester.tap(find.widgetWithText(ClayButton, 'سجّل'));
    await tester.pumpAndSettle();
    final payment = directory.calls['dev_record_payment']!.single;
    expect(payment['p_extend'], isFalse);
    expect(payment['p_kind'], 'deposit');
    expect(payment['p_amount'], LicenseTerms.deposit);

    await _tapIn(tester, 6, find.text('توليد OWNER_INITIAL_PASSWORD'));
    await _tapIn(tester, 12, find.text('إرسال عبر واتساب'));
    final message = opened.last.queryParameters['text']!;
    expect(opened.last.path, '/213550123456');
    expect(message, contains('releases/latest'));
    expect(message, contains('كلمة السر الأولية'));
    expect(message, contains('0550123456'));
  });

  testWidgets('عدة أجهزة: يُطلب الدخول أولاً من الجهاز الأغنى', (tester) async {
    await _open(
      tester,
      devices: [
        {
          'device': 'aaaaaaaa',
          'label': 'Samsung A51',
          'stats': {'students': 3},
        },
        {
          'device': 'bbbbbbbb',
          'label': 'PC-KARIM',
          'stats': {'students': 40},
        },
      ],
    );
    final richest = tester.widget<Text>(
      find.byKey(const ValueKey('conversion-richest')),
    );
    expect(richest.data, contains('PC-KARIM'));
  });
}
