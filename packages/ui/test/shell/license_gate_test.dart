import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'license_test_support.dart';

const _url = 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';

Widget _host(LicenseController controller) => ClayApp(
  app: controller.app,
  home: Scaffold(
    body: LicenseScope(controller: controller, child: const LicenseBanner()),
  ),
);

LicenseController _school(
  TestClock clock,
  FakeLicenseService service, {
  AppIdentity app = AppIdentity.admin,
  MemoryJsonBox? box,
}) => LicenseController.school(
  keeper: LicenseKeeper(
    service: service,
    box: box ?? MemoryJsonBox(),
    schoolUrl: _url,
    clock: clock.call,
  ),
  app: app,
  schoolName: 'مدرسة النور',
  opener: (_) async => true,
);

/// يفكّ الشجرة ثم يغلق المتابع: مؤقته يجب أن يزول قبل أن يتحقق الإطار من المؤقتات المعلّقة.
Future<void> disposeAfter(WidgetTester tester, LicenseController c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

void main() {
  group('LicenseController', () {
    appTest('التجربة: ثلاثة أيام ثم الحجب، وتتبع الساعة كل دقيقة', (
      tester,
    ) async {
      final clock = TestClock();
      final store = TrialStore(MemoryJsonBox(), clock: clock.call);
      await store.start();
      final controller = LicenseController.trial(
        trialStore: store,
        app: AppIdentity.admin,
      );
      await controller.start();
      expect(
        controller.snapshot,
        const LicenseSnapshot(LicenseMode.trial, daysLeft: 3),
      );

      clock.now = clock.now.add(const Duration(days: 2, hours: 5));
      await tester.pump(const Duration(minutes: 1));
      expect(controller.snapshot.daysLeft, 1);
      expect(controller.snapshot.blocked, isFalse);

      clock.now = clock.now.add(const Duration(days: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(controller.snapshot.blocked, isTrue);
      await disposeAfter(tester, controller);
    });

    appTest('الترخيص: عربون ينقص، وللأبد لا يظهر، والتعذّر لا يحجب', (
      tester,
    ) async {
      final clock = TestClock();
      final service = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.deposit,
          until: clock.now.add(const Duration(days: 5)),
          serverNow: clock.now,
        );
      final controller = _school(clock, service);
      await controller.start();
      await tester.pump();
      expect(
        controller.snapshot,
        const LicenseSnapshot(LicenseMode.deposit, daysLeft: 5),
      );

      service.offline = true;
      expect(await controller.refresh(), isFalse);
      expect(controller.snapshot.blocked, isFalse, reason: 'التعذّر لا يحجب');

      service
        ..offline = false
        ..info = LicenseInfo(kind: LicenseKind.perpetual, serverNow: clock.now);
      expect(await controller.refresh(), isTrue);
      expect(controller.snapshot, LicenseSnapshot.none);
      await disposeAfter(tester, controller);
    });

    appTest('يسأل الدليل كل ساعة لا كل دقيقة', (tester) async {
      final clock = TestClock();
      final service = FakeLicenseService();
      final controller = _school(clock, service);
      await controller.start();
      await tester.pump();
      expect(service.asked, hasLength(1));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(service.asked, hasLength(1));
      for (var i = 0; i < 31; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(service.asked, hasLength(2));
      await disposeAfter(tester, controller);
    });
  });

  group('LicenseBanner', () {
    appTest('التجربة: أيامها المتبقية وزر طلب المدرسة الحقيقية', (
      tester,
    ) async {
      final clock = TestClock();
      final store = TrialStore(MemoryJsonBox(), clock: clock.call);
      await store.start();
      final controller = LicenseController.trial(
        trialStore: store,
        app: AppIdentity.admin,
        opener: (_) async => true,
      );
      await controller.start();
      await tester.pumpWidget(_host(controller));
      expect(find.text('تجربة محلية: بقي 3 أيام'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'اطلب مدرستك'), findsOneWidget);

      clock.now = clock.now.add(const Duration(days: 2, hours: 6));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('تجربة محلية: بقي يوم واحد'), findsOneWidget);
      await disposeAfter(tester, controller);
    });

    appTest('عربون: لا شيء قبل آخر أسبوع، ثم تنبيه بالباقي، وللأبد لا شيء', (
      tester,
    ) async {
      final clock = TestClock();
      final service = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.deposit,
          until: clock.now.add(const Duration(days: 20)),
          serverNow: clock.now,
        );
      final controller = _school(clock, service);
      await controller.start();
      await tester.pumpWidget(_host(controller));
      expect(find.byType(ClayButton), findsNothing);

      clock.now = clock.now.add(const Duration(days: 14));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('ينتهي شهر العربون بعد 6 أيام'), findsOneWidget);
      expect(find.textContaining('36000'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'ادفع الباقي'), findsOneWidget);

      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
      );
      await controller.refresh();
      await tester.pump();
      expect(find.byType(ClayButton), findsNothing);
      expect(find.textContaining('36000'), findsNothing);
      await disposeAfter(tester, controller);
    });

    appTest('الأستاذ لا يرى بطاقة الدفع ولو اقترب الأجل', (tester) async {
      final clock = TestClock();
      final service = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.deposit,
          until: clock.now.add(const Duration(days: 2)),
          serverNow: clock.now,
        );
      final controller = _school(clock, service, app: AppIdentity.teacher);
      await controller.start();
      await tester.pumpWidget(_host(controller));
      expect(find.byType(ClayButton), findsNothing);
      await disposeAfter(tester, controller);
    });

    appTest('خارج النطاق (بلا متابع) لا شيء ولا خطأ', (tester) async {
      await tester.pumpWidget(
        const ClayApp(
          app: AppIdentity.admin,
          home: Scaffold(body: LicenseBanner()),
        ),
      );
      expect(find.byType(ClayButton), findsNothing);
    });
  });

  group('مفاتيح الميزات', () {
    appTest('تصل من الدليل مع الترخيص ويُعلَم بتغيّرها', (tester) async {
      final clock = TestClock();
      final service = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.perpetual,
          serverNow: clock.now,
          features: const SchoolFeatureSwitches({'assistant': false}),
        );
      final controller = _school(clock, service);
      var notified = 0;
      controller.addListener(() => notified++);
      expect(controller.features, SchoolFeatureSwitches.none);
      await controller.start();
      await tester.pump();
      await tester.pump();
      expect(controller.features.isOn(SchoolFeatureKeys.assistant), isFalse);
      expect(controller.snapshot, LicenseSnapshot.none);
      expect(notified, greaterThan(0));

      // المطوّر أعادها إلى الافتراضي: يصل في الفحص التالي.
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
      );
      final before = notified;
      expect(await controller.refresh(), isTrue);
      expect(controller.features, SchoolFeatureSwitches.none);
      expect(notified, before + 1);
      await disposeAfter(tester, controller);
    });
  });

  group('طلب واتساب', () {
    appTest('إن تعذّر فتح واتساب تُعرض الرسالة والرقم لنسخها', (tester) async {
      final clock = TestClock();
      final service = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.deposit,
          until: clock.now.add(const Duration(days: 2)),
          serverNow: clock.now,
        );
      final controller = LicenseController.school(
        keeper: LicenseKeeper(
          service: service,
          box: MemoryJsonBox(),
          schoolUrl: _url,
          clock: clock.call,
        ),
        app: AppIdentity.admin,
        schoolName: 'مدرسة النور',
        opener: (_) async => false,
      );
      await controller.start();
      await tester.pumpWidget(_host(controller));
      await tester.tap(find.widgetWithText(ClayButton, 'ادفع الباقي'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'فتح واتساب'));
      await tester.pumpAndSettle();
      expect(find.text('تعذّر فتح واتساب'), findsOneWidget);
      expect(find.textContaining('+213774752368'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'نسخ الرسالة'), findsOneWidget);
      await disposeAfter(tester, controller);
    });
  });
}
