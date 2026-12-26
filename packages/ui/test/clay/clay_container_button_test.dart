import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import '../support/look_support.dart';

Widget host(Widget child, {ThemeMode mode = ThemeMode.light}) => ClayApp(
  app: AppIdentity.admin,
  themeMode: mode,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('ClayContainer', () {
    BoxDecoration surface(WidgetTester tester) =>
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: find.byType(ClayContainer),
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;

    testModern('سطح بحدّ رقيق وبلا ظل ولا ضباب ولا تدرّج', (tester) async {
      await tester.pumpWidget(
        host(const ClayContainer(width: 100, height: 80, child: Text('أ'))),
      );
      final p = ClayPalette.of(AppIdentity.admin, Brightness.light);
      expect(surface(tester).color, p.surface);
      expect(surface(tester).border, Border.all(color: p.outline));
      expect(surface(tester).boxShadow, isNull);
      expect(surface(tester).gradient, isNull);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('أ'), findsOneWidget);
    });

    testModern('الظل لما يطفو فوق الصفحة وحده', (tester) async {
      await tester.pumpWidget(
        host(const ClayContainer(floating: true, width: 50, height: 50)),
      );
      expect(surface(tester).boxShadow, hasLength(1));
    });

    testWidgets(
      'صف القائمة خفيف: بلا CustomPaint ولا RepaintBoundary ولا Material',
      (tester) async {
        await tester.pumpWidget(
          host(
            const ClayContainer.flat(width: 100, height: 40, child: Text('ب')),
          ),
        );
        for (final type in [CustomPaint, RepaintBoundary, Material]) {
          expect(
            find.descendant(
              of: find.byType(ClayContainer),
              matching: find.byType(type),
            ),
            findsNothing,
            reason: '$type',
          );
        }
      },
    );

    testWidgets('يعمل في الوضعين الفاتح والداكن', (tester) async {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await tester.pumpWidget(
          host(const ClayContainer(width: 50, height: 50), mode: mode),
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('ClayPressable', () {
    testWidgets('لوحة المفاتيح: Tab يضع إطار التركيز، وEnter والمسافة يضغطان', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        host(ClayButton(label: 'حفظ', onPressed: () => taps++)),
      );
      Iterable<CustomPaint> rings() => tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byType(ClayPressable),
              matching: find.byType(CustomPaint),
            ),
          )
          .where((paint) => paint.foregroundPainter != null);
      expect(rings(), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(rings(), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(taps, 2);
    });

    testWidgets('المعطّل لا يأخذ التركيز', (tester) async {
      await tester.pumpWidget(
        host(const ClayButton(label: 'حفظ', onPressed: null)),
      );
      expect(
        find.descendant(
          of: find.byType(ClayButton),
          matching: find.byType(FocusableActionDetector),
        ),
        findsNothing,
      );
    });
  });

  group('ClayCard', () {
    testWidgets('بلا onTap ليست زراً', (tester) async {
      await tester.pumpWidget(host(const ClayCard(child: Text('محتوى'))));
      expect(find.text('محتوى'), findsOneWidget);
      expect(find.byType(GestureDetector), findsNothing);
    });

    testWidgets('مع onTap تستجيب للنقر وتُعلن كزر', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          ClayCard(
            onTap: () => taps++,
            semanticLabel: 'بطاقة التلميذ',
            child: const Text('محتوى'),
          ),
        ),
      );
      await tester.tap(find.text('محتوى'));
      expect(taps, 1);
      final data = tester
          .getSemantics(find.byType(ClayCard))
          .getSemanticsData();
      expect(data.label, contains('بطاقة التلميذ'));
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
    });

    testWidgets('النسخة المبسطة للقوائم', (tester) async {
      await tester.pumpWidget(
        host(const ClayCard(flat: true, child: Text('صف'))),
      );
      expect(
        find.descendant(
          of: find.byType(ClayCard),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });
  });

  group('ClayButton', () {
    testWidgets('ينقر فيستدعي onPressed مرة واحدة', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(ClayButton(label: 'حفظ', onPressed: () => taps++)),
      );
      await tester.tap(find.text('حفظ'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('مساحة اللمس 48 بكسلاً على الأقل', (tester) async {
      await tester.pumpWidget(host(ClayButton(label: 'ن', onPressed: () {})));
      final size = tester.getSize(find.byType(ClayButton));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
    });

    testWidgets('المعطّل (بلا onPressed) لا يستجيب ويُعلن معطّلاً', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(const ClayButton(label: 'حفظ', onPressed: null)),
      );
      await tester.tap(find.text('حفظ'));
      await tester.pump();
      expect(
        tester.getSemantics(find.byType(ClayButton)),
        matchesSemantics(
          label: 'حفظ',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
    });

    testWidgets('أثناء التحميل: مؤشر دوّار ولا نقر ثانٍ', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(ClayButton(label: 'حفظ', loading: true, onPressed: () => taps++)),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('حفظ'));
      await tester.pump();
      expect(taps, 0);
    });

    testWidgets('الأيقونة تظهر قبل النص', (tester) async {
      await tester.pumpWidget(
        host(
          ClayButton(
            label: 'إضافة',
            icon: Icons.add_outlined,
            onPressed: () {},
          ),
        ),
      );
      expect(find.byIcon(Icons.add_outlined), findsOneWidget);
      expect(
        tester.getCenter(find.byIcon(Icons.add_outlined)).dx,
        greaterThan(tester.getCenter(find.text('إضافة')).dx),
        reason: 'RTL: الأيقونة على يمين النص',
      );
    });

    BoxDecoration face(WidgetTester tester) =>
        tester
                .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                .decoration!
            as BoxDecoration;

    testModern('يغمق تحت الإصبع ويعود', (tester) async {
      await tester.pumpWidget(host(ClayButton(label: 'ن', onPressed: () {})));
      final idle = face(tester).color;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ClayButton)),
      );
      await tester.pump();
      expect(
        face(tester).color!.computeLuminance(),
        lessThan(idle!.computeLuminance()),
      );
      await gesture.up();
      await tester.pump();
      expect(face(tester).color, idle);
    });

    testModern('إلغاء اللمس يعيد اللون دون نقر', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(ClayButton(label: 'ن', onPressed: () => taps++)),
      );
      final idle = face(tester).color;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ClayButton)),
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, 300));
      await gesture.cancel();
      await tester.pump();
      expect(face(tester).color, idle);
      expect(taps, 0);
    });

    testModern('مع «تقليل الحركة» لا مدة للتغيّر', (tester) async {
      await tester.pumpWidget(
        host(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: ClayButton(label: 'ن', onPressed: () {}),
          ),
        ),
      );
      expect(
        tester
            .widget<AnimatedContainer>(find.byType(AnimatedContainer))
            .duration,
        Duration.zero,
      );
    });

    testModern('الأنواع الثلاثة بألوان مختلفة', (tester) async {
      final colors = <Color?>[];
      for (final kind in ClayButtonKind.values) {
        await tester.pumpWidget(
          host(ClayButton(label: 'ن', kind: kind, onPressed: () {})),
        );
        await tester.pumpAndSettle();
        colors.add(face(tester).color);
      }
      final p = ClayPalette.of(AppIdentity.admin, Brightness.light);
      expect(colors, [p.accent, p.surface, p.status.danger]);
    });

    testWidgets('expand يملأ عرض الهاتف', (tester) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 300,
            child: ClayButton(label: 'ن', expand: true, onPressed: () {}),
          ),
        ),
      );
      expect(tester.getSize(find.byType(ClayButton)).width, 300);
    });

    testModern('expand على شاشة عريضة يقف عند عرض الزر المقروء', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(ClayButton(label: 'ن', expand: true, onPressed: () {})),
      );
      expect(
        tester.getSize(find.byType(ClayPressable)).width,
        ClayButton.maxExpandedWidth,
      );
    });

    testWidgets('نص طويل لا يفيض', (tester) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 120,
            child: ClayButton(
              label: 'نص طويل جداً جداً لا يتسع في الزر أبداً',
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
