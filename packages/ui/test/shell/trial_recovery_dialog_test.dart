import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'license_test_support.dart';

const _phone = '0550123456';
const _forgotten = 'forgotten-1';
const _chosen = 'chosen-again-2';
const _partner = 'partner-pass-5';

final _tabs = [
  AppTab(
    path: '/home',
    destination: const ClayDestination(label: 'الرئيسية', icon: ClayIcons.home),
    builder: (_) => const Text('صفحة الرئيسية'),
  ),
  AppTab(
    path: '/account',
    destination: const ClayDestination(
      label: 'حسابي',
      icon: ClayIcons.settings,
    ),
    builder: (_) => const AccountScreen(),
  ),
];

/// دليل وهمي بدوال 0016: طلب واحد لكل رمز.
class _Directory {
  final Map<String, String> status = {};
  final List<String> calls = [];
  bool offline = false;

  late final client = TrialRecoveryClient(
    const DirectoryConfig(
      url: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
      key: 'sb_publishable_directory',
    ),
    client: MockClient((request) async {
      if (offline) throw const SocketException('down');
      final name = request.url.pathSegments.last;
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final token = body['p_token']! as String;
      expect(body['p_device'], 'device-a');
      calls.add(name);
      if (name == 'trial_recovery_request') status[token] = 'pending';
      if (name == 'trial_recovery_use') {
        final ok = status[token] == 'approved';
        if (ok) status[token] = 'used';
        return _json({'ok': ok});
      }
      return _json({
        'status': status[token] ?? 'none',
        'code': '4821',
        'phone_hint': '05•••••456',
      });
    }),
  );

  void answer(String value) => status.updateAll((_, _) => value);
}

http.Response _json(Object? body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// تجربة محلية صاحبها خرج من حسابه ونسي كلمة السر.
Future<AppRuntime> _trial(WidgetTester tester) async {
  final runtime = (await tester.runAsync(() async {
    final runtime = await startTestRuntime(localMode: true);
    await runtime.localGateway!.createFirstOwner(
      email: _phone,
      displayName: 'عمر',
      password: _forgotten,
    );
    return runtime;
  }))!;
  addTearDown(
    () => tester.runAsync(() async {
      await runtime.auth.dispose();
      await runtime.db.close();
    }),
  );
  return runtime;
}

/// صاحب التجربة الثاني، من جهاز رُبط بعدها.
Future<void> _secondOwner(WidgetTester tester, AppRuntime runtime) =>
    tester.runAsync(() async {
      await runtime.db
          .into(runtime.db.userAccounts)
          .insert(
            UserAccountsCompanion.insert(
              id: 'second-owner',
              createdAt: DateTime.now().millisecondsSinceEpoch + 1000,
              updatedAt: 1,
              email: LoginCredentials.emailForPhone('0661234567'),
              role: UserRole.owner.code,
              mustChangePassword: const Value(false),
            ),
          );
      await runtime.localGateway!.setPassword('second-owner', _partner);
    });

Future<void> _open(
  WidgetTester tester,
  AppRuntime runtime,
  _Directory directory, {
  bool linked = true,
}) async {
  final app = ProviderScope(
    overrides: [
      runtimeProvider.overrideWithValue(runtime),
      trialRecoveryClientProvider.overrideWithValue(directory.client),
      tutorialWelcomeEnabledProvider.overrideWithValue(false),
      sessionCloserEnabledProvider.overrideWithValue(false),
    ],
    child: SchoolApp(tabs: _tabs),
  );
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    linked
        ? TrialLinkScope(
            controller: TrialLinkController(
              service: FakeTrialLinks(),
              identity: () async => const TrialDeviceIdentity(
                primary: 'device-a',
                platform: 'android',
              ),
              onLinked: (_) async {},
              refreshClaim: () async {},
              promptBox: () async => MemoryJsonBox(),
            ),
            child: app,
          )
        : app,
  );
  await tester.pump(const Duration(seconds: 1));
  await _settle(tester);
}

/// الاشتقاق والقاعدة بوقت حقيقي، والحركات بوقت الاختبار.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.tap(find.text(label).last);
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String label, String value) =>
    tester.enterText(
      find.descendant(
        of: find.widgetWithText(ClayTextField, label),
        matching: find.byType(TextField),
      ),
      value,
    );

Future<bool> _opens(
  WidgetTester tester,
  AppRuntime runtime,
  String password, {
  String phone = _phone,
}) async => (await tester.runAsync(() async {
  final gateway = await LocalAuthGateway.open(runtime.db);
  try {
    await gateway.signIn(
      email: LoginCredentials.emailForPhone(phone),
      password: password,
    );
    return true;
  } on AuthFailureException {
    return false;
  }
}))!;

void main() {
  appTest('من شاشة الدخول: طلب، فموافقة، فكلمة جديدة ودخول', (tester) async {
    final runtime = await _trial(tester);
    final directory = _Directory();
    await _open(tester, runtime, directory);

    await _tap(tester, 'نسيت كلمة السر؟');
    expect(find.textContaining('أرسل طلباً إلى المطوّر'), findsOneWidget);
    expect(directory.calls, isEmpty, reason: 'لا طلب قبل أن يضغط');
    await _tap(tester, 'إرسال الطلب');
    expect(find.text('4821'), findsOneWidget);
    expect(find.textContaining('05•••••456'), findsOneWidget);
    expect(find.text('كلمة السر الجديدة'), findsNothing);

    // بلا واتساب على الجهاز: الرسالة والرقم للنسخ.
    await _tap(tester, 'إرسال الرقم عبر واتساب');
    expect(find.text('تعذّر فتح واتساب'), findsOneWidget);
    expect(find.textContaining('رقم الطلب: 4821'), findsOneWidget);
    await _tap(tester, 'إغلاق');

    directory.answer('approved');
    await tester.pump(TrialRecoveryDialog.pollEvery);
    await _settle(tester);
    expect(find.textContaining(_phone), findsOneWidget, reason: 'رقم دخوله');
    await _type(tester, 'كلمة السر الجديدة', _chosen);
    await _type(tester, 'تأكيد كلمة السر الجديدة', 'different-3');
    await _tap(tester, 'حفظ ودخول');
    expect(find.text('كلمتا السر غير متطابقتين'), findsOneWidget);
    expect(directory.calls, isNot(contains('trial_recovery_use')));

    await _type(tester, 'تأكيد كلمة السر الجديدة', _chosen);
    await _tap(tester, 'حفظ ودخول');
    expect(runtime.auth.current?.role, UserRole.owner);
    expect(find.text('صفحة الرئيسية'), findsOneWidget);
    expect(find.byType(TrialRecoveryDialog), findsNothing);
    expect(await _opens(tester, runtime, _chosen), isTrue);
    expect(await _opens(tester, runtime, _forgotten), isFalse);
    expect(
      await tester.runAsync(
        () =>
            DevicePreferences(runtime.db)
                .read(DevicePreferences.trialRecoveryKey),
      ),
      isNull,
    );
  });

  appTest('إغلاق التطبيق والانقطاع لا يضيعان الطلب، والمرفوض يُعاد', (
    tester,
  ) async {
    final runtime = await _trial(tester);
    final directory = _Directory();
    await _open(tester, runtime, directory);
    await _tap(tester, 'نسيت كلمة السر؟');
    await _tap(tester, 'إرسال الطلب');
    expect(find.text('4821'), findsOneWidget);

    // أُغلق التطبيق وفُتح بلا إنترنت: يُسأل عن الطلب نفسه ولا يُرسل غيره.
    directory.offline = true;
    await _open(tester, runtime, directory);
    await _tap(tester, 'نسيت كلمة السر؟');
    expect(find.textContaining('لا اتصال بالإنترنت'), findsOneWidget);
    expect(find.text('إرسال الطلب'), findsNothing);
    directory.offline = false;
    await _tap(tester, 'إعادة المحاولة');
    expect(find.text('4821'), findsOneWidget);
    expect(directory.status, hasLength(1));

    directory.answer('dismissed');
    await tester.pump(TrialRecoveryDialog.pollEvery);
    await _settle(tester);
    expect(find.textContaining('لم يوافق المطوّر'), findsOneWidget);
    await _tap(tester, 'طلب جديد');
    expect(find.text('4821'), findsOneWidget);
    expect(directory.status, hasLength(2));
    expect(await _opens(tester, runtime, _forgotten), isTrue);
  });

  appTest('موافقة انتهت قبل الحفظ: تبقى الكلمة القديمة', (tester) async {
    final runtime = await _trial(tester);
    final directory = _Directory();
    await _open(tester, runtime, directory);
    await _tap(tester, 'نسيت كلمة السر؟');
    await _tap(tester, 'إرسال الطلب');
    directory.answer('approved');
    await tester.pump(TrialRecoveryDialog.pollEvery);
    await _settle(tester);
    await _type(tester, 'كلمة السر الجديدة', _chosen);
    await _type(tester, 'تأكيد كلمة السر الجديدة', _chosen);
    directory.answer('expired');
    await _tap(tester, 'حفظ ودخول');
    expect(find.textContaining('انتهت صلاحية هذا الطلب'), findsOneWidget);
    expect(runtime.auth.current, isNull);
    expect(await _opens(tester, runtime, _forgotten), isTrue);
    expect(await _opens(tester, runtime, _chosen), isFalse);
  });

  appTest('مالكان في تجربة رُبطت: تتغيّر كلمة المختار وحده', (tester) async {
    final runtime = await _trial(tester);
    await _secondOwner(tester, runtime);
    final directory = _Directory();
    await _open(tester, runtime, directory);
    await _tap(tester, 'نسيت كلمة السر؟');
    await _tap(tester, 'إرسال الطلب');
    directory.answer('approved');
    await tester.pump(TrialRecoveryDialog.pollEvery);
    await _settle(tester);
    await tester.tap(find.byType(DropdownButton<String>));
    await _settle(tester);
    await tester.tap(find.textContaining('0661234567').last);
    await _settle(tester);
    await _type(tester, 'كلمة السر الجديدة', _chosen);
    await _type(tester, 'تأكيد كلمة السر الجديدة', _chosen);
    await _tap(tester, 'حفظ ودخول');
    expect(runtime.auth.current?.accountId, 'second-owner');
    expect(await _opens(tester, runtime, _chosen, phone: '0661234567'), isTrue);
    expect(await _opens(tester, runtime, _forgotten), isTrue);
  });

  appTest('من «حسابي» لمن هو داخل ونسي كلمته', (tester) async {
    final runtime = await _trial(tester);
    await _secondOwner(tester, runtime);
    await tester.runAsync(
      () => runtime.auth.signIn(email: '0661234567', password: _partner),
    );
    final directory = _Directory();
    await _open(tester, runtime, directory);
    await tester.tap(find.text('حسابي').last);
    await _settle(tester);
    await _tap(tester, 'تغيير كلمة السر');
    await _tap(tester, 'نسيت كلمة السر؟');
    expect(find.byType(TrialRecoveryDialog), findsOneWidget);
    expect(find.text('كلمة السر الحالية'), findsNothing);
    await _tap(tester, 'إرسال الطلب');
    directory.answer('approved');
    await tester.pump(TrialRecoveryDialog.pollEvery);
    await _settle(tester);
    await _type(tester, 'كلمة السر الجديدة', _chosen);
    await _type(tester, 'تأكيد كلمة السر الجديدة', _chosen);
    await _tap(tester, 'حفظ ودخول');
    expect(find.byType(TrialRecoveryDialog), findsNothing);
    // كلمته هو، لا كلمة صاحب التجربة الأول.
    expect(runtime.auth.current?.accountId, 'second-owner');
    expect(await _opens(tester, runtime, _chosen, phone: '0661234567'), isTrue);
    expect(await _opens(tester, runtime, _forgotten), isTrue);
  });

  appTest('مدرسة على خادم: لا طلب تجربة من «حسابي»', (tester) async {
    final runtime = (await tester.runAsync(() async {
      final runtime = await startTestRuntime(
        accounts: const [
          TestAccount(
            id: 'owner',
            email: 'owner@school.test',
            password: _forgotten,
            role: UserRole.owner,
            displayName: 'عمر',
          ),
        ],
      );
      await runtime.auth.signIn(
        email: 'owner@school.test',
        password: _forgotten,
      );
      return runtime;
    }))!;
    addTearDown(
      () => tester.runAsync(() async {
        await runtime.auth.dispose();
        await runtime.db.close();
      }),
    );
    await _open(tester, runtime, _Directory());
    await tester.tap(find.text('حسابي').last);
    await _settle(tester);
    await _tap(tester, 'تغيير كلمة السر');
    expect(find.text('كلمة السر الحالية'), findsOneWidget);
    expect(find.text('نسيت كلمة السر؟'), findsNothing);
  });

  appTest('لا زر حيث لا يعرف الدليل تجربة الجهاز', (tester) async {
    final runtime = await _trial(tester);
    await _open(tester, runtime, _Directory(), linked: false);
    expect(find.text('دخول'), findsOneWidget);
    expect(find.text('نسيت كلمة السر؟'), findsNothing);
  });
}
