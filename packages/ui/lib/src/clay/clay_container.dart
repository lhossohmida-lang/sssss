import 'package:flutter/material.dart';

import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_pressable.dart';
import 'clay_surface.dart';

/// سطح: بطاقة، أو ثانوي ([sunken])، أو طافٍ ([floating]: نافذة وورقة). في الشكل المعروف بارز أو غائر بظلّيه،
/// وفي الجديد أبيض بحدّ رقيق.
class ClayContainer extends StatelessWidget {
  const ClayContainer({
    this.child,
    this.padding,
    this._radius,
    this.sunken = false,
    this.floating = false,
    this.color,
    this.tint,
    this.width,
    this.height,
    this.alignment,
    super.key,
  }) : flat = false;

  /// صف قائمة أو عنصر داخل بطاقة: الزاوية أصغر، ولا هامش حوله.
  const ClayContainer.flat({
    this.child,
    this.padding,
    this._radius,
    this.color,
    this.tint,
    this.width,
    this.height,
    this.alignment,
    super.key,
  }) : flat = true,
       sunken = false,
       floating = false;

  final Widget? child;
  final EdgeInsetsGeometry? padding;
  final double? _radius;
  double get radius => _radius ?? (flat ? ClayRadius.md : ClayRadius.lg);

  /// سطح ثانوي أغمق قليلاً.
  final bool sunken;

  /// يطفو فوق الصفحة: له ظل.
  final bool floating;

  /// يستبدل لون السطح (مثلاً اللون الرئيسي في الأزرار).
  final Color? color;

  /// طبقة شفافة فوق اللون (مرور الفأرة، الضغط).
  final Color? tint;
  final double? width;
  final double? height;
  final AlignmentGeometry? alignment;

  /// صف قائمة أو عنصر داخل بطاقة: بلا هامش ولا ظلال، فلا يُرسم تشويش لكل صف أثناء التمرير.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // عناصر Material داخل البطاقة (ListTile, ExpansionTile) ترسم أثر الضغط فوق لونها لا تحته. صفوف القوائم
    // الطويلة لا تحتاجه.
    final content = flat || child == null
        ? child
        : Material(type: MaterialType.transparency, child: child);
    if (!flat) {
      return ClaySurface(
        radius: radius,
        padding: padding,
        depth: sunken ? ClayDepth.pressed : ClayDepth.raised,
        color: color,
        tint: tint,
        floating: floating,
        width: width,
        height: height,
        alignment: alignment,
        child: content,
      );
    }
    final fill = color ?? p.surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint == null ? fill : Color.alphaBlend(tint!, fill),
        borderRadius: BorderRadius.circular(radius),
        border: p.classic
            ? Border.all(color: p.outline.withValues(alpha: 0.5))
            : color != null
            ? null
            : Border.all(color: p.outline),
      ),
      child: Container(
        width: width,
        height: height,
        alignment: alignment,
        padding: padding,
        child: content,
      ),
    );
  }
}

/// بطاقة: [ClayContainer] بحشوة افتراضية، وتتحول إلى زر إن مُرّر [onTap].
class ClayCard extends StatelessWidget {
  const ClayCard({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(ClaySpacing.lg),
    this._radius,
    this.flat = false,
    this.semanticLabel,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double? _radius;

  /// للبطاقات داخل القوائم الطويلة.
  final bool flat;

  /// وصف لقارئ الشاشة عندما تكون البطاقة قابلة للنقر.
  final String? semanticLabel;

  Widget _surface(double radius, {Color? tint}) => flat
      ? ClayContainer.flat(
          radius: radius,
          padding: padding,
          tint: tint,
          child: child,
        )
      : ClayContainer(
          radius: radius,
          padding: padding,
          tint: tint,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius =
        _radius ?? (flat && !p.classic ? ClayRadius.md : ClayRadius.lg);
    if (onTap == null) return _surface(radius);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: ClayPressable(
        onTap: onTap,
        radius: radius,
        builder: (context, state) => _surface(
          radius,
          tint: p.classic
              ? null
              : state.pressed
              ? p.accent.withValues(alpha: 0.10)
              : state.hovered
              ? p.accent.withValues(alpha: 0.04)
              : null,
        ),
      ),
    );
  }
}

/// ما يُرسم فوق حبر التطبيق في الشكل الجديد: ألوانه تُقرأ على ذلك الحبر. لا أثر له في الشكل المعروف.
class ClayInk extends StatelessWidget {
  const ClayInk({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Theme(
      data: p.classic
          ? Theme.of(context)
          : ClayThemeData.onInk(context.clay.app, p.brightness),
      child: child,
    );
  }
}

/// بطاقة أهم ما في الشاشة: كبقية البطاقات في الشكل المعروف، وبحبر التطبيق في الجديد. واحدة لكل شاشة على الأكثر.
class ClayPanel extends StatelessWidget {
  const ClayPanel({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClayInk(
      child: ClayContainer(
        color: p.classic ? null : p.panel,
        padding: const EdgeInsets.all(ClaySpacing.lg),
        child: child,
      ),
    );
  }
}
