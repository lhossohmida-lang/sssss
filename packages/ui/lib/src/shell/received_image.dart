import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart' show tr;

import '../theme/clay_tokens.dart';

/// صورة جاءت من شخص آخر (مرفق محادثة، ملف فوج). تُقرأ أبعادها قبل فكّها: ملف صغير قد يصف صورة بمليارات
/// النقاط تملأ ذاكرة الهاتف. وما ليس صورة، أو تجاوز [maxPixels]، تظهر مكانه رسالة.
class ReceivedImage extends StatefulWidget {
  const ReceivedImage(this.bytes, {super.key});

  final Uint8List bytes;

  /// أكبر صورة تُعرض (نحو 200 ميغابايت في الذاكرة)؛ صور الهواتف أقل من نصفها.
  static const int maxPixels = 50 * 1000 * 1000;

  @override
  State<ReceivedImage> createState() => _ReceivedImageState();
}

class _ReceivedImageState extends State<ReceivedImage> {
  late final Future<bool> _fits = _check();

  Future<bool> _check() async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final pixels = descriptor.width * descriptor.height;
      descriptor.dispose();
      buffer.dispose();
      return pixels > 0 && pixels <= ReceivedImage.maxPixels;
    } on Object {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _fits,
    builder: (context, snapshot) => switch (snapshot.data) {
      null => const Padding(
        padding: EdgeInsets.all(ClaySpacing.xl),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: CircularProgressIndicator(),
        ),
      ),
      true => InteractiveViewer(
        child: Image.memory(widget.bytes, errorBuilder: (_, _, _) => _failed()),
      ),
      false => _failed(),
    },
  );

  Widget _failed() => Padding(
    padding: const EdgeInsets.all(ClaySpacing.xl),
    child: Text(
      tr('تعذّر عرض هذه الصورة: الملف تالف أو أكبر مما يحتمله الجهاز'),
      textAlign: TextAlign.center,
    ),
  );
}
