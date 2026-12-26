import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import '../support/look_support.dart';

Future<void> _show(WidgetTester tester, double width, Widget child) async {
  tester.view
    ..physicalSize = Size(width, 700)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ClayApp(
      app: AppIdentity.admin,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('ClayRows', () {
    final built = <int>{};
    Widget rows() => ClayRows(
      itemCount: 500,
      itemExtent: 80,
      itemBuilder: (_, i) {
        built.add(i);
        return Text('صف $i');
      },
    );

    for (final (width, columns) in [
      (390.0, 1),
      (820.0, 1),
      (1000.0, 2),
      (1366.0, 3),
      (2400.0, 3),
    ]) {
      testModern('عرض $width: $columns أعمدة، والظاهر وحده يُبنى', (
        tester,
      ) async {
        built.clear();
        await _show(tester, width, rows());
        final top = tester.getTopLeft(find.text('صف 0')).dy;
        final inFirstRow = [
          for (var i = 0; i < 4; i++)
            if (tester.getTopLeft(find.text('صف $i')).dy == top) i,
        ];
        expect(inFirstRow, hasLength(columns));
        expect(built.length, lessThan(80));
      });
    }
  });

  testWidgets(
    'الشكل المعروف على الحاسوب: عمود واحد والإجراء أسفل الصفحة بعرضها',
    (tester) async {
      final before = AppLook.current;
      AppLook.current = AppLook.classic;
      addTearDown(() => AppLook.current = before);
      await _show(
        tester,
        1366,
        ClayListLayout(
          search: const ClayTextField(hint: 'ابحث'),
          actions: [ClayButton(label: 'إضافة', expand: true, onPressed: () {})],
          body: ClayRows(
            itemCount: 9,
            itemExtent: 40,
            itemBuilder: (_, i) => Text('صف $i'),
          ),
        ),
      );
      expect(
        tester.getTopLeft(find.text('صف 1')).dy,
        greaterThan(tester.getTopLeft(find.text('صف 0')).dy),
      );
      expect(tester.getSize(find.byType(ClayButton)).width, 1366 - 32);
    },
  );

  group('ClayListLayout', () {
    Widget page() => ClayListLayout(
      search: const ClayTextField(hint: 'ابحث'),
      actions: [ClayButton(label: 'إضافة', expand: true, onPressed: () {})],
      body: const Center(child: Text('القائمة')),
    );

    testWidgets('الهاتف: الإجراء أسفل الصفحة تحت الإبهام', (tester) async {
      await _show(tester, 390, page());
      expect(
        tester.getCenter(find.text('إضافة')).dy,
        greaterThan(tester.getCenter(find.text('القائمة')).dy),
      );
      expect(tester.getSize(find.byType(ClayButton)).width, 390 - 32);
    });

    testModern('الشاشة العريضة: الإجراء بجانب البحث وبعرض نصه', (tester) async {
      await _show(tester, 1200, page());
      expect(
        tester.getCenter(find.text('إضافة')).dy,
        tester.getCenter(find.byType(ClayTextField)).dy,
      );
      expect(tester.getSize(find.byType(ClayButton)).width, lessThan(260));
      expect(tester.getSize(find.byType(ClayTextField)).width, 480);
    });
  });

  testModern('ClayFilterRow: تحت بعضها على الهاتف وبجانب بعضها على العريضة', (
    tester,
  ) async {
    const filters = ClayFilterRow(
      children: [
        ClayTextField(hint: 'أ'),
        ClayTextField(hint: 'ب'),
      ],
    );
    double top(String hint) => tester.getTopLeft(find.text(hint)).dy;
    await _show(tester, 390, const Column(children: [filters]));
    expect(top('ب'), greaterThan(top('أ')));
    await _show(tester, 1200, const Column(children: [filters]));
    expect(top('ب'), top('أ'));
  });
}
