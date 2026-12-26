import 'package:flutter/material.dart';

import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';

/// حالة العنصر القابل للضغط لحظة رسمه.
typedef ClayPressState = ({bool hovered, bool pressed});

/// أساس كل ما يُضغط: لمس وفأرة ولوحة مفاتيح (Tab ثم Enter أو المسافة)، وإطار واضح حول ما عليه التركيز.
///
/// الإطار يُرسم خارج العنصر فلا يغيّر حجمه ولا يختفي على زر بلون التطبيق.
class ClayPressable extends StatefulWidget {
  const ClayPressable({
    required this.onTap,
    required this.builder,
    this._radius,
    super.key,
  });

  /// دونه لا يُضغط ولا يأخذ التركيز.
  final VoidCallback? onTap;
  final double? _radius;
  double get radius => _radius ?? ClayRadius.md;
  final Widget Function(BuildContext context, ClayPressState state) builder;

  @override
  State<ClayPressable> createState() => _ClayPressableState();
}

class _ClayPressableState extends State<ClayPressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onTap != null;

  void _set({bool? hovered, bool? pressed, bool? focused}) {
    // قد يُزال العنصر من الشجرة والإصبع عليه (انتقال صفحة أو إعادة بناء قائمة).
    if (!mounted) return;
    final h = hovered ?? _hovered;
    final p = pressed ?? _pressed;
    final f = focused ?? _focused;
    if (h == _hovered && p == _pressed && f == _focused) return;
    setState(() {
      _hovered = h;
      _pressed = p;
      _focused = f;
    });
  }

  @override
  void didUpdateWidget(ClayPressable old) {
    super.didUpdateWidget(old);
    if (!_enabled) _hovered = _pressed = _focused = false;
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, (
      hovered: _hovered && _enabled,
      pressed: _pressed && _enabled,
    ));
    if (!_enabled) return child;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) => _set(hovered: value),
      onShowFocusHighlight: (value) => _set(focused: value),
      child: Listener(
        onPointerDown: (_) => _set(pressed: true),
        onPointerUp: (_) => _set(pressed: false),
        onPointerCancel: (_) => _set(pressed: false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: CustomPaint(
            foregroundPainter: _focused
                ? _FocusRing(context.palette.accent, widget.radius)
                : null,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _FocusRing extends CustomPainter {
  const _FocusRing(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      (Offset.zero & size).inflate(3),
      Radius.circular(radius + 3),
    ),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );

  @override
  bool shouldRepaint(_FocusRing old) =>
      old.color != color || old.radius != radius;
}
