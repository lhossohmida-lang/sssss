import 'dart:async';

import 'package:flutter/material.dart';

import '../remote_help/help_zones.dart';
import '../shell/undo_action_scope.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_icons.dart';
import 'clay_pressable.dart';
import 'clay_surface.dart';

/// نوع الزر.
enum ClayButtonKind {
  /// بلون التطبيق الرئيسي (الإجراء الأساسي في الشاشة).
  primary,

  /// بسطح عادي (إجراء ثانوي).
  secondary,

  /// بلون الخطر (حذف، إلغاء).
  danger,
}

/// زر: لون واحد ممتلئ للإجراء الأساسي. في الشكل المعروف حبّة بارزة تنضغط تحت الإصبع، وفي الجديد يغمق قليلاً
/// وللثانوي حدّ رقيق.
///
/// الحجم الأدنى 48 بكسلاً (مساحة لمس مريحة)، ويأخذ التركيز بلوحة المفاتيح. أثناء [loading] يُعطَّل النقر
/// ويظهر مؤشر دوّار، فلا يُرسل المستخدم العملية مرتين. دون [onPressed] يكون الزر معطّلاً وباهتاً.
class ClayButton extends StatelessWidget {
  const ClayButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = ClayButtonKind.primary,
    this.loading = false,
    this.expand = false,
    this.ownerOnly = false,
    super.key,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final IconData? icon;
  final ClayButtonKind kind;
  final bool loading;

  /// يملأ عرض الأب.
  final bool expand;

  /// لا يضغطه المطوّر أثناء المساعدة من بعيد (مال، رسائل، حسابات). وكل زر خطر كذلك.
  final bool ownerOnly;

  bool get enabled => onPressed != null && !loading;

  Future<void> _press(BuildContext context) async {
    final callback = onPressed;
    if (callback == null) return;
    final scope = UndoActionScope.maybeOf(context);
    if (scope == null || !scope.enabled) {
      await callback();
      return;
    }
    await scope.run(label, callback);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (Color fill, Color content, Color? border) = switch (kind) {
      ClayButtonKind.secondary when p.classic => (
        p.surface,
        enabled ? p.text : p.textMuted,
        null,
      ),
      _ when !enabled => (p.surfacePressed, p.textMuted, null),
      ClayButtonKind.primary => (p.accent, p.onAccent, null),
      ClayButtonKind.secondary => (p.surface, p.text, p.outlineStrong),
      ClayButtonKind.danger => (p.status.danger, p.onAccent, null),
    };
    final leading = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: content),
          )
        : icon == null
        ? null
        : ClayIcon(icon, size: 20, color: content);
    final row = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (leading != null) ...[
          leading,
          const SizedBox(width: ClaySpacing.sm),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge!
                .copyWith(color: content),
          ),
        ),
      ],
    );

    final button = Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? () => unawaited(_press(context)) : null,
      child: ClayPressable(
        onTap: enabled ? () => unawaited(_press(context)) : null,
        radius: p.classic ? ClayRadius.pill : null,
        builder: (context, state) {
          final sinks = p.classic && state.pressed;
          return AnimatedScale(
            scale: sinks ? 0.97 : 1,
            duration: ClayDuration.press,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: ClaySpacing.minTouchTarget,
                minWidth: ClaySpacing.minTouchTarget,
              ),
              child: ClaySurface(
                radius: p.classic ? ClayRadius.pill : ClayRadius.md,
                depth: sinks ? ClayDepth.pressed : ClayDepth.raised,
                color: fill,
                // يغمق نحو لون النص: يصلح للممتلئ والمحدود في الوضعين.
                tint: (border == null ? p.panel : p.accent).withValues(
                  alpha: state.pressed
                      ? 0.24
                      : state.hovered
                      ? 0.10
                      : 0,
                ),
                border: border,
                elevation: sinks ? 3 : 5,
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.xl,
                  vertical: ClaySpacing.md,
                ),
                alignment: Alignment.center,
                child: row,
              ),
            ),
          );
        },
      ),
    );
    return ownerOnly || kind == ClayButtonKind.danger
        ? HelpOwnerOnly(child: button)
        : button;
  }
}
