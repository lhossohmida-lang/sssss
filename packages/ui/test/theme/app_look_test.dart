import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final original = AppLook.current;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLook.current = AppLook.classic;
  });
  tearDown(() => AppLook.current = original);

  testWidgets('الأول هو المعروف، والمختار يُحفظ ويُقرأ عند الفتح التالي', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await AppLook.load();
      expect(AppLook.current, AppLook.classic, reason: 'جهاز لم يختر');
      await AppLook.choose(AppLook.modern);
      expect(AppLook.current, AppLook.modern);

      AppLook.current = AppLook.classic;
      await AppLook.load();
      expect(AppLook.current, AppLook.modern);
      await AppLook.choose(AppLook.classic);
      await AppLook.load();
      expect(AppLook.current, AppLook.classic);
    });
  });

  testWidgets('قيمة محفوظة غير معروفة تُبقي الشكل المعروف', (tester) async {
    SharedPreferences.setMockInitialValues({'app_look': 'شيء آخر'});
    await tester.runAsync(AppLook.load);
    expect(AppLook.current, AppLook.classic);
  });

  testWidgets('زر الأعلى يبدّل الشكل في الحين، وما كُتب في الصفحة يبقى', (
    tester,
  ) async {
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    await tester.pumpWidget(
      ClayApp(
        app: AppIdentity.admin,
        home: Scaffold(
          appBar: const ClayAppBar(title: 'الرئيسية', leading: LookSwitch()),
          body: _Counter(child: ClayTextField(controller: typed)),
        ),
      ),
    );
    await tester.tap(find.byType(_Counter));
    await tester.enterText(find.byType(TextField), 'كريم');
    final state = tester.state(find.byType(_Counter));
    ClayPalette palette() => tester.element(find.byType(ClayAppBar)).palette;
    expect(palette().classic, isTrue);

    for (final classic in [false, true]) {
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('look-switch')));
        await AppLook.loadModernFont();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(palette().classic, classic);
      expect(tester.state(find.byType(_Counter)), same(state));
      expect(typed.text, 'كريم');
    }
  });
}

class _Counter extends StatefulWidget {
  const _Counter({required this.child});

  final Widget child;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  Widget build(BuildContext context) => widget.child;
}
