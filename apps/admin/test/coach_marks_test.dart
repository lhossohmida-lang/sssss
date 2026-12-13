import 'package:admin/admin_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

/// يدع قراءة التقدّم (قاعدة حقيقية) والبحث عن العنصر يكتملان.
Future<void> settleCoach(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  appTest('الجولة: تجبر على ضغط خانة الأفواج، ثم تشرح إنشاء فوج مرة واحدة', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final runtime = await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: const [_owner],
      pages: adminPages,
      tutorialWelcome: true,
    );
    // مثل loginWith لكن بلا انتظار سكون: حلقة الجولة تنبض باستمرار.
    Finder field(String label) => find.descendant(
      of: find
          .ancestor(of: find.text(label), matching: find.byType(Column))
          .first,
      matching: find.byType(TextField),
    );
    await tester.enterText(field('الاسم'), _owner.email);
    await tester.enterText(field('كلمة السر'), _owner.password);
    await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
    await settleCoach(tester);

    expect(find.byKey(const Key('coach-bubble')), findsOneWidget);
    expect(find.textContaining('خانة «الأفواج»'), findsOneWidget);

    // اللمس خارج العنصر المطلوب لا يصل إلى ما تحته.
    await tester.tap(find.text('التلاميذ').last, warnIfMissed: false);
    await settleCoach(tester);
    expect(find.textContaining('خانة «الأفواج»'), findsOneWidget);

    await tester.tap(find.text('أفواج الدعم').last);
    await settleCoach(tester);
    expect(find.textContaining('اضغط «إنشاء فوج»'), findsOneWidget);

    await tester.tap(find.byKey(const Key('coach-skip')));
    await settleCoach(tester);
    expect(find.byKey(const Key('coach-bubble')), findsNothing);

    final saved = await runDb(
      tester,
      () => TutorialProgress(DevicePreferences(runtime.db), _owner.id).load(),
    );
    expect(saved.isDone(CoachTours.token('/dashboard')), isTrue);
    expect(saved.isDone(CoachTours.token('/groups')), isTrue);

    // لا تعود الجولة في الزيارة التالية.
    await tester.tap(find.text('الرئيسية').last);
    await settleCoach(tester);
    expect(find.byKey(const Key('coach-bubble')), findsNothing);
  });
}
