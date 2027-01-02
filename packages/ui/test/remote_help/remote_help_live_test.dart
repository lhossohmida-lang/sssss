import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';

/// الطريق كله كما يعمل بين جهازين: تصوير التطبيق، ضغط الصورة، قناة WebSocket بعميل Supabase الحقيقي، ثم لمسة ترجع وتضغط زراً.
/// الخادم وحده مزيَّف، والصورة JPEG (مرمِّز الفيديو في الجهاز نفسه).
void main() {
  testWidgets('صورة التطبيق تصل، ولمسة المطوّر تضغط فيه', (tester) async {
    final boundary = GlobalKey();
    var taps = 0;
    Widget app(Color color) => MaterialApp(
      home: HelpBoundary(
        key: boundary,
        child: Scaffold(
          backgroundColor: color,
          body: Center(
            child: ElevatedButton(
              onPressed: () => taps++,
              child: const Text('زر'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(const Color(0xff2040c0)));
    await tester.pumpAndSettle();
    final surface = HelpSurface(boundary: boundary, onBack: () async {});
    addTearDown(surface.dispose);

    // بيئة الاختبار تقطع الشبكة عن كل عميل؛ الخادم هنا على الجهاز نفسه.
    final blocked = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = blocked);
    await tester.runAsync(() async {
      final server = await FakeRealtimeServer.start();
      final config = DirectoryConfig(url: server.url, key: 'sb_publishable_x');
      final frames = StreamController<HelpFrame>.broadcast();
      final host = HelpHost(
        link: RealtimeHelpLink(config, 't'),
        screen: surface,
        openEncoder: openHelpEncoder,
        onEnd: (_) {},
      );
      final viewer = HelpViewer(
        link: RealtimeHelpLink(config, 't'),
        codecs: {HelpCodec.jpeg},
        onFrame: frames.add,
        onEnd: () {},
      );
      final frame = await frames.stream.first.timeout(
        const Duration(seconds: 8),
      );
      final player = HelpPlayer(onBroken: () => fail('الصورة لا تُفتح'));
      final shown = Completer<void>();
      player
        ..addListener(shown.complete)
        ..show(frame);
      await shown.future.timeout(const Duration(seconds: 5));
      // شاشة الاختبار 800 × 600: أعرض من الحاسوب الصغير، فلا تُكبَّر ولا تُصغَّر.
      expect(player.content, const Size(800, 600));

      viewer
        ..touch(HelpTouch.down, 0.5, 0.5)
        ..touch(HelpTouch.up, 0.5, 0.5);
      for (var i = 0; i < 100 && taps == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(taps, 1);
      player.dispose();
      await viewer.close();
      await host.close();
      await frames.close();
      await server.stop();
    });
  });
}
