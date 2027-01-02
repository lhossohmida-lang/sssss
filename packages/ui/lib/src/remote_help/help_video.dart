import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:school_core/school_core.dart';

/// مرمِّز الفيديو وفاكّه في الجهاز نفسه (MediaCodec في Android وMedia Foundation في Windows)، بلا أي مكتبة.
const MethodChannel helpChannel = MethodChannel('dz.school.admin/remote_help');

/// تبقى الشاشة مضاءة أثناء الجلسة: لمسات المطوّر لا يعدّها النظام لمساً.
Future<void> helpKeepAwake({required bool on}) async {
  try {
    await helpChannel.invokeMethod<void>('awake', on);
  } on Object {
    // جهاز لا يدعمها: تنطفئ الشاشة في وقتها المعتاد.
  }
}

/// H.264 من مرمِّز الجهاز. أي خطأ يرميه يُكمل [HelpHost] بـJPEG.
class PlatformHelpEncoder implements HelpEncoder {
  @override
  HelpCodec get codec => HelpCodec.h264;

  @override
  Future<List<HelpPicture>> encode(HelpImage image, {required bool key}) async {
    final answer = await helpChannel.invokeListMethod<Map<Object?, Object?>>(
      'encode',
      {
        'rgba': image.rgba,
        'width': image.width,
        'height': image.height,
        'key': key,
        // كافٍ للنصوص، ويبقي ربع ساعة في حدود 10 إلى 20 ميغابايت.
        'bitrate': image.width > image.height ? 800000 : 500000,
      },
    );
    return [
      for (final picture in answer ?? const <Map<Object?, Object?>>[])
        (data: picture['data']! as Uint8List, key: picture['key'] == true),
    ];
  }

  @override
  Future<void> close() => helpChannel.invokeMethod<void>('encoderClose');
}

Future<HelpEncoder> openHelpEncoder(Set<HelpCodec> codecs) async =>
    codecs.contains(HelpCodec.h264)
    ? PlatformHelpEncoder()
    : const JpegHelpEncoder();

/// يعرض الصور المتتابعة عند المطوّر.
class HelpPlayer extends ChangeNotifier {
  HelpPlayer({required this.onBroken});

  /// فاكّ الفيديو في الجهاز (هاتف المطوّر Android)؛ غيره يُرسل له JPEG.
  static Set<HelpCodec> get supported => {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      HelpCodec.h264,
    HelpCodec.jpeg,
  };

  /// فاكّ الفيديو تعطّل: يلزم البدء من صورة كاملة.
  final VoidCallback onBroken;

  Future<void> _queue = Future.value();
  int _waiting = 0;
  bool _disposed = false;
  (int, int, int)? _shape;
  int? _texture;
  ui.Image? _image;

  /// عرض الصورة وطولها دون الحشو، أو `null` قبل أول صورة.
  Size? get content => switch (_shape) {
    (final width, _, final height) => Size(width * 1, height * 1),
    null => null,
  };

  void show(HelpFrame frame) {
    // JPEG كل صورة وحدها: ما تأخر منها يُترك. والفيديو كل صورة تُبنى على ما قبلها فلا يُترك شيء.
    if (frame.codec == HelpCodec.jpeg && _waiting > 1) return;
    _waiting++;
    _queue = _queue.then((_) => _show(frame)).whenComplete(() => _waiting--);
  }

  Future<void> _show(HelpFrame frame) async {
    if (_disposed) return;
    try {
      if (frame.codec == HelpCodec.h264) {
        await _video(frame);
      } else {
        final codec = await ui.instantiateImageCodec(frame.data);
        final image = (await codec.getNextFrame()).image;
        codec.dispose();
        if (_disposed) return image.dispose();
        _image?.dispose();
        _image = image;
        await _closeVideo();
      }
    } on Object catch (e) {
      debugPrint('help-player: $e');
      if (_disposed) return;
      await _closeVideo();
      onBroken();
      return;
    }
    if (_disposed) return;
    _shape = (frame.width, frame.height, frame.contentHeight);
    notifyListeners();
  }

  Future<void> _video(HelpFrame frame) async {
    final shape = _shape;
    if (_texture == null ||
        shape?.$1 != frame.width ||
        shape?.$2 != frame.height) {
      final sets = h264ParameterSets(frame.data);
      if (!frame.key || sets == null) throw StateError('يلزم صورة كاملة');
      await _closeVideo();
      _texture = await helpChannel.invokeMethod<int>('decoderOpen', {
        'width': frame.width,
        'height': frame.height,
        'sps': sets.sps,
        'pps': sets.pps,
      });
    }
    await helpChannel.invokeMethod<void>('decode', {
      'data': frame.data,
      'key': frame.key,
    });
    _image?.dispose();
    _image = null;
  }

  Future<void> _closeVideo() async {
    if (_texture == null) return;
    _texture = null;
    try {
      await helpChannel.invokeMethod<void>('decoderClose');
    } on Object {
      // أُغلق من قبل.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_queue.whenComplete(_closeVideo));
    _image?.dispose();
    super.dispose();
  }
}

/// الصورة الحالية، بمقاس ما يعطيها أبوها.
class HelpPlayerView extends StatelessWidget {
  const HelpPlayerView(this.player, {super.key});

  final HelpPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final texture = player._texture;
      if (texture == null) {
        return RawImage(image: player._image, fit: BoxFit.fill);
      }
      final (_, height, content) = player._shape!;
      // أسفل الفيديو حشو لا يُعرض.
      return LayoutBuilder(
        builder: (context, box) {
          final full = box.maxHeight * height / content;
          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: full,
              maxHeight: full,
              child: Texture(textureId: texture),
            ),
          );
        },
      );
    },
  );
}
