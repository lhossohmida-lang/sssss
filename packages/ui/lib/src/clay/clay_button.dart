import 'dart:async';

import 'package:flutter/material.dart';

import '../shell/undo_action_scope.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_classic.dart';
import 'clay_icons.dart';
import 'clay_pressable.dart';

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
    super.key,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final IconData? icon;
  final ClayButtonKind kind;
  final bool loading;

  /// يملأ عرض الأب على الهاتف؛ وعلى الشاشات العريضة يقف عند [maxExpandedWidth].
  final bool expand;

  /// زر بعرض شاشة حاسوب لا يُقرأ زراً: أطول من هذا لا يزيده وضوحاً.
  static const double maxExpandedWidth = 420;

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

  static Widget _classic(Color fill, Widget row, {required bool pressed}) =>
      AnimatedScale(
        scale: pressed ? 0.97 : 1,
        duration: ClayDuration.press,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: ClaySpacing.minTouchTarget,
            minWidth: ClaySpacing.minTouchTarget,
          ),
          child: ClassicSurface(
            radius: ClayRadius.pill,
            depth: pressed ? ClayDepth.pressed : ClayDepth.raised,
            color: fill,
            elevation: pressed ? 3 : 5,
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.xl,
              vertical: ClaySpacing.md,
            ),
            alignment: Alignment.center,
            child: row,
          ),
        ),
      );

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
        builder: (context, state) => p.classic
            ? _classic(fill, row, pressed: state.pressed)
            : AnimatedContainer(
                duration: ClayDuration.of(context, ClayDuration.press),
                constraints: const BoxConstraints(
                  minHeight: ClaySpacing.minTouchTarget,
                  minWidth: ClaySpacing.minTouchTarget,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.lg,
                  vertical: ClaySpacing.sm,
                ),
                decoration: BoxDecoration(
                  // يغمق نحو لون النص: يصلح للممتلئ والمحدود في الوضعين.
                  color: Color.alphaBlend(
                    (border == null ? p.panel : p.accent).withValues(
                      alpha: state.pressed
                          ? 0.24
                          : state.hovered
                          ? 0.10
                          : 0,
                    ),
                    fill,
                  ),
                  borderRadius: BorderRadius.circular(ClayRadius.md),
                  border: Border.all(color: border ?? Colors.transparent),
                ),
                child: Center(widthFactor: 1, heightFactor: 1, child: row),
              ),
      ),
    );
    if (!expand || p.classic) return button;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxExpandedWidth),
        child: button,
      ),
    );
  }
}
