import 'dart:async';

import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/global_scan_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'scanner_screen_test.dart' hide main;

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

const _noScanner = TestAccount(
  id: 'u-noscan',
  email: 'noscan@school.local',
  password: 'noscan-pass-1',
  role: UserRole.worker,
  entityId: 'w9',
  displayName: 'عامل',
  permissions: '{"students":["view"]}',
);

typedef ScanEnv = ({
  AppRuntime runtime,
  FakeQrSource usb,
  RecordingScanFeedback fb,
});

/// يشغّل تطبيق الإدارة بطبقة المسح العامة ويدخل ويبذر بيانات الماسح.
Future<ScanEnv> bootWithScanner(
  WidgetTester tester, {
  Duration cardLifetime = const Duration(seconds: 6),
  int maxCards = 3,
  TestAccount account = _owner,
}) async {
  final usb = FakeQrSource();
  final feedback = RecordingScanFeedback();
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [_owner, _noScanner],
    pages: adminPages,
    usbReader: () => usb,
    scanFeedback: feedback,
    // الفهرس حُمّل عند الدخول قبل بذر البيانات: يُحدَّث عند أول رمز مجهول.
    appOverlay: GlobalScanHost(
      cardLifetime: cardLifetime,
      maxCards: maxCards,
      indexRefreshAfter: Duration.zero,
    ),
  );
  await loginWith(tester, account.email, account.password);
  await seedScannerData(tester, runtime);
  return (runtime: runtime, usb: usb, fb: feedback);
}

Future<void> scan(WidgetTester tester, FakeQrSource usb, String code) async {
  usb.emit(code);
  await tester.pumpAndSettle();
}

void main() {
  appTest('القارئ يعمل بعد الدخول دون فتح أي شاشة خاصة', (tester) async {
    final env = await bootWithScanner(tester);
    expect(env.usb.started, isTrue);
    // لا «شاشة مدخل» بعد اليوم: لا في الرئيسية ولا في «المزيد».
    expect(find.text('شاشة المدخل'), findsNothing);
    await tester.tap(find.text('المزيد').last);
    await tester.pumpAndSettle();
    expect(find.text('شاشة المدخل'), findsNothing);
  });

  appTest('مسح من الرئيسية: بطاقة بالصورة والاسم والحالة فوق الشاشة', (
    tester,
  ) async {
    final env = await bootWithScanner(tester);
    await scan(tester, env.usb, 'S-SAMIR00001');
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(find.text('حاضر'), findsOneWidget);
    expect(find.textContaining('الفوج 1 · رياضيات'), findsOneWidget);
    expect(find.byType(ClayAvatar), findsWidgets);
    expect(env.fb.events, ['success']);
    // الحضور سُجّل فعلاً.
    final db = env.runtime.db;
    final rows = await runDb(tester, () => db.select(db.attendance).get());
    expect(rows.single.studentId, 's1');
    expect(rows.single.status, 'present');
  });

  appTest('البطاقة لا تمنع العمل: الضغط تحتها يصل إلى الشاشة', (tester) async {
    final env = await bootWithScanner(tester);
    await scan(tester, env.usb, 'T-KAMAL00001');
    expect(find.text('دخول الأستاذ'), findsOneWidget);
    // الانتقال إلى تبويب آخر والبطاقة ظاهرة.
    await tester.tap(find.text('المزيد').last);
    await tester.pumpAndSettle();
    expect(find.text('دخول الأستاذ'), findsOneWidget);
    expect(find.text('الماسح'), findsWidgets);
  });

  appTest('المسح يعمل والنافذة مفتوحة، والبطاقة فوقها', (tester) async {
    final env = await bootWithScanner(tester);
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      ),
    );
    await tester.pumpAndSettle();
    await scan(tester, env.usb, 'S-SAMIR00001');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('سمير بن علي'), findsOneWidget);
    // النافذة بقيت كما هي ولم يُكتب فيها شيء.
    final field = tester.widget<EditableText>(find.byType(EditableText).last);
    expect(field.controller.text, isEmpty);
  });

  appTest('عدة بطاقات: الأحدث في الأعلى، ولا تتجاوز الحد', (tester) async {
    final env = await bootWithScanner(tester, maxCards: 2);
    await scan(tester, env.usb, 'S-SAMIR00001');
    await scan(tester, env.usb, 'S-NOUR000001');
    await scan(tester, env.usb, 'T-KAMAL00001');
    expect(find.text('سمير بن علي'), findsNothing);
    expect(find.text('نور بن علي'), findsOneWidget);
    expect(find.text('دخول الأستاذ'), findsOneWidget);
    final newest = tester.getTopLeft(find.text('دخول الأستاذ')).dy;
    final older = tester.getTopLeft(find.text('لا حصة له الآن')).dy;
    expect(newest, lessThan(older));
    expect(env.fb.events, ['success', 'failure', 'success']);
  });

  appTest('الرمز المجهول بطاقة حمراء', (tester) async {
    final env = await bootWithScanner(tester);
    await scan(tester, env.usb, 'XYZ-000');
    expect(find.text('رمز غير معروف'), findsOneWidget);
    expect(env.fb.events, ['failure']);
  });

  appTest('البطاقة تزول وحدها بعد مدتها', (tester) async {
    final env = await bootWithScanner(
      tester,
      cardLifetime: const Duration(seconds: 3),
    );
    await scan(tester, env.usb, 'S-SAMIR00001');
    expect(find.text('سمير بن علي'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('سمير بن علي'), findsNothing);
  });

  appTest('من لا يملك صلاحية الماسح لا يعمل له القارئ', (tester) async {
    final env = await bootWithScanner(tester, account: _noScanner);
    expect(env.usb.started, isFalse);
  });
}
