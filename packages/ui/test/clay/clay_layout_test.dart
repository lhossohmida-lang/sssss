import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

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
  for (final look in AppLook.values) {
    group('الشكل ${look.name}', () {
      final before = AppLook.current;
      setUp(() => AppLook.current = look);
      tearDown(() => AppLook.current = before);

      for (final width in [390.0, 1366.0]) {
        testWidgets('عرض $width: عمود واحد، والإجراء أسفل الصفحة بعرضها', (
          tester,
        ) async {
          final built = <int>{};
          await _show(
            tester,
            width,
            ClayListLayout(
              search: const ClayTextField(hint: 'ابحث'),
              actions: [
                ClayButton(label: 'إضافة', expand: true, onPressed: () {}),
              ],
              body: ClayRows(
                itemCount: 500,
                itemExtent: 80,
                itemBuilder: (_, i) {
                  built.add(i);
                  return Text('صف $i');
                },
              ),
            ),
          );
          double top(String text) => tester.getTopLeft(find.text(text)).dy;
          expect(top('صف 1') - top('صف 0'), 80);
          expect(top('إضافة'), greaterThan(top('صف 1')));
          expect(tester.getSize(find.byType(ClayButton)).width, width - 32);
          expect(built.length, lessThan(80), reason: 'الظاهر وحده يُبنى');
        });

        testWidgets('عرض $width: خانات التصفية تحت بعضها', (tester) async {
          await _show(
            tester,
            width,
            const Column(
              children: [
                ClayFilterRow(
                  children: [
                    ClayTextField(hint: 'أ'),
                    ClayTextField(hint: 'ب'),
                  ],
                ),
              ],
            ),
          );
          expect(
            tester.getTopLeft(find.text('ب')).dy,
            greaterThan(tester.getTopLeft(find.text('أ')).dy),
          );
        });
      }
    });
  }
}
