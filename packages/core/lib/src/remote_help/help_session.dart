import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'help_link.dart';

/// صورة خام من شاشة التطبيق: RGBA متتابعة بعرض وطول من مضاعفات 16.
class HelpImage {
  const HelpImage(this.rgba, this.width, this.height, this.contentHeight);

  final Uint8List rgba;
  final int width;
  final int height;

  /// ما تشغله الشاشة من [height].
  final int contentHeight;
}

enum HelpTouch { down, move, up, cancel }

/// لماذا لم تُنفَّذ ضغطة المطوّر.
enum HelpRefusal {
  /// زر لا يضغطه إلا صاحب الجهاز (حذف، مال، رسائل، حسابات).
  ownerOnly,

  /// الشاشة مخفية (كلمة سر، محادثة).
  hidden,

  /// صاحب الجهاز يلمس الشاشة الآن.
  ownerBusy,

  /// لا حقل مفتوح للكتابة.
  noField,
}

/// شاشة التطبيق عند صاحب المدرسة: تُلتقط وتُلمس، ولا تصل إلى ما خارج التطبيق.
abstract interface class HelpTarget {
  bool get hidden;

  /// هل رُسم جديد منذ آخر سؤال؟
  bool takeChanged();
  Future<HelpImage?> capture();

  /// [x] و[y] بين 0 و1 من مساحة التطبيق، و[at] وقت اللمسة عند المطوّر (لسرعة السحب).
  HelpRefusal? touch(HelpTouch kind, double x, double y, Duration at);

  /// يرفع أي لمسة للمطوّر بقيت معلّقة.
  void release();

  HelpRefusal? type(String text);
  HelpRefusal? erase();
  HelpRefusal? enter();
  HelpRefusal? back();
}

/// صورة خرجت من المرمِّز.
typedef HelpPicture = ({Uint8List data, bool key});

/// يضغط الصور المتتابعة. قد يُخرج مرمِّز الفيديو صورة متأخرة بواحدة: قائمة فارغة، ثم صورتان.
abstract interface class HelpEncoder {
  HelpCodec get codec;
  Future<List<HelpPicture>> encode(HelpImage image, {required bool key});
  Future<void> close();
}

/// JPEG حيث لا مرمِّز فيديو في الجهاز: أبطأ وأثقل، لكنه يعمل في كل مكان.
class JpegHelpEncoder implements HelpEncoder {
  const JpegHelpEncoder();

  @override
  HelpCodec get codec => HelpCodec.jpeg;

  static Uint8List encodeNow(HelpImage image) => img.encodeJpg(
    img.Image.fromBytes(
      width: image.width,
      height: image.contentHeight,
      bytes: image.rgba.buffer,
      bytesOffset: image.rgba.offsetInBytes,
      numChannels: 4,
    ),
    quality: 55,
  );

  @override
  Future<List<HelpPicture>> encode(
    HelpImage image, {
    required bool key,
  }) async => [(data: await Isolate.run(() => encodeNow(image)), key: true)];

  @override
  Future<void> close() async {}
}

/// طرف صاحب المدرسة: يرسل شاشة التطبيق وينفّذ لمسات المطوّر. لا يعمل إلا بين القبول والإيقاف.
class HelpHost {
  HelpHost({
    required this.link,
    required this.screen,
    required this.openEncoder,
    required this.onEnd,
    this.secondsLeft,
  }) {
    _subs = [
      link.commands.listen(_command),
      link.connected.listen((up) {
        _downTicks = up ? null : (_downTicks ?? 0);
        if (!up) screen.release();
      }),
    ];
    _timer = Timer.periodic(tick, (_) => unawaited(_tick()));
  }

  /// 12 صورة ونصف في الثانية على الأكثر: مع لمسات المطوّر تبقى القناة دون حدّها المجاني (100 رسالة في الثانية).
  static const Duration tick = Duration(milliseconds: 80);

  /// صور أُرسلت ولم يؤكد المطوّر وصولها؛ عندها ينتظر الإرسال فلا يتراكم التأخير.
  static const int window = 8;

  final HelpLink link;
  final HelpTarget screen;

  /// يفتح مرمِّزاً مما يفهمه المطوّر.
  final Future<HelpEncoder> Function(Set<HelpCodec> codecs) openEncoder;

  /// المطوّر أنهى، أو انقطعت القناة دقيقة.
  final void Function(String reason) onEnd;
  final int? Function()? secondsLeft;

  late final List<StreamSubscription<void>> _subs;
  late final Timer _timer;
  Set<HelpCodec>? _codecs;
  HelpEncoder? _encoder;
  bool _closed = false;
  bool _busy = false;
  bool _needKey = false;
  bool _hidden = false;
  int _ticks = 0;
  int? _downTicks;
  int _settle = 0;
  int _seq = 0;
  int _acked = 0;
  int _sentAt = 0;

  /// ما أُرسل في هذه الجلسة، للسقف الشهري.
  int bytes = 0;
  int messages = 0;

  static int _ticksIn(Duration time) =>
      time.inMilliseconds ~/ tick.inMilliseconds;

  void _say(Map<String, Object?> command) {
    messages++;
    link.sendCommand(command);
  }

  void _sayState() =>
      _say({'t': 'state', 'hidden': _hidden, 'left': ?secondsLeft?.call()});

  Future<void> _tick() async {
    _ticks++;
    final down = _downTicks;
    if (down != null) {
      _downTicks = down + 1;
      if (down > _ticksIn(const Duration(minutes: 1))) return _end('lost');
      return;
    }
    if (_codecs == null) return;
    if (screen.hidden != _hidden) {
      _hidden = screen.hidden;
      _needKey = true;
      _sayState();
    } else if (_ticks % _ticksIn(const Duration(seconds: 5)) == 0) {
      _sayState();
    }
    if (_busy || _hidden) return;
    final quiet = _ticks - _sentAt;
    if (_seq - _acked >= window) {
      // ضاع التأكيد أو توقف المطوّر: بعد ثانيتين صورة كاملة من جديد.
      if (quiet < _ticksIn(const Duration(seconds: 2))) return;
      _acked = _seq;
      _needKey = true;
    }
    if (_encoder?.codec == HelpCodec.jpeg && quiet < 3) return;
    if (screen.takeChanged()) {
      // بعد آخر تغيير بضع صور أخرى: بعض المرمِّزات يُخرج الصورة متأخرة بواحدة، والجودة تكتمل عند السكون.
      _settle = 3;
    } else if (_settle > 0) {
      _settle--;
    } else if (!_needKey) {
      return;
    }
    _busy = true;
    try {
      await _send();
    } finally {
      _busy = false;
    }
  }

  Future<void> _send() async {
    final image = await screen.capture();
    if (image == null || _closed) {
      _settle = 3;
      return;
    }
    final key = _needKey;
    final List<HelpPicture> pictures;
    try {
      _encoder ??= await openEncoder(_codecs!);
      pictures = await _encoder!.encode(image, key: key);
    } on Object catch (e) {
      // مرمِّز الجهاز تعطّل: تكمل الجلسة بـJPEG. وتعطّل JPEG نفسه لا علاج له.
      debugPrint('help-encoder: $e');
      await _dropEncoder();
      _codecs = {HelpCodec.jpeg};
      _settle = 3;
      return;
    }
    // قد تُفتح شاشة سرية أو تُوقف الجلسة أثناء الضغط.
    if (pictures.isEmpty || _closed || screen.hidden) return;
    _sentAt = _ticks;
    for (final picture in pictures) {
      if (picture.key) _needKey = false;
      final frame = HelpFrame(
        codec: _encoder!.codec,
        key: picture.key,
        seq: ++_seq,
        width: image.width,
        height: image.height,
        contentHeight: image.contentHeight,
        data: picture.data,
      );
      for (final part in frame.split()) {
        messages++;
        bytes += part.length;
        link.sendPicture(part);
      }
    }
  }

  void _command(Map<String, Object?> command) {
    if (_closed) return;
    switch (command['t']) {
      case 'hi':
        final names = command['codecs'];
        final codecs = {
          HelpCodec.jpeg,
          if (names is List)
            for (final codec in HelpCodec.values)
              if (names.contains(codec.name)) codec,
        };
        if (_codecs != null && !setEquals(_codecs, codecs)) {
          unawaited(_dropEncoder());
        }
        _codecs = codecs;
        _acked = _seq;
        _needKey = true;
        _sayState();
      case 'bye':
        _end('developer');
      case 'key':
        _acked = _seq;
        _needKey = true;
      case 'p':
        final seen = command['a'];
        if (seen is int) _acked = math.max(_acked, math.min(seen, _seq));
        final events = command['e'];
        if (events is List) _touches(events);
      case 'w':
        final text = command['s'];
        if (text is String && text.isNotEmpty && text.length <= 500) {
          _refuse(screen.type(text));
        }
      case 'del':
        _refuse(screen.erase());
      case 'enter':
        _refuse(screen.enter());
      case 'back':
        _refuse(screen.back());
    }
  }

  void _touches(List<Object?> events) {
    for (final event in events.take(60)) {
      if (event case [final int kind, final num x, final num y, final int ms]
          when kind >= 0 && kind < HelpTouch.values.length) {
        if (!x.isFinite || !y.isFinite) continue;
        _refuse(
          screen.touch(
            HelpTouch.values[kind],
            x.clamp(0, 1).toDouble(),
            y.clamp(0, 1).toDouble(),
            Duration(milliseconds: ms),
          ),
        );
      }
    }
  }

  /// يخبر المطوّر لماذا لم تُنفَّذ ضغطته.
  void refuse(HelpRefusal why) => _say({'t': 'no', 'why': why.name});

  void _refuse(HelpRefusal? why) {
    if (why != null) refuse(why);
  }

  Future<void> _dropEncoder() async {
    final old = _encoder;
    _encoder = null;
    await old?.close();
  }

  void _end(String reason) {
    if (_closed) return;
    unawaited(close());
    onEnd(reason);
  }

  /// يوقف الإرسال والتحكم فوراً.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    screen.release();
    _say({'t': 'bye'});
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _dropEncoder();
    await link.close();
  }
}

/// طرف المطوّر: يعرض الصور ويرسل لمساته.
class HelpViewer extends ChangeNotifier {
  HelpViewer({
    required this.link,
    required this.codecs,
    required this.onFrame,
    required this.onEnd,
  }) {
    _subs = [
      link.pictures.listen(_picture),
      link.commands.listen(_command),
      link.connected.listen((up) {
        if (up) _hello();
      }),
    ];
    _timer = Timer.periodic(tick, (_) => _tick());
  }

  static const Duration tick = Duration(milliseconds: 70);

  final HelpLink link;

  /// ما يفهمه هذا الجهاز؛ يقلّ إن تعطّل فاكّ الفيديو فيه، ثم [restart].
  Set<HelpCodec> codecs;
  final void Function(HelpFrame frame) onFrame;
  final VoidCallback onEnd;

  late final List<StreamSubscription<void>> _subs;
  late final Timer _timer;
  final _joiner = HelpFrameJoiner();
  final _events = <List<num>>[];
  final _clock = Stopwatch()..start();
  bool _closed = false;
  int _ticks = 0;
  int _heardAt = 0;
  int _askedAt = -1000;
  int _seen = 0;
  int _acked = 0;
  bool _needKey = true;

  /// صاحب المدرسة في شاشة مخفية الآن.
  bool get hidden => _hidden;
  bool _hidden = false;

  /// لا يصل شيء من صاحب المدرسة (انقطاع).
  bool get lost => _lost;
  bool _lost = true;

  int? get secondsLeft => _secondsLeft;
  int? _secondsLeft;

  /// آخر ضغطة رُفضت ولماذا؛ [refusals] يزيد مع كل رفض.
  HelpRefusal? get refusal => _refusal;
  HelpRefusal? _refusal;
  int get refusals => _refusals;
  int _refusals = 0;

  void _hello() {
    _askedAt = _ticks;
    link.sendCommand({
      't': 'hi',
      'codecs': [for (final codec in codecs) codec.name],
    });
  }

  void _askKey() {
    if (_ticks - _askedAt < 10) return;
    _askedAt = _ticks;
    link.sendCommand({'t': 'key'});
  }

  void _tick() {
    _ticks++;
    if (_events.isNotEmpty || _seen > _acked) _flush();
    final silent = _ticks - _heardAt;
    // صاحب المدرسة يرسل حاله كل 5 ثوانٍ ولو لم يتغير شيء.
    final lost = _heardAt == 0 || silent * tick.inMilliseconds > 12000;
    if (lost != _lost) {
      _lost = lost;
      notifyListeners();
    }
    if (lost && _ticks - _askedAt > 25) _hello();
  }

  void _flush() {
    _acked = _seen;
    link.sendCommand({
      't': 'p',
      if (_seen > 0) 'a': _seen,
      if (_events.isNotEmpty) 'e': List.of(_events),
    });
    _events.clear();
  }

  void _picture(Uint8List message) {
    if (_closed) return;
    _heardAt = _ticks;
    final frame = _joiner.add(message);
    if (frame == null) return;
    if (!frame.key && (_needKey || frame.seq != _seen + 1)) {
      _needKey = true;
      _seen = frame.seq;
      _askKey();
      return;
    }
    _needKey = false;
    _seen = frame.seq;
    onFrame(frame);
  }

  void _command(Map<String, Object?> command) {
    if (_closed) return;
    _heardAt = math.max(1, _ticks);
    switch (command['t']) {
      case 'state':
        _hidden = command['hidden'] == true;
        _secondsLeft = (command['left'] as num?)?.toInt();
        if (_needKey && !_hidden) _askKey();
        notifyListeners();
      case 'no':
        _refusal = HelpRefusal.values.asNameMap()[command['why']];
        _refusals++;
        notifyListeners();
      case 'bye':
        unawaited(close());
        onEnd();
    }
  }

  /// لمسة المطوّر، [x] و[y] بين 0 و1 من مساحة الصورة.
  void touch(HelpTouch kind, double x, double y) {
    if (_closed) return;
    num round(double v) => (v.clamp(0, 1) * 10000).round() / 10000;
    _events.add([kind.index, round(x), round(y), _clock.elapsedMilliseconds]);
    // أول اللمسة وآخرها فوراً، والحركة بينهما مجمَّعة.
    if (kind != HelpTouch.move) _flush();
  }

  void type(String text) => link.sendCommand({'t': 'w', 's': text});
  void erase() => link.sendCommand({'t': 'del'});
  void enter() => link.sendCommand({'t': 'enter'});
  void back() => link.sendCommand({'t': 'back'});

  /// تعطّل عرض الصور: من صورة كاملة، بما يفهمه الجهاز الآن.
  void restart() {
    _needKey = true;
    _hello();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    link.sendCommand({'t': 'bye'});
    for (final sub in _subs) {
      await sub.cancel();
    }
    await link.close();
  }
}
