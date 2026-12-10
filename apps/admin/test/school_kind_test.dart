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

Future<AppRuntime> _boot(WidgetTester tester, {bool withGroup = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 1800);
  addTearDown(tester.view.reset);
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [_owner],
    pages: adminPages,
    schoolKindPrompt: true,
  );
  if (withGroup) {
    final db = runtime.db;
    await runDb(tester, () async {
      await db.customStatement(
        "INSERT INTO subjects (id, created_at, updated_at, name, monthly_price) VALUES ('m', 1, 1, 'رياضيات', 2000)",
      );
      await db.customStatement(
        "INSERT INTO teachers (id, created_at, updated_at, name, phone, email, qr_code) VALUES ('t', 1, 1, 'كمال', '0660000001', 't@x.local', 'T-1')",
      );
      await db.customStatement(
        "INSERT INTO groups (id, created_at, updated_at, number, subject_id, teacher_id) VALUES ('g', 1, 1, 1, 'm', 't')",
      );
    });
  }
  await loginWith(tester, _owner.email, _owner.password);
  return runtime;
}

Future<SchoolSettings> _settings(WidgetTester tester, AppRuntime runtime) =>
    SettingsService(runtime.db, runtime.writer).load();

void main() {
  appTest('مدرسة جديدة: يُسأل المدير، و«دعم» فقط تبقي الأفواج', (tester) async {
    final runtime = await _boot(tester);
    expect(find.text('ما نوع مدرستك؟'), findsOneWidget);
    // «متابعة» معطّل قبل أي اختيار.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('kind-continue')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('kind-support')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kind-continue')));
    await tester.pumpAndSettle();
    final s = await _settings(tester, runtime);
    expect(s.featuresChosen, isTrue);
    expect(s.supportGroupsEnabled, isTrue);
    expect(s.privateClassesEnabled, isFalse);
    expect(find.text('ما نوع مدرستك؟'), findsNothing);
    expect(find.text('أفواج الدعم'), findsWidgets);
    expect(find.text('الأقسام'), findsNothing);
  });

  appTest('«خاصة» فقط: تظهر «الأقسام» بدل «أفواج الدعم» في الشريط', (
    tester,
  ) async {
    final runtime = await _boot(tester);
    await tester.tap(find.byKey(const ValueKey('kind-private')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kind-continue')));
    await tester.pumpAndSettle();
    final s = await _settings(tester, runtime);
    expect(s.privateClassesEnabled, isTrue);
    expect(s.supportGroupsEnabled, isFalse);
    expect(find.text('الأقسام'), findsWidgets);
    expect(find.text('أفواج الدعم'), findsNothing);
  });

  appTest('الاثنان: «أفواج الدعم» في الشريط و«الأقسام» تحت «المزيد»', (
    tester,
  ) async {
    await _boot(tester);
    await tester.tap(find.byKey(const ValueKey('kind-private')));
    await tester.tap(find.byKey(const ValueKey('kind-support')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kind-continue')));
    await tester.pumpAndSettle();
    expect(find.text('أفواج الدعم'), findsWidgets);
    await tester.tap(find.text('المزيد').last);
    await tester.pumpAndSettle();
    expect(find.text('الأقسام'), findsWidgets);
  });

  appTest('مدرسة قائمة فيها فوج: لا سؤال، وتُضبط على أفواج الدعم بصمت', (
    tester,
  ) async {
    final runtime = await _boot(tester, withGroup: true);
    expect(find.text('ما نوع مدرستك؟'), findsNothing);
    final s = await _settings(tester, runtime);
    expect(s.featuresChosen, isTrue);
    expect(s.supportGroupsEnabled, isTrue);
    expect(s.privateClassesEnabled, isFalse);
  });
}
