import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

class _Screen implements HelpTarget {
  bool moving = true;
  int captures = 0;
  int released = 0;
  final done = <String>[];
  HelpRefusal? refuse;

  @override
  bool hidden = false;

  @override
  bool takeChanged() => moving;

  @override
  Future<HelpImage?> capture() async {
    captures++;
    return HelpImage(Uint8List(16 * 16 * 4), 16, 16, 12);
  }

  @override
  HelpRefusal? touch(HelpTouch kind, double x, double y, Duration at) {
    if (refuse == null) done.add('${kind.name} $x $y');
    return refuse;
  }

  @override
  void release() => released++;

  HelpRefusal? _do(String what) {
    if (refuse == null) done.add(what);
    return refuse;
  }

  @override
  HelpRefusal? type(String text) => _do('type $text');
  @override
  HelpRefusal? erase() => _do('erase');
  @override
  HelpRefusal? enter() => _do('enter');
  @override
  HelpRefusal? back() => _do('back');
}

/// مرمِّز يأخذ [time] لكل صورة، وأول صورة بعد الفتح أو الطلب كاملة.
class _Encoder implements HelpEncoder {
  _Encoder(this.codec);

  @override
  final HelpCodec codec;
  Duration time = const Duration(milliseconds: 30);
  bool broken = false;
  bool closed = false;
  bool _first = true;

  @override
  Future<({Uint8List data, bool key})?> encode(
    HelpImage image, {
    required bool key,
  }) async {
    await Future<void>.delayed(time);
    if (broken) throw StateError('broken');
    final full = key || _first || codec == HelpCodec.jpeg;
    _first = false;
    return (data: Uint8List(full ? 20000 : 3000), key: full);
  }

  @override
  Future<void> close() async => closed = true;
}

class _Pair {
  _Pair() {
    final (a, b) = FakeHelpLink.pair();
    hostLink = a;
    viewerLink = b;
    host = HelpHost(
      link: a,
      screen: screen,
      openEncoder: (codecs) async {
        final encoder = _Encoder(
          codecs.contains(HelpCodec.h264) ? HelpCodec.h264 : HelpCodec.jpeg,
        );
        encoders.add(encoder);
        return encoder;
      },
      onEnd: (reason) => hostEnd = reason,
      secondsLeft: () => 600,
    );
    viewer = HelpViewer(
      link: b,
      codecs: {HelpCodec.h264, HelpCodec.jpeg},
      onFrame: frames.add,
      onEnd: () => viewerEnded = true,
    );
    a.connect();
    b.connect();
  }

  final screen = _Screen();
  final encoders = <_Encoder>[];
  final frames = <HelpFrame>[];
  late final FakeHelpLink hostLink;
  late final FakeHelpLink viewerLink;
  late final HelpHost host;
  late final HelpViewer viewer;
  String? hostEnd;
  bool viewerEnded = false;

  int get sent =>
      hostLink.sentPictures.length +
      hostLink.sentCommands.length +
      viewerLink.sentCommands.length;
}

void _run(void Function(FakeAsync async, _Pair pair) body) =>
    fakeAsync((async) {
      final pair = _Pair();
      body(async, pair);
      unawaited(pair.host.close());
      unawaited(pair.viewer.close());
      async.elapse(const Duration(seconds: 1));
    });

const _second = Duration(seconds: 1);

void main() {
  test('شاشة تتحرك: فوق 10 صور في الثانية، والرسائل دون نصف حدّ القناة', () {
    _run((async, pair) {
      async.elapse(_second);
      expect(pair.viewer.lost, isFalse);
      expect(pair.viewer.secondsLeft, 600);
      pair.frames.clear();
      final before = pair.sent;
      for (var i = 0; i < 100; i++) {
        pair.viewer.touch(HelpTouch.move, i / 100, 0.5);
        async.elapse(const Duration(milliseconds: 100));
      }
      expect(pair.frames.length, greaterThan(100));
      expect(pair.frames.where((f) => f.key), isEmpty);
      // القناة تعدّ الرسالة مرة عند الإرسال ومرة عند الوصول، وحدّها 100 في الثانية.
      expect((pair.sent - before) / 10 * 2, lessThan(60));
      expect(pair.host.bytes, greaterThan(300000));
    });
  });

  test('شاشة ساكنة لا تُلتقط ولا تُرسل', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.screen.moving = false;
      async.elapse(_second);
      final (captures, sent) = (
        pair.screen.captures,
        pair.hostLink.sentPictures.length,
      );
      async.elapse(const Duration(seconds: 30));
      expect(pair.screen.captures, captures);
      expect(pair.hostLink.sentPictures, hasLength(sent));
      expect(pair.viewer.lost, isFalse, reason: 'الحال تصل كل 5 ثوانٍ');
    });
  });

  test('شبكة لا تلحق: ينتظر الإرسال بدل أن يتراكم، ثم يعود بصورة كاملة', () {
    _run((async, pair) {
      async.elapse(_second);
      final before = pair.hostLink.sentPictures.length;
      pair.hostLink.dropPictures = true;
      async.elapse(const Duration(milliseconds: 1900));
      expect(
        pair.hostLink.sentPictures.length - before,
        lessThanOrEqualTo(HelpHost.window + 1),
      );
      pair.hostLink.dropPictures = false;
      pair.frames.clear();
      async.elapse(const Duration(seconds: 3));
      expect(pair.frames.first.key, isTrue);
      expect(pair.frames.length, greaterThan(5));
    });
  });

  test('صورة ضاعت: لا تُعرض ما بعدها إلا من صورة كاملة', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.hostLink.dropPictures = true;
      async.elapse(const Duration(milliseconds: 160));
      pair.hostLink.dropPictures = false;
      pair.frames.clear();
      async.elapse(const Duration(seconds: 2));
      expect(pair.frames.first.key, isTrue);
    });
  });

  test('شاشة مخفية: لا صورة تخرج، ولو كانت قيد الضغط', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.encoders.single.time = const Duration(milliseconds: 60);
      // منتصف الضغط: الصورة أُخذت ولم تُرسل بعد.
      final captures = pair.screen.captures;
      while (pair.screen.captures == captures) {
        async.elapse(const Duration(milliseconds: 5));
      }
      pair.screen.hidden = true;
      final sent = pair.hostLink.sentPictures.length;
      final taken = pair.screen.captures;
      async.elapse(const Duration(seconds: 10));
      expect(pair.hostLink.sentPictures, hasLength(sent));
      expect(pair.screen.captures, taken);
      expect(pair.viewer.hidden, isTrue);

      pair.screen.hidden = false;
      pair.frames.clear();
      async.elapse(_second);
      expect(pair.viewer.hidden, isFalse);
      expect(pair.frames.first.key, isTrue);
    });
  });

  test('اللمسات بترتيبها، والكتابة والرجوع، والرفض يصل بسببه', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.viewer
        ..touch(HelpTouch.down, 0.1, 0.2)
        ..touch(HelpTouch.move, 0.15, 0.2)
        ..touch(HelpTouch.move, 0.3, 1.7)
        ..touch(HelpTouch.up, 0.3, 0.2)
        ..type('سلام')
        ..erase()
        ..enter()
        ..back();
      async.elapse(_second);
      expect(pair.screen.done, [
        'down 0.1 0.2',
        'move 0.15 0.2',
        'move 0.3 1.0',
        'up 0.3 0.2',
        'type سلام',
        'erase',
        'enter',
        'back',
      ]);
      pair.screen.refuse = HelpRefusal.ownerOnly;
      pair.viewer.touch(HelpTouch.up, 0.3, 0.2);
      async.elapse(_second);
      expect(pair.viewer.refusal, HelpRefusal.ownerOnly);
      expect(pair.viewer.refusals, 1);
    });
  });

  test('أوامر تالفة لا تفعل شيئاً', () {
    _run((async, pair) {
      async.elapse(_second);
      for (final bad in <Map<String, Object?>>[
        {},
        {'t': 'zzz'},
        {'t': 'p', 'e': 'x'},
        {
          't': 'p',
          'e': [
            1,
            [9, 0, 0, 0],
            [0, double.nan, 0, 0],
            [0, 0],
          ],
        },
        {'t': 'w', 's': 'x' * 501},
        {'t': 'w', 's': 4},
      ]) {
        pair.viewerLink.sendCommand(bad);
      }
      async.elapse(_second);
      expect(pair.screen.done, isEmpty);
      expect(pair.hostEnd, isNull);
    });
  });

  test('مرمِّز الفيديو تعطّل: تكمل بـJPEG', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.encoders.single.broken = true;
      pair.frames.clear();
      async.elapse(const Duration(seconds: 3));
      expect(pair.encoders.first.closed, isTrue);
      expect(pair.frames.last.codec, HelpCodec.jpeg);
    });
  });

  test('الإيقاف من أي طرف يوقف الصورة والتحكم فوراً', () {
    _run((async, pair) {
      async.elapse(_second);
      unawaited(pair.host.close());
      final sent = pair.hostLink.sentPictures.length;
      pair.viewer.touch(HelpTouch.down, 0, 0);
      async.elapse(const Duration(seconds: 5));
      expect(pair.hostLink.sentPictures, hasLength(sent));
      expect(pair.screen.done, isEmpty);
      expect(pair.viewerEnded, isTrue);
    });
    _run((async, pair) {
      async.elapse(_second);
      unawaited(pair.viewer.close());
      async.elapse(_second);
      expect(pair.hostEnd, 'developer');
    });
  });

  test('انقطاع قصير يُكمل، ودقيقة بلا قناة تنهي الجلسة', () {
    _run((async, pair) {
      async.elapse(_second);
      pair.hostLink.connect(value: false);
      async.flushMicrotasks();
      expect(pair.screen.released, greaterThan(0));
      async.elapse(const Duration(seconds: 20));
      expect(pair.viewer.lost, isTrue);
      pair.hostLink.connect();
      pair.frames.clear();
      async.elapse(const Duration(seconds: 5));
      expect(pair.viewer.lost, isFalse);
      expect(pair.frames, isNotEmpty);

      pair.hostLink.connect(value: false);
      async.elapse(const Duration(seconds: 62));
      expect(pair.hostEnd, 'lost');
    });
  });

  test('JPEG: صورة الشاشة وحدها دون الحشو، وتُفتح', () {
    final rgba = Uint8List.fromList([
      for (var i = 0; i < 32 * 32; i++) ...[200, 200, 200, 255],
    ]);
    final back = img.decodeJpg(
      JpegHelpEncoder.encodeNow(HelpImage(rgba, 32, 32, 20)),
    )!;
    expect((back.width, back.height), (32, 20));
    expect(back.getPixel(5, 5).r, closeTo(200, 4));
  });
}
