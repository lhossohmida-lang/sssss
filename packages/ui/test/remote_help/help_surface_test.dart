import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/src/remote_help/help_surface.dart';
import 'package:school_ui/src/remote_help/help_zones.dart';

void main() {
  final boundary = GlobalKey();
  late HelpSurface surface;
  late int backs;

  /// التطبيق تحت شريط بارتفاع 50، كما يكون أثناء الجلسة.
  Future<void> pump(WidgetTester tester, Widget child) async {
    backs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            const SizedBox(height: 50),
            Expanded(
              child: HelpBoundary(
                key: boundary,
                child: Scaffold(body: child),
              ),
            ),
          ],
        ),
      ),
    );
    surface = HelpSurface(boundary: boundary, onBack: () async => backs++);
    addTearDown(surface.dispose);
  }

  /// موضع [finder] كما تراه شاشة المطوّر.
  (double, double) spot(WidgetTester tester, Finder finder) {
    final box = tester.renderObject<RenderBox>(find.byKey(boundary));
    final at = box.globalToLocal(tester.getCenter(finder));
    return (at.dx / box.size.width, at.dy / box.size.height);
  }

  HelpRefusal? tap(WidgetTester tester, Finder finder) {
    final (x, y) = spot(tester, finder);
    return surface.touch(HelpTouch.down, x, y, Duration.zero) ??
        surface.touch(HelpTouch.up, x, y, const Duration(milliseconds: 60));
  }

  void drag(WidgetTester tester, Finder finder, double dy) {
    final (x, y) = spot(tester, finder);
    final height = tester.getSize(find.byKey(boundary)).height;
    surface.touch(HelpTouch.down, x, y, Duration.zero);
    for (var i = 1; i <= 10; i++) {
      surface.touch(
        HelpTouch.move,
        x,
        y + dy / height * i / 10,
        Duration(milliseconds: 16 * i),
      );
    }
    surface.touch(
      HelpTouch.up,
      x,
      y + dy / height,
      const Duration(milliseconds: 170),
    );
  }

  testWidgets('ضغطة المطوّر وسحبه يعملان داخل التطبيق', (tester) async {
    var taps = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pump(
      tester,
      ListView(
        controller: scroll,
        children: [
          TextButton(onPressed: () => taps++, child: const Text('زر')),
          for (var i = 0; i < 40; i++)
            SizedBox(height: 50, child: Text('سطر $i')),
        ],
      ),
    );
    expect(tap(tester, find.text('زر')), isNull);
    await tester.pump();
    expect(taps, 1);
    drag(tester, find.text('سطر 5'), -200);
    await tester.pumpAndSettle();
    // السرعة عند المطوّر تبقى: القائمة تكمل بعد رفع الإصبع.
    expect(scroll.offset, greaterThan(200));
  });

  testWidgets('زر صاحب الجهاز: يمرّر المطوّر فوقه ولا يضغطه، وصاحبه يضغطه', (
    tester,
  ) async {
    var paid = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pump(
      tester,
      HelpOwnerOnly(
        child: ListView(
          controller: scroll,
          children: [
            TextButton(onPressed: () => paid++, child: const Text('ادفع')),
            for (var i = 0; i < 40; i++)
              SizedBox(height: 50, child: Text('سطر $i')),
          ],
        ),
      ),
    );
    expect(tap(tester, find.text('ادفع')), HelpRefusal.ownerOnly);
    await tester.pump();
    drag(tester, find.text('ادفع'), 0);
    await tester.pump();
    expect(paid, 0);
    drag(tester, find.text('سطر 5'), -150);
    await tester.pumpAndSettle();
    expect(scroll.offset, inInclusiveRange(120, 150));
    expect(paid, 0);
    scroll.jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('ادفع'));
    expect(paid, 1);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('لمسة صاحب الجهاز ترفع لمسة المطوّر وتسبقها ثانية', (
    tester,
  ) async {
    var taps = 0;
    await pump(
      tester,
      Center(
        child: TextButton(onPressed: () => taps++, child: const Text('زر')),
      ),
    );
    final (x, y) = spot(tester, find.text('زر'));
    expect(surface.touch(HelpTouch.down, x, y, Duration.zero), isNull);
    expect(HelpSurface.lastInputRemote, isTrue);
    await tester.tapAt(const Offset(10, 100));
    await tester.pump();
    expect(HelpSurface.lastInputRemote, isFalse);
    surface.touch(HelpTouch.up, x, y, const Duration(milliseconds: 50));
    await tester.pump();
    expect(taps, 0);
    expect(tap(tester, find.text('زر')), HelpRefusal.ownerBusy);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(tap(tester, find.text('زر')), isNull);
    expect(taps, 1);
    expect(surface.mark.value, isNotNull);
    await tester.pump(const Duration(milliseconds: 600));
    expect(surface.mark.value, isNull);
  });

  testWidgets('الكتابة في الحقل المفتوح، وحقل كلمة السر مغلق ويخفي الشاشة', (
    tester,
  ) async {
    final text = TextEditingController(text: 'قسم');
    addTearDown(text.dispose);
    final submitted = <String>[];
    Widget page({required bool secret, bool shown = false}) => Column(
      children: [
        TextField(controller: text, onSubmitted: submitted.add),
        if (secret)
          HelpSecretField(
            obscured: !shown,
            child: TextField(
              key: const Key('pw'),
              obscureText: !shown,
              autofocus: true,
            ),
          ),
      ],
    );
    await pump(tester, page(secret: false));
    expect(surface.type('x'), HelpRefusal.noField);
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(seconds: 2));
    text.selection = const TextSelection.collapsed(offset: 3);
    expect(surface.type(' أ👨‍👩‍👧'), isNull);
    expect(text.text, 'قسم أ👨‍👩‍👧');
    expect(surface.erase(), isNull);
    expect(text.text, 'قسم أ');
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
    expect(surface.type('فوج'), isNull);
    expect(text.text, 'فوج أ');
    expect(surface.enter(), isNull);
    expect(submitted, ['فوج أ']);

    expect(surface.hidden, isFalse);
    await pump(tester, page(secret: true));
    await tester.pump();
    expect(surface.hidden, isTrue);
    expect(surface.type('x'), HelpRefusal.hidden);
    expect(tap(tester, find.byType(TextField).first), HelpRefusal.hidden);
    expect(await surface.capture(), isNull);
    // «إظهار كلمة السر» لا يكشفها للمطوّر.
    await pump(tester, page(secret: true, shown: true));
    await tester.pump();
    expect(surface.hidden, isTrue);
    await pump(tester, page(secret: false));
    await tester.pump();
    expect(surface.hidden, isFalse);
  });

  testWidgets('Enter في صفحة لصاحب الجهاز مرفوض، والرجوع يصل', (tester) async {
    final submitted = <String>[];
    await pump(
      tester,
      HelpOwnerOnly(child: TextField(onSubmitted: submitted.add)),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(seconds: 2));
    expect(surface.type('5000'), isNull);
    expect(surface.enter(), HelpRefusal.ownerOnly);
    expect(submitted, isEmpty);
    expect(surface.back(), isNull);
    expect(backs, 1);
  });

  testWidgets(
    'الصورة: التطبيق وحده دون الشريط، بأبعاد المرمِّز، ولا تُطلب إلا بعد رسم',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await pump(
        tester,
        const SizedBox.expand(child: ColoredBox(color: Color(0xff204080))),
      );
      await tester.pump();
      expect(surface.takeChanged(), isTrue);
      expect(surface.takeChanged(), isFalse);
      final image = (await tester.runAsync(surface.capture))!;
      expect(image.width, 544);
      expect(image.height % 16, 0);
      // 360 × 730 نقطة تحت الشريط.
      expect(image.contentHeight, closeTo(544 * 730 / 360, 1));
      expect(image.height - image.contentHeight, lessThan(16));
      expect(image.rgba.length, image.width * image.height * 4);
      expect(image.rgba.sublist(0, 4), [0x20, 0x40, 0x80, 0xff]);
    },
  );

  testWidgets('شاشة الحاسوب حتى 1280، والأصغر منها لا تُكبَّر', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (width, expected) in [(1920.0, 1280), (1000.0, 992)]) {
      tester.view.physicalSize = Size(width, 700);
      await pump(tester, const SizedBox());
      await tester.pump();
      final image = (await tester.runAsync(surface.capture))!;
      expect(image.width, expected);
    }
  });

  testWidgets('التطبيق في الخلفية: لا صورة ولا لمس', (tester) async {
    await pump(tester, const Center(child: Text('نص')));
    final binding = tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(surface.hidden, isFalse);
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(surface.hidden, isTrue);
    expect(tap(tester, find.text('نص')), HelpRefusal.hidden);
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('اللمسة المصنوعة لا تُحسب فأرة ولا قلماً', () {
    expect(const PointerDownEvent().kind, ui.PointerDeviceKind.touch);
  });
}
