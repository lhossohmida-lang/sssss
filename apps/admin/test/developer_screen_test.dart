import 'dart:convert';

import 'package:admin/developer/developer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

const _school = 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co';

/// دليل مزيَّف: يتحقق من كلمة السر ويحفظ المدفوعات والطلبات.
class _Directory {
  final calls = <String, Map<String, Object?>>{};
  final List<Map<String, Object?>> payments = [];
  String state = 'deposit';
  String? until = '2026-11-30T10:00:00Z';
  bool recoveryPending = true;
  bool followed = false;
  int trialDays = 3;
  final devices = <String>[];

  /// طلبات «نسيت كلمة السر؟» من التجارب.
  List<Map<String, Object?>> trialRecoveries = [];
  final features = <String, bool>{};
  final featureCalls = <Map<String, Object?>>[];

  /// دليل 0009: حسابات التجربة بأجهزتها وآخر الظهور.
  bool accounts = false;
  bool merged = false;

  Map<String, Object?> school() => {
    'slug': 'athena',
    'name': 'أكاديمية أثينة',
    'url': _school,
    'key': 'sb_publishable_school',
    'license_state': state,
    'license_until': until,
    'paid': payments.fold<int>(0, (s, p) => s + (p['amount']! as int)),
    'payments': payments,
    'features': features,
    if (accounts) 'last_seen_at': '2026-12-07T09:55:00Z',
    if (accounts)
      'last_seen': {
        'admin': '2026-12-07T09:55:00Z',
        'teacher': '2026-12-06T08:00:00Z',
        'student': null,
      },
  };

  List<Map<String, Object?>> trialAccounts() => [
    {
      'id': 'acc-1',
      'device': 'c' * 64,
      'name': 'كريم بن علي',
      'phone': '0550123456',
      'school_name': 'مدرسة النور',
      'started_at': '2026-12-06T08:00:00Z',
      'days': trialDays,
      'followed': followed,
      'last_seen_at': '2026-12-07T09:30:00Z',
      'converted': null,
      'conversion': {},
      'devices': [
        {
          'device': 'cccccccc',
          'platform': 'windows',
          'label': 'PC-KARIM · Dell Latitude',
          'last_seen_at': '2026-12-07T09:30:00Z',
          'stats': {'students': 42},
        },
        {
          'device': 'eeeeeeee',
          'platform': 'android',
          'label': 'Samsung A51',
          'last_seen_at': '2026-12-06T10:00:00Z',
          'stats': {'students': 3},
        },
      ],
      'suspects': [if (!merged) 'acc-2'],
    },
    if (!merged)
      {
        'id': 'acc-2',
        'device': 'd' * 64,
        'name': 'كريم',
        'phone': '0661234567',
        'started_at': '2026-11-20T08:00:00Z',
        'days': 3,
        'followed': false,
        'last_seen_at': null,
        'converted': null,
        'conversion': {},
        'devices': [],
        'suspects': ['acc-1'],
      },
  ];

  http.Response reply(http.Request request) {
    final name = request.url.pathSegments.last;
    final body = jsonDecode(request.body) as Map<String, Object?>;
    calls[name] = body;
    if (name == 'complete_password_recovery') {
      return _json({
        'ok': true,
        'name': 'أحمد بن علي',
        'email': 'n-rt1@name.school.local',
        'role': 'teacher',
        'phone': '0661234567',
      });
    }
    if (body['p_key'] != 'developer-secret') return _json({'error': 'denied'});
    switch (name) {
      case 'dev_overview':
        return _json({
          'now': '2026-12-07T10:00:00Z',
          'schools': [school()],
          'recoveries': [
            if (recoveryPending)
              {
                'id': 'r1',
                'request_id': '11111111-2222-3333-4444-555555555555',
                'token': 't' * 64,
                'name': 'أحمد بن علي',
                'role': 'teacher',
                'phone': '0661234567',
                'created_at': '2026-12-07T09:00:00Z',
                'school_name': 'أكاديمية أثينة',
                'school_url': _school,
                'school_key': 'sb_publishable_school',
              },
          ],
          'trials': [
            {
              'device': 'c' * 64,
              'name': 'كريم بن علي',
              'phone': '0550123456',
              'started_at': '2026-12-06T08:00:00Z',
              'contact_at': '2026-12-06T08:01:00Z',
              'followed': followed,
              'trial_days': trialDays,
            },
            {
              'device': 'd' * 64,
              'name': 'سعاد',
              'phone': '0661234567',
              'started_at': '2026-11-20T08:00:00Z',
              'contact_at': '2026-12-07T09:00:00Z',
              'followed': false,
              // بدأت قبل التجربة الأسبوعية: الدليل يعيد مدتها القديمة صراحةً.
              'trial_days': 3,
            },
          ],
          'anonymous_trials': 4,
          if (accounts) 'trial_accounts': trialAccounts(),
        });
      case 'dev_trial_recoveries':
        return _json({'requests': trialRecoveries});
      case 'dev_resolve_trial_recovery':
        trialRecoveries = [];
        return _json({'ok': true});
      case 'dev_merge_trials':
        merged = true;
        return _json({'ok': true, 'account': trialAccounts().first});
      case 'dev_set_trial_days':
        if (body['p_device'] == 'c' * 64) trialDays = body['p_days']! as int;
        return _json({'ok': true});
      case 'dev_follow_trial':
        if (body['p_device'] == 'c' * 64) {
          followed = body['p_followed']! as bool;
        }
        return _json({'ok': true});
      case 'dev_record_payment':
        final kind = body['p_kind']! as String;
        payments.add({
          'id': 'p${payments.length + 1}',
          'amount': body['p_amount'],
          'kind': kind,
          'note': body['p_note'],
          'paid_at': '2026-12-07T10:00:00Z',
        });
        if (kind == 'deposit') until = '2027-01-07T10:00:00Z';
        if (kind == 'remainder') {
          state = 'perpetual';
          until = null;
        }
        return _json({'ok': true, 'school': school()});
      case 'dev_set_feature':
        featureCalls.add(body);
        final feature = body['p_feature']! as String;
        final value = body['p_value'] as bool?;
        if (value == null) {
          features.remove(feature);
        } else {
          features[feature] = value;
        }
        return _json({'ok': true, 'school': school()});
      case 'dev_resolve_recovery':
        recoveryPending = false;
        return _json({'ok': true});
      case 'dev_register_device':
        devices.add(body['p_installation']! as String);
        return _json({'ok': true});
    }
    return _json({'error': 'invalid'});
  }
}

http.Response _json(Object? body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<(_Directory, MemoryDeveloperKeyStore, List<Uri>)> _open(
  WidgetTester tester, {
  String? saved,
  String? deviceId = 'fid-developer-phone-1',
  bool accounts = false,
  List<Map<String, Object?>> trialRecoveries = const [],
}) async {
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final directory = _Directory()
    ..accounts = accounts
    ..trialRecoveries = trialRecoveries;
  final store = MemoryDeveloperKeyStore(saved);
  final opened = <Uri>[];
  final console = DeveloperConsole(
    const DirectoryConfig(
      url: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
      key: 'sb_publishable_directory',
    ),
    client: MockClient((request) async => directory.reply(request)),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        developerConsoleProvider.overrideWithValue(console),
        developerKeyStoreProvider.overrideWithValue(store),
        developerUrlOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
        developerDeviceIdProvider.overrideWithValue(() async => deviceId),
      ],
      child: const ClayApp(app: AppIdentity.admin, home: DeveloperScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (directory, store, opened);
}

Future<void> _type(WidgetTester tester, String label, String value) =>
    tester.enterText(
      find.descendant(
        of: find.widgetWithText(ClayTextField, label),
        matching: find.byType(TextField),
      ),
      value,
    );

void main() {
  testWidgets('كلمة سر خاطئة تُرفض، والصحيحة تُحفظ وتعرض المدارس', (
    tester,
  ) async {
    final (_, store, _) = await _open(tester);
    await _type(tester, 'كلمة سر المطوّر', 'wrong');
    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();
    expect(find.text(DeveloperFailure.denied.message), findsOneWidget);
    expect(store.value, isNull);

    await _type(tester, 'كلمة سر المطوّر', 'developer-secret');
    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();
    expect(store.value, 'developer-secret');
    // طلب استعادة معلَّق: يُفتح تبويبه أولاً.
    expect(find.text('كلمات السر (1)'), findsOneWidget);
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();
    expect(find.text('أكاديمية أثينة'), findsOneWidget);
    expect(find.text('متوقفة منذ 2026/11/30'), findsOneWidget);
  });

  testWidgets('ميزات مدرسة: يُرسل ما تغيّر وحده، والافتراضي يحذف الاستثناء', (
    tester,
  ) async {
    final (directory, _, _) = await _open(tester, saved: 'developer-secret');
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ميزات خاصة'), findsNothing);

    await tester.tap(find.text('ميزات المدرسة'));
    await tester.pumpAndSettle();
    expect(find.text('ميزات أكاديمية أثينة'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('feature:assistant')),
        matching: find.text('موقوفة'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(directory.featureCalls, [
      {
        'p_key': 'developer-secret',
        'p_slug': 'athena',
        'p_feature': 'assistant',
        'p_value': false,
      },
    ]);
    expect(find.text('ميزات خاصة: المساعد الذكي (موقوفة)'), findsOneWidget);

    // إعادته إلى الافتراضي.
    await tester.tap(find.text('ميزات المدرسة'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('feature:assistant')),
        matching: find.text('افتراضي (مشغّلة)'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(directory.featureCalls.last['p_value'], isNull);
    expect(directory.featureCalls, hasLength(2));
    expect(find.textContaining('ميزات خاصة'), findsNothing);
  });

  testWidgets('العربون يعطي شهراً، والباقي يجعل البرنامج نهائياً', (
    tester,
  ) async {
    final (directory, _, _) = await _open(tester, saved: 'developer-secret');
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('تسجيل العربون (شهر)'));
    await tester.pumpAndSettle();
    expect(find.text('${LicenseTerms.deposit}'), findsOneWidget);
    await tester.tap(find.text('تسجيل'));
    await tester.pumpAndSettle();
    expect(directory.calls['dev_record_payment'], {
      'p_key': 'developer-secret',
      'p_slug': 'athena',
      'p_amount': LicenseTerms.deposit,
      'p_kind': 'deposit',
      'p_note': null,
    });
    expect(find.text('حتى 2027/1/7'), findsOneWidget);

    await tester.tap(find.text('تسجيل الباقي (نهائي)'));
    await tester.pumpAndSettle();
    // المقترح: ما بقي من السعر.
    expect(find.text('${LicenseTerms.remainder}'), findsOneWidget);
    await tester.tap(find.text('تسجيل'));
    await tester.pumpAndSettle();
    expect(directory.calls['dev_record_payment']!['p_kind'], 'remainder');
    expect(find.text('نهائي'), findsOneWidget);
    expect(find.text('تسجيل العربون (شهر)'), findsNothing);
    expect(
      find.text(
        'دفعت ${Money.format(LicenseTerms.price)} من '
        '${Money.format(LicenseTerms.price)}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('طلب استعادة: كلمة سر مؤقتة تُرسل عبر واتساب ويُغلق الطلب', (
    tester,
  ) async {
    final (directory, _, opened) = await _open(
      tester,
      saved: 'developer-secret',
    );
    expect(find.text('أحمد بن علي'), findsOneWidget);
    expect(find.text('أستاذ · أكاديمية أثينة'), findsOneWidget);
    await tester.tap(find.text('إنشاء كلمة سر مؤقتة'));
    await tester.pumpAndSettle();

    final school = directory.calls['complete_password_recovery']!;
    expect(school['p_token'], 't' * 64);
    final password = school['p_password']! as String;
    expect(password.length, greaterThanOrEqualTo(8));
    expect(directory.calls['dev_resolve_recovery']!['p_status'], 'done');
    expect(find.text(password), findsOneWidget);
    expect(find.text('الدخول: أحمد بن علي'), findsOneWidget);

    await tester.tap(find.text('إرسال عبر واتساب'));
    await tester.pumpAndSettle();
    expect(opened.single.path, '/213661234567');
    expect(opened.single.queryParameters['text'], contains(password));

    await tester.tap(find.text('تم'));
    await tester.pumpAndSettle();
    expect(find.text('كلمات السر (0)'), findsOneWidget);
    expect(find.text('لا طلبات استعادة كلمة سر الآن.'), findsOneWidget);
  });

  testWidgets('طلب من تجربة: يسأل المطوّر الرقم المسجّل ثم يوافق', (
    tester,
  ) async {
    final (directory, _, opened) = await _open(
      tester,
      saved: 'developer-secret',
      trialRecoveries: [
        {
          'id': 'q1',
          'code': '4821',
          'name': 'عمر',
          'phone': '0770123456',
          'school_name': 'مدرسة النور',
          'platform': 'windows',
          'label': 'PC-AMAR',
          'created_at': '2026-12-07T09:42:00Z',
        },
      ],
    );
    expect(find.text('كلمات السر (2)'), findsOneWidget);
    expect(find.text('رقم الطلب: 4821'), findsOneWidget);
    expect(find.text('مدرسة النور · PC-AMAR'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'واتساب'));
    expect(opened.single.path, '/213770123456');

    // التراجع عند السؤال لا يوافق.
    await tester.tap(find.widgetWithText(ClayButton, 'موافقة'));
    await tester.pumpAndSettle();
    expect(find.textContaining('أن الطلب منه؟'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'إلغاء'));
    await tester.pumpAndSettle();
    expect(directory.calls, isNot(contains('dev_resolve_trial_recovery')));

    await tester.tap(find.widgetWithText(ClayButton, 'موافقة'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'موافقة').last);
    await tester.pumpAndSettle();
    expect(directory.calls['dev_resolve_trial_recovery'], {
      'p_key': 'developer-secret',
      'p_id': 'q1',
      'p_approve': true,
    });
    expect(find.text('كلمات السر (1)'), findsOneWidget);
    expect(find.text('رقم الطلب: 4821'), findsNothing);
  });

  testWidgets('طلب من تجربة بلا رقم: تحذير، ولا واتساب، ويُتجاهل', (
    tester,
  ) async {
    final (directory, _, _) = await _open(
      tester,
      saved: 'developer-secret',
      trialRecoveries: [
        {
          'id': 'q2',
          'code': '0007',
          'platform': 'android',
          'created_at': '2026-12-07T09:42:00Z',
        },
      ],
    );
    expect(find.text('تجربة بلا اسم'), findsOneWidget);
    expect(find.textContaining('لا رقم مسجّل'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'واتساب'), findsNothing);
    await tester.tap(find.widgetWithText(ClayButton, 'تجاهل').first);
    await tester.pumpAndSettle();
    expect(directory.calls['dev_resolve_trial_recovery']!['p_approve'], false);
  });

  testWidgets('تسجيل الجهاز للإشعارات، والخروج ينسى كلمة السر', (tester) async {
    final (directory, store, _) = await _open(
      tester,
      saved: 'developer-secret',
    );
    await tester.tap(find.byTooltip('إشعارات هذا الجهاز'));
    await tester.pumpAndSettle();
    expect(directory.devices, ['fid-developer-phone-1']);

    await tester.tap(find.byTooltip('خروج المطوّر'));
    await tester.pumpAndSettle();
    expect(store.value, isNull);
    expect(find.text('كلمة سر المطوّر'), findsOneWidget);
  });

  testWidgets('التجارب: الاسم والرقم وحالها، وواتساب، وتعليم المتابعة', (
    tester,
  ) async {
    final (directory, _, opened) = await _open(
      tester,
      saved: 'developer-secret',
    );
    await tester.tap(find.text('التجارب (2)'));
    await tester.pumpAndSettle();
    expect(find.text('بلا اسم: 4'), findsOneWidget);
    expect(find.text('جارية: 1'), findsOneWidget);
    expect(find.text('كريم بن علي'), findsOneWidget);
    expect(find.text('جارية حتى 2026/12/9'), findsOneWidget);
    // تجربة من إصدار سابق: يُعرض وقت بدئها الحقيقي فتظهر منتهية.
    expect(find.text('سعاد'), findsOneWidget);
    expect(find.text('انتهت 2026/11/23'), findsOneWidget);

    await tester.tap(find.text('واتساب').first);
    await tester.pumpAndSettle();
    expect(opened.single.path, '/213550123456');
    expect(opened.single.queryParameters['text'], contains('كريم بن علي'));

    await tester.tap(find.text('تمّت المتابعة').first);
    await tester.pumpAndSettle();
    expect(directory.calls['dev_follow_trial'], {
      'p_key': 'developer-secret',
      'p_device': 'c' * 64,
      'p_followed': true,
    });
    expect(directory.followed, isTrue);
    expect(find.text('لم تُتابَع: 1'), findsOneWidget);
  });

  testWidgets('التجارب: مدة تجربة كل شخص تُغيَّر على حدة', (tester) async {
    final (directory, _, _) = await _open(tester, saved: 'developer-secret');
    await tester.tap(find.text('التجارب (2)'));
    await tester.pumpAndSettle();
    expect(find.text('مدة التجربة: 3 يوماً'), findsNWidgets(2));
    await tester.tap(find.byKey(ValueKey('trial-days-${'c' * 64}')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '14'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(directory.calls['dev_set_trial_days'], {
      'p_key': 'developer-secret',
      'p_device': 'c' * 64,
      'p_days': 14,
    });
    // الشخص نفسه صارت مدته 14 ويظهر انتهاؤها الجديد، والآخر لم يتغيّر.
    expect(find.text('مدة التجربة: 14 يوماً'), findsOneWidget);
    expect(find.text('مدة التجربة: 3 يوماً'), findsOneWidget);
    expect(find.text('جارية حتى 2026/12/20'), findsOneWidget);
  });

  testWidgets('كلمة سر محفوظة لم تعد صحيحة تُنسى', (tester) async {
    final (_, store, _) = await _open(tester, saved: 'old-secret');
    expect(store.value, isNull);
    expect(find.text(DeveloperFailure.denied.message), findsOneWidget);
  });

  testWidgets('دون إشعارات على الجهاز يُخبر المطوّر ولا يسجّل شيئاً', (
    tester,
  ) async {
    final (directory, _, _) = await _open(
      tester,
      saved: 'developer-secret',
      deviceId: null,
    );
    await tester.tap(find.byTooltip('إشعارات هذا الجهاز'));
    await tester.pumpAndSettle();
    expect(directory.devices, isEmpty);
    expect(find.textContaining('الإشعارات غير متاحة'), findsOneWidget);
  });

  testWidgets(
    'الضغطة المطوّلة على اسم التطبيق تفتح واجهة المطوّر من شاشة الربط (قبل الاتصال بمدرسة)',
    (tester) async {
      // شاشات الربط ودليل المدارس واختيار المدرسة خارج ProviderScope المدرسة.
      AuthScaffold.developerEntry = openDeveloperScreen;
      addTearDown(() => AuthScaffold.developerEntry = null);
      await tester.pumpWidget(
        const ClayApp(
          app: AppIdentity.admin,
          home: AuthScaffold(
            app: AppIdentity.admin,
            title: 'ربط الجهاز',
            children: [],
          ),
        ),
      );
      await tester.longPress(find.text(AppIdentity.admin.displayName));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DeveloperScreen), findsOneWidget);
    },
  );

  testWidgets('المدارس: آخر نشاط كل تطبيق، ولا شارة لمدرسة نشطة', (
    tester,
  ) async {
    await _open(tester, saved: 'developer-secret', accounts: true);
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'آخر نشاط: الإدارة منذ 5 د · الأساتذة أمس · الأولياء لم يُرَ بعد',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('لا نشاط'), findsNothing);
  });

  testWidgets('المدارس: دليل قديم بلا آخر ظهور يعرض «لم يُرَ بعد» وشارة', (
    tester,
  ) async {
    await _open(tester, saved: 'developer-secret');
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('الإدارة لم يُرَ بعد'), findsOneWidget);
    expect(find.text('لا نشاط بعد'), findsOneWidget);
  });

  testWidgets('حسابات التجربة: الأجهزة وآخر الظهور والتصفية والدمج', (
    tester,
  ) async {
    final (directory, _, _) = await _open(
      tester,
      saved: 'developer-secret',
      accounts: true,
    );
    await tester.tap(find.text('التجارب (2)'));
    await tester.pumpAndSettle();
    expect(find.text('حسابات: 2'), findsOneWidget);
    expect(find.text('الأجهزة (2)'), findsOneWidget);
    expect(find.textContaining('PC-KARIM · Dell Latitude'), findsOneWidget);
    expect(find.textContaining('تلاميذ 42'), findsOneWidget);
    expect(find.text('آخر ظهور: منذ 30 د'), findsOneWidget);
    expect(find.text('آخر ظهور: لم يُرَ بعد'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'منتهية'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('trial-account-acc-1')), findsNothing);
    expect(find.byKey(const ValueKey('trial-account-acc-2')), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'الكل'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trial-merge-acc-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('سيبقى الأقدم'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('merge-acc-2')));
    await tester.pumpAndSettle();
    expect(directory.calls['dev_merge_trials'], {
      'p_key': 'developer-secret',
      'p_a': 'acc-1',
      'p_b': 'acc-2',
    });
    expect(find.text('حسابات: 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('trial-merge-acc-1')), findsNothing);
  });

  testWidgets('حساب التجربة يفتح معالج التحويل', (tester) async {
    await _open(tester, saved: 'developer-secret', accounts: true);
    await tester.tap(find.text('التجارب (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trial-convert-acc-1')));
    await tester.pumpAndSettle();
    expect(find.text('تحويل التجربة إلى مدرسة نشطة'), findsOneWidget);
    expect(find.text('مدرسة النور'), findsOneWidget);
  });

  testWidgets('العربون اليدوي «دون تمديد» يرسل p_extend=false', (tester) async {
    final (directory, _, _) = await _open(tester, saved: 'developer-secret');
    await tester.tap(find.text('المدارس (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل العربون (شهر)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('يضيف شهراً آخر'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('payment-no-extend')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تسجيل'));
    await tester.pumpAndSettle();
    expect(directory.calls['dev_record_payment']?['p_extend'], isFalse);
  });
}
