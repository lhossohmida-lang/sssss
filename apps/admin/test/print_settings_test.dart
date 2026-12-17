import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:admin/admin_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/testing.dart';

const owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

/// عرض الصفحة الأولى من ملف PDF وطولها بالمليمتر.
({double w, double h}) paperOf(Uint8List bytes) {
  final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
      .firstMatch(latin1.decode(bytes, allowInvalid: true))!;
  const mm = 72 / 25.4;
  return (
    w: double.parse(box.group(1)!) / mm,
    h: double.parse(box.group(2)!) / mm,
  );
}

void main() {
  late AppRuntime runtime;
  late FakePdfPresenter presenter;

  Future<void> openPrinting(WidgetTester tester) async {
    presenter = FakePdfPresenter();
    runtime = await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: [owner],
      pages: adminPages,
      pdfPresenter: presenter,
    );
    await loginWith(tester, owner.email, owner.password);
    tester.view.physicalSize = const Size(1200, 2400);
    await tester.pumpAndSettle();
    unawaited(
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .push('/settings/printing'),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Future<PrintLayout?> saved(WidgetTester tester, PrintDocKind kind) =>
      tester.runAsync<PrintLayout?>(
        () => PrintSettingsStore(runtime.db, runtime.writer).layout(kind),
      );

  Future<void> openEditor(WidgetTester tester, int index) async {
    await tester.tap(find.text('تصميم الورقة').at(index));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('print-canvas')), findsOneWidget);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('حفظ'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  appTest('الأنواع الثلاثة ونافذة النظام حيث لا تُعرض الطابعات', (
    tester,
  ) async {
    await openPrinting(tester);
    expect(find.text('وصل دفع التلميذ'), findsOneWidget);
    expect(find.text('خلاص الأساتذة'), findsOneWidget);
    expect(find.text('ورقة الحضور'), findsOneWidget);
    expect(find.text('بالشكل الأصلي'), findsNWidgets(3));
    expect(
      find.text('الطابعة تُختار من نافذة الطباعة عند كل طباعة.'),
      findsNWidgets(3),
    );
  });

  appTest('سحب عنصر بالإصبع وتغيير المقاس ثم الحفظ للمدرسة', (tester) async {
    await openPrinting(tester);
    await openEditor(tester, 0);
    final before = PrintLayout.defaultFor(PrintDocKind.studentReceipt).elements
        .firstWhere((e) => e.key == 'school');
    final school = find.byKey(ValueKey('element-${before.id}'));
    await tester.drag(school, const Offset(-40, 60));
    await tester.pumpAndSettle();
    await save(tester);
    var layout = (await saved(tester, PrintDocKind.studentReceipt))!;
    final moved = layout.elements.firstWhere((e) => e.key == 'school');
    expect(moved.y, greaterThan(before.y));
    expect(moved.x, lessThan(before.x));
    expect(find.text('محفوظ'), findsOneWidget);

    // مقاس الورق الحراري 80 مم: تتمدد العناصر عليه.
    final dropdown = find.descendant(
      of: find
          .ancestor(of: find.text('مقاس الورقة'), matching: find.byType(Column))
          .first,
      matching: find.byWidgetPredicate((w) => w is DropdownButton),
    );
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ورق حراري 80 مم').last);
    await tester.pumpAndSettle();
    await save(tester);
    layout = (await saved(tester, PrintDocKind.studentReceipt))!;
    expect(layout.paper, PrintPaper.roll80);
    for (final e in layout.elements) {
      expect(e.x + e.w, lessThanOrEqualTo(80.01));
    }
  });

  appTest('حذف عنصر وإضافة نص ثابت', (tester) async {
    await openPrinting(tester);
    await openEditor(tester, 1);
    final qr = PrintLayout.defaultFor(PrintDocKind.teacherPay).elements
        .firstWhere((e) => e.type == PrintElementType.qr);
    await tester.tap(find.byKey(ValueKey('element-${qr.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حذف العنصر'));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('element-${qr.id}')), findsNothing);

    await tester.tap(find.text('إضافة عنصر'));
    await tester.pumpAndSettle();
    // رمز QR صار متاحاً للإضافة من جديد.
    expect(find.text('رمز QR للوصل'), findsOneWidget);
    await tester.tap(find.text('نص ثابت').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'نص').last,
      'شكراً لثقتكم',
    );
    await tester.pumpAndSettle();
    await save(tester);
    final layout = (await saved(tester, PrintDocKind.teacherPay))!;
    expect(layout.elements.any((e) => e.type == PrintElementType.qr), isFalse);
    expect(
      layout.elements.where((e) => e.type == PrintElementType.text).single.text,
      'شكراً لثقتكم',
    );
  });

  appTest('الطباعة التجريبية بتصميم المدرسة ومقاسه', (tester) async {
    await openPrinting(tester);
    await tester.runAsync(
      () => PrintSettingsStore(runtime.db, runtime.writer).saveLayout(
        PrintLayout.defaultFor(PrintDocKind.studentReceipt)
            .resizedTo(PrintPaper.a6),
      ),
    );
    await tester.tap(find.text('طباعة تجريبية').first);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(presenter.shown, hasLength(1));
    final paper = paperOf(presenter.shown.single.bytes);
    expect(paper.w, closeTo(105, 0.1));
    expect(paper.h, closeTo(148, 0.1));
    expect(presenter.printers.single, isNull);
  });

  appTest('العودة إلى الشكل الأصلي تحذف التصميم', (tester) async {
    await openPrinting(tester);
    await tester.runAsync(
      () => PrintSettingsStore(
        runtime.db,
        runtime.writer,
      ).saveLayout(PrintLayout.defaultFor(PrintDocKind.attendance)),
    );
    await openEditor(tester, 2);
    await tester.tap(find.byTooltip('العودة إلى الشكل الأصلي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('العودة إلى الأصل'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(await saved(tester, PrintDocKind.attendance), isNull);
  });
}
