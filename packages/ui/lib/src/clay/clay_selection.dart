import 'package:flutter/material.dart';

import '../theme/app_look.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_container.dart';
import 'clay_icons.dart';
import 'clay_pressable.dart';

/// شريحة اختيار (مستوى، مادة، حالة). المحددة بلون التطبيق الرئيسي.
class ClayChip extends StatelessWidget {
  const ClayChip({
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
    this.color,
    super.key,
  });

  final String label;
  final bool selected;

  /// دونه تكون الشريحة للعرض فقط (وسم).
  final VoidCallback? onTap;
  final IconData? icon;

  /// لون مخصص للوسم (مثلاً لون حالة)، يستبدل لون التحديد.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final tone = color ?? p.accent;
    final filled = selected && color == null;
    final foreground = filled ? p.onAccent : (color ?? p.text);
    Widget chip(Color? tint) => ClayContainer.flat(
      radius: p.classic ? ClayRadius.pill : ClayRadius.md,
      color: filled ? p.accent : null,
      tint: tint,
      padding: const EdgeInsets.symmetric(
        horizontal: ClaySpacing.md,
        vertical: ClaySpacing.xs,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: p.classic ? 32 : 28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              ClayIcon(icon, size: 16, color: selected ? foreground : tone),
              const SizedBox(width: ClaySpacing.xs),
            ],
            Text(label, style: text.labelMedium!.copyWith(color: foreground)),
          ],
        ),
      ),
    );
    if (onTap == null) return chip(null);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: ClayPressable(
        onTap: onTap,
        builder: (context, state) => ConstrainedBox(
          // مساحة لمس 48 دون تكبير الشكل المرسوم.
          constraints: const BoxConstraints(
            minWidth: ClaySpacing.minTouchTarget,
            minHeight: ClaySpacing.minTouchTarget,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: chip(
              state.hovered || state.pressed
                  ? tone.withValues(alpha: 0.08)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// مفتاح تشغيل وإيقاف.
class ClayToggle extends StatelessWidget {
  const ClayToggle({
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    super.key,
  });

  final bool value;

  /// دونه يكون المفتاح معطّلاً.
  final ValueChanged<bool>? onChanged;

  /// وصف لقارئ الشاشة (ماذا يشغّل المفتاح).
  final String? semanticLabel;

  static const double width = 52;
  static const double height = 30;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: ClayPressable(
        onTap: enabled ? () => onChanged!(!value) : null,
        builder: (context, state) => SizedBox(
          width: ClaySpacing.minTouchTarget + 8,
          height: ClaySpacing.minTouchTarget,
          child: Center(
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedContainer(
                      duration: ClayDuration.of(context, ClayDuration.fast),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(height),
                        color: !(value && enabled)
                            ? p.surfacePressed
                            : p.classic
                            ? p.accent.withValues(alpha: 0.35)
                            : p.accent,
                        border: Border.all(
                          color: p.classic
                              ? p.outline.withValues(alpha: 0.6)
                              : value && enabled
                              ? p.accent
                              : enabled
                              ? p.outlineStrong
                              : p.outline,
                        ),
                      ),
                    ),
                  ),
                  AnimatedAlign(
                    duration: ClayDuration.of(context, ClayDuration.fast),
                    curve: Curves.easeOut,
                    // الاتجاه RTL: «مشغّل» نحو اليسار (نهاية السطر) تلقائياً.
                    alignment: value
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: EdgeInsets.all(p.classic ? 3 : 4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: !enabled
                              ? p.outline
                              : p.classic
                              ? (value ? p.accent : p.surface)
                              : value
                              ? p.onAccent
                              : p.outlineStrong,
                          boxShadow: p.classic
                              ? [
                                  BoxShadow(
                                    color: p.shadowDark.withValues(alpha: 0.6),
                                    blurRadius: 3,
                                    offset: const Offset(1, 1),
                                  ),
                                ]
                              : null,
                        ),
                        child: SizedBox.square(
                          dimension: height - (p.classic ? 6 : 8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// مربع اختيار.
class ClayCheckbox extends StatelessWidget {
  const ClayCheckbox({
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  static double get size => AppLook.isClassic ? 28 : 24;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onChanged != null;
    return Semantics(
      checked: value,
      enabled: enabled,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: ClayPressable(
        onTap: enabled ? () => onChanged!(!value) : null,
        builder: (context, state) => SizedBox.square(
          dimension: ClaySpacing.minTouchTarget,
          child: Center(
            child: AnimatedContainer(
              duration: ClayDuration.of(context, ClayDuration.fast),
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  p.classic ? ClayRadius.sm / 1.5 : ClayRadius.sm,
                ),
                color: value
                    ? (enabled ? p.accent : p.outline)
                    : enabled && !p.classic
                    ? p.surface
                    : p.surfacePressed,
                border: Border.all(
                  color: value
                      ? Colors.transparent
                      : enabled && !p.classic
                      ? p.outlineStrong
                      : p.outline,
                  width: 1.5,
                ),
              ),
              child: value
                  ? ClayIcon(
                      ClayIcons.check,
                      size: p.classic ? 20 : 18,
                      color: p.onAccent,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
