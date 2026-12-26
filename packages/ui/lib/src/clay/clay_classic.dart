import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/clay_theme.dart';

/// شكل سطح الطين: بارز (يبدو منفوخاً) أو غائر (مضغوط).
enum ClayDepth { raised, pressed }

/// يرسم سطح claymorphism: ظل فاتح من أعلى اليسار وداكن من أسفل اليمين
/// خلف سطح ناعم. الغائر يرسم الظلين داخل السطح.
///
/// الرسم كله في [CustomPainter] واحد (لا طبقات `BoxShadow` متعددة ولا
/// `BackdropFilter`)، ويُغلَّف بـ [RepaintBoundary] فيُخزَّن مرة واحدة ولا
/// يُعاد رسمه عند تحريك ما حوله.
class ClaySurfacePainter extends CustomPainter {
  const ClaySurfacePainter({
    required this.color,
    required this.shadowLight,
    required this.shadowDark,
    required this.radius,
    required this.depth,
    required this.elevation,
  });

  final Color color;
  final Color shadowLight;
  final Color shadowDark;
  final double radius;
  final ClayDepth depth;

  /// إزاحة الظل وتشويشه بالبكسل المنطقي.
  final double elevation;

  /// أقصى ما يتجاوزه الظل خارج حدود السطح، ليحجز [ClassicSurface] مكانه.
  static double bleed(double elevation) => elevation * 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(math.min(radius, size.shortestSide / 2)),
    );
    final sigma = elevation * 0.8;
    if (depth == ClayDepth.raised) {
      canvas
        ..drawRRect(
          rrect.shift(Offset(elevation, elevation)),
          Paint()
            ..color = shadowDark
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
        )
        ..drawRRect(
          rrect.shift(Offset(-elevation, -elevation)),
          Paint()
            ..color = shadowLight
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
        )
        ..drawRRect(rrect, Paint()..color = color);
      return;
    }
    // غائر: يُقصّ الرسم داخل السطح، وتُرسم حلقة خارجه ببلورة فتظهر ظلالاً
    // داخلية.
    canvas
      ..save()
      ..clipRRect(rrect)
      ..drawRRect(rrect, Paint()..color = color);
    final outside = Path()
      ..addRect(rrect.outerRect.inflate(bleed(elevation) + 8))
      ..addRRect(rrect)
      ..fillType = PathFillType.evenOdd;
    canvas
      ..drawPath(
        outside.shift(Offset(elevation, elevation)),
        Paint()
          ..color = shadowDark
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
      )
      ..drawPath(
        outside.shift(Offset(-elevation, -elevation)),
        Paint()
          ..color = shadowLight
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(ClaySurfacePainter old) =>
      old.color != color ||
      old.shadowLight != shadowLight ||
      old.shadowDark != shadowDark ||
      old.radius != radius ||
      old.depth != depth ||
      old.elevation != elevation;
}

/// سطح الشكل المعروف (`AppLook.classic`) بظلّيه المرسومين. ترسم به المكوّنات نفسها، ولا تستعمله الشاشات مباشرة.
class ClassicSurface extends StatelessWidget {
  const ClassicSurface({
    required this.radius,
    this.child,
    this.padding,
    this.depth = ClayDepth.raised,
    this.color,
    this.elevation = 6,
    this.width,
    this.height,
    this.alignment,
    super.key,
  });

  final Widget? child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final ClayDepth depth;
  final Color? color;

  /// إزاحة الظل بالبكسل.
  final double elevation;
  final double? width;
  final double? height;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return RepaintBoundary(
      child: Padding(
        // مساحة للظل خارج السطح حتى لا يُقصّ.
        padding: EdgeInsets.all(ClaySurfacePainter.bleed(elevation) / 2),
        child: CustomPaint(
          painter: ClaySurfacePainter(
            color:
                color ??
                (depth == ClayDepth.pressed ? p.surfacePressed : p.surface),
            shadowLight: p.shadowLight,
            shadowDark: p.shadowDark,
            radius: radius,
            depth: depth,
            elevation: elevation,
          ),
          child: Container(
            width: width,
            height: height,
            alignment: alignment,
            padding: padding,
            child: child,
          ),
        ),
      ),
    );
  }
}
