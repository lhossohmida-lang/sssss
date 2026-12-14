import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'license_test_support.dart';

TrialLinkController _controller(
  FakeTrialLinks links, {
  MemoryJsonBox? box,
  TestClock? clock,
  bool canCreate = true,
  List<TrialClaim>? linked,
  List<int>? refreshed,
}) => TrialLinkController(
  service: links,
  identity: () async =>
      const TrialDeviceIdentity(primary: 'device-a', platform: 'android'),
  onLinked: (claim) async => linked?.add(claim),
  refreshClaim: () async => refreshed?.add(1),
  promptBox: () async => box ?? MemoryJsonBox(),
  canCreate: canCreate,
  clock: clock?.call,
  pollEvery: const Duration(seconds: 6),
);

Widget _host(TrialLinkController c, Widget child) => ClayApp(
  app: AppIdentity.admin,
  home: TrialLinkScope(
    controller: c,
    child: Scaffold(body: Center(child: child)),
  ),
);

/// يفكّ الشجرة فتتوقف مؤقتات حوار الرمز.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('دعوة الربط داخل التجربة', () {
    appTest('تظهر مرة في اليوم، و«لا تُظهرها ثانية» يوقفها', (tester) async {
      final box = MemoryJsonBox();
      final clock = TestClock();
      final links = FakeTrialLinks();
      var c = _controller(links, box: box, clock: clock);
      await tester.pumpWidget(_host(c, const TrialLinkPrompt()));
      await tester.pumpAndSettle();
      expect(find.text('اربط تجربتك بجهاز آخر'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'لاحقاً'));
      await tester.pumpAndSettle();

      // اليوم نفسه (تشغيل جديد): لا تظهر.
      c = _controller(links, box: box, clock: clock);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(c, const TrialLinkPrompt()));
      await tester.pumpAndSettle();
      expect(find.text('اربط تجربتك بجهاز آخر'), findsNothing);

      // الغد: تظهر، ثم «لا تُظهرها ثانية».
      clock.now = clock.now.add(const Duration(days: 1));
      c = _controller(links, box: box, clock: clock);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(c, const TrialLinkPrompt()));
      await tester.pumpAndSettle();
      expect(find.text('اربط تجربتك بجهاز آخر'), findsOneWidget);
      await tester.tap(find.text('لا تُظهرها ثانية'));
      await tester.pumpAndSettle();
      expect(box.value?['never'], isTrue);

      clock.now = clock.now.add(const Duration(days: 3));
      c = _controller(links, box: box, clock: clock);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(c, const TrialLinkPrompt()));
      await tester.pumpAndSettle();
      expect(find.text('اربط تجربتك بجهاز آخر'), findsNothing);
    });

    appTest('لا تظهر لحساب مرتبط بأكثر من جهاز', (tester) async {
      final c = _controller(FakeTrialLinks())
        ..noteClaim(TrialClaim(DateTime.utc(2026, 12, 1), devices: 2));
      await tester.pumpWidget(_host(c, const TrialLinkPrompt()));
      await tester.pumpAndSettle();
      expect(find.text('اربط تجربتك بجهاز آخر'), findsNothing);
    });
  });

  group('حوار الرمز', () {
    appTest('الرمز والعدّ والنسخ، ثم «رُبط» حين يُستعمل', (tester) async {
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
      final links = FakeTrialLinks();
      final refreshed = <int>[];
      final c = _controller(links, refreshed: refreshed);
      await tester.pumpWidget(
        _host(
          c,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showTrialLinkCode(context, c),
              child: const Text('افتح'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('افتح'));
      await tester.pump();
      await tester.pump();
      expect(find.text('123 456'), findsOneWidget);
      expect(find.textContaining('صالح 1'), findsOneWidget);

      await tester.tap(find.widgetWithText(ClayButton, 'نسخ'));
      await tester.pump();
      expect(copied, ['123456']);

      // لم يُستعمل بعد.
      await tester.pump(const Duration(seconds: 6));
      expect(links.polled, 1);
      expect(find.byKey(const ValueKey('trial-link-done')), findsNothing);

      links.used = true;
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(find.byKey(const ValueKey('trial-link-done')), findsOneWidget);
      expect(find.textContaining('Samsung A51'), findsOneWidget);
      expect(refreshed, [1]);
      await _unmount(tester);
    });

    appTest('لا إنترنت: رسالة وإعادة المحاولة', (tester) async {
      final links = FakeTrialLinks()..offline = true;
      final c = _controller(links);
      await tester.pumpWidget(_host(c, TrialLinkCodeDialog(controller: c)));
      await tester.pump();
      expect(find.byKey(const ValueKey('trial-link-error')), findsOneWidget);
      links.offline = false;
      await tester.tap(find.widgetWithText(ClayButton, 'إعادة المحاولة'));
      await tester.pump();
      await tester.pump();
      expect(find.text('123 456'), findsOneWidget);
      await _unmount(tester);
    });
  });

  group('إدخال الرمز', () {
    Future<TrialLinkController> openEntry(
      WidgetTester tester,
      FakeTrialLinks links, {
      bool canCreate = true,
      List<TrialClaim>? linked,
    }) async {
      final c = _controller(links, canCreate: canCreate, linked: linked);
      await tester.pumpWidget(_host(c, const TrialLinkEntry()));
      await tester.tap(find.text('ربط تجربة الجهاز'));
      await tester.pumpAndSettle();
      return c;
    }

    appTest('المتصفح يرى «إدخال رمز» وحده', (tester) async {
      await openEntry(tester, FakeTrialLinks(), canCreate: false);
      expect(find.widgetWithText(ClayButton, 'إدخال رمز'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'إنشاء رمز'), findsNothing);
    });

    for (final (failure, message) in [
      (TrialLinkFailure.invalid, 'الرمز غير صحيح أو انتهت صلاحيته'),
      (TrialLinkFailure.rateLimited, 'محاولات كثيرة، انتظر 10 دقائق'),
      (
        TrialLinkFailure.offline,
        'لا اتصال بالإنترنت. أعد المحاولة بعد الاتصال',
      ),
    ]) {
      appTest('فشل الربط: ${failure.name}', (tester) async {
        final links = FakeTrialLinks()
          ..outcome = TrialLinkOutcome.failed(failure);
        await openEntry(tester, links);
        await tester.tap(find.widgetWithText(ClayButton, 'إدخال رمز'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '١٢٣ ٤٥٦');
        await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
        await tester.pumpAndSettle();
        expect(links.redeemed, ['123456'], reason: 'الأرقام العربية تُحوَّل');
        expect(find.text(message), findsOneWidget);
      });
    }

    appTest('رمز ناقص يُرفض دون سؤال الدليل', (tester) async {
      final links = FakeTrialLinks();
      await openEntry(tester, links);
      await tester.tap(find.widgetWithText(ClayButton, 'إدخال رمز'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '12345');
      await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
      await tester.pumpAndSettle();
      expect(links.redeemed, isEmpty);
      expect(find.text('اكتب الرمز من 6 أرقام'), findsOneWidget);
    });

    appTest('رمز صحيح يربط ويغلق الحوار', (tester) async {
      final links = FakeTrialLinks()
        ..outcome = TrialLinkOutcome.linked(
          TrialClaim(DateTime.utc(2026, 12, 1), devices: 2, linked: true),
        );
      final linked = <TrialClaim>[];
      final c = await openEntry(tester, links, linked: linked);
      await tester.tap(find.widgetWithText(ClayButton, 'إدخال رمز'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
      await tester.pumpAndSettle();
      expect(linked, hasLength(1));
      expect(c.devices, 2);
      expect(find.byType(TrialLinkCodeField), findsNothing);
    });
  });

  appTest('بطاقة «مدرستك جاهزة» بالاسم وتلميح الرقم', (tester) async {
    final c = _controller(FakeTrialLinks())
      ..noteClaim(
        TrialClaim(
          DateTime.utc(2026, 12, 1),
          converted: const TrialConversion(
            school: 'مدرسة النور',
            phoneHint: '05•••••368',
          ),
        ),
      );
    await tester.pumpWidget(_host(c, const TrialConvertedNotice()));
    expect(find.textContaining('مدرسة النور'), findsOneWidget);
    expect(find.textContaining('05•••••368'), findsOneWidget);
  });

  appTest('البطاقة العليا في التجربة: الأجهزة المربوطة وزر «ربط جهاز»', (
    tester,
  ) async {
    final clock = TestClock();
    final store = TrialStore(MemoryJsonBox(), clock: clock.call);
    await tester.runAsync(store.start);
    final license = LicenseController.trial(
      trialStore: store,
      app: AppIdentity.admin,
      opener: (_) async => true,
    );
    await tester.runAsync(license.start);
    final c = _controller(FakeTrialLinks(), box: MemoryJsonBox({'never': true}))
      ..noteClaim(TrialClaim(clock.now, devices: 3));
    await tester.pumpWidget(
      _host(c, LicenseScope(controller: license, child: const LicenseBanner())),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('مرتبطة بـ3 أجهزة'), findsOneWidget);
    expect(find.text('ربط جهاز'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    license.dispose();
  });
}
