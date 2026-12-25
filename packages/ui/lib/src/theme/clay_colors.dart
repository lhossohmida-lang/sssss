import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart';

/// ألوان الحالات: تُستعمل للحضور والمستحقات والتنبيهات بنفس الدلالة في كل
/// التطبيقات (أخضر حاضر، أحمر غائب، بنفسجي برخصة، برتقالي عليه مستحقات).
@immutable
class ClayStatusColors {
  const ClayStatusColors({
    required this.success,
    required this.danger,
    required this.warning,
    required this.info,
    required this.excused,
  });

  /// حاضر، مدفوع، نجاح.
  final Color success;

  /// غائب، خطأ، حذف.
  final Color danger;

  /// عليه مستحقات، تنبيه.
  final Color warning;

  /// معلومة، قيد الانتظار.
  final Color info;

  /// غائب برخصة.
  final Color excused;

  static const light = ClayStatusColors(
    success: Color(0xFF1A7440),
    danger: Color(0xFFBC2A36),
    warning: Color(0xFF97500A),
    info: Color(0xFF23609F),
    excused: Color(0xFF7046B4),
  );

  static const dark = ClayStatusColors(
    success: Color(0xFF62D18E),
    danger: Color(0xFFFF8A91),
    warning: Color(0xFFF6B45C),
    info: Color(0xFF86BAFF),
    excused: Color(0xFFC3A5FF),
  );

  /// لون حالة حضور التلميذ.
  Color forAttendance(AttendanceStatus status) => switch (status) {
    AttendanceStatus.present => success,
    AttendanceStatus.absent => danger,
    AttendanceStatus.excused => excused,
  };

  /// لون حالة طلب الأستاذ.
  Color forRequest(SessionRequestStatus status) => switch (status) {
    SessionRequestStatus.pending => info,
    SessionRequestStatus.approved => success,
    SessionRequestStatus.rejected => danger,
  };

  static ClayStatusColors lerp(
    ClayStatusColors a,
    ClayStatusColors b,
    double t,
  ) => ClayStatusColors(
    success: Color.lerp(a.success, b.success, t)!,
    danger: Color.lerp(a.danger, b.danger, t)!,
    warning: Color.lerp(a.warning, b.warning, t)!,
    info: Color.lerp(a.info, b.info, t)!,
    excused: Color.lerp(a.excused, b.excused, t)!,
  );

  @override
  bool operator ==(Object other) =>
      other is ClayStatusColors &&
      other.success == success &&
      other.danger == danger &&
      other.warning == warning &&
      other.info == info &&
      other.excused == excused;

  @override
  int get hashCode => Object.hash(success, danger, warning, info, excused);
}

/// لوحة الألوان الكاملة لتطبيق في وضع (فاتح أو داكن).
///
/// ورق فاتح بارد، وسطوح بيضاء تفصلها حدود رقيقة لا ظلال، وحبر كحلي للنص. لون واحد لكل تطبيق للإجراء الأساسي،
/// وذهبي الشعار ([marker]) لعلامة «أنت هنا» وحدها.
@immutable
class ClayPalette {
  const ClayPalette({
    required this.brightness,
    required this.accent,
    required this.onAccent,
    required this.background,
    required this.surface,
    required this.surfacePressed,
    required this.text,
    required this.textMuted,
    required this.outline,
    required this.outlineStrong,
    required this.panel,
    required this.onPanel,
    required this.marker,
    required this.shadow,
    required this.status,
  });

  final Brightness brightness;

  /// اللون الرئيسي للتطبيق: الإجراء الأساسي والمحدَّد والروابط.
  final Color accent;

  /// لون النص والأيقونات فوق [accent].
  final Color onAccent;

  /// خلفية الشاشة.
  final Color background;

  /// سطح البطاقات والحقول والنوافذ.
  final Color surface;

  /// سطح ثانوي: رؤوس الجداول، المعطَّل، ومجرى المؤشرات.
  final Color surfacePressed;

  final Color text;

  /// النص الثانوي.
  final Color textMuted;

  /// الحدود الرقيقة والفواصل.
  final Color outline;

  /// حدود ما يُكتب فيه أو يُضغط (3:1 على الأقل مع ما حوله، WCAG 1.4.11).
  final Color outlineStrong;

  /// القائمة الجانبية وشاشة الدخول: حبر التطبيق.
  final Color panel;
  final Color onPanel;

  /// علامة المكان الحالي في التنقل.
  final Color marker;

  /// ظل ما يطفو فوق الصفحة وحده (نافذة، قائمة).
  final Color shadow;

  final ClayStatusColors status;

  bool get isDark => brightness == Brightness.dark;

  /// خلفية خفيفة بلون [color] فوق [surface]، يبقى النص بذلك اللون مقروءاً عليها (4.5 على الأقل). وفوق حبر
  /// التطبيق ([ClayPalette.onInk]) تُعتَّم الخلفية بدل تلوينها: لون فوق حبر ملوَّن لا يبلغ ذلك التباين.
  Color soft(Color color) => background == panel
      ? Color.alphaBlend(const Color(0x4D000000), panel)
      : Color.alphaBlend(
          color.withValues(alpha: isDark ? 0.18 : 0.11),
          surface,
        );

  /// اللون الرئيسي لكل تطبيق، يميّز التطبيقات الثلاثة بصرياً.
  static Color accentFor(AppIdentity app, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (app) {
      AppIdentity.admin =>
        dark ? const Color(0xFFA7B8FF) : const Color(0xFF24408E),
      AppIdentity.teacher =>
        dark ? const Color(0xFF5CD0BF) : const Color(0xFF0B6A60),
      AppIdentity.student =>
        dark ? const Color(0xFF85BBFF) : const Color(0xFF1762B5),
    };
  }

  /// لوحة تطبيق [app] في الوضع [brightness].
  factory ClayPalette.of(AppIdentity app, Brightness brightness) {
    final accent = accentFor(app, brightness);
    if (brightness == Brightness.dark) {
      return ClayPalette(
        brightness: brightness,
        accent: accent,
        onAccent: const Color(0xFF0E1424),
        background: const Color(0xFF0E1424),
        surface: const Color(0xFF172036),
        surfacePressed: const Color(0xFF212C47),
        text: const Color(0xFFE8ECF6),
        textMuted: const Color(0xFFA3AEC7),
        outline: const Color(0xFF2C3855),
        outlineStrong: const Color(0xFF7583A3),
        panel: const Color(0xFF111A30),
        onPanel: const Color(0xFFE8ECF6),
        marker: const Color(0xFFF2B233),
        shadow: const Color(0x99000000),
        status: ClayStatusColors.dark,
      );
    }
    return ClayPalette(
      brightness: brightness,
      accent: accent,
      onAccent: const Color(0xFFFFFFFF),
      background: const Color(0xFFF3F5F9),
      surface: const Color(0xFFFFFFFF),
      surfacePressed: const Color(0xFFE9EDF5),
      text: const Color(0xFF141C33),
      textMuted: const Color(0xFF55607A),
      outline: const Color(0xFFD5DBE6),
      outlineStrong: const Color(0xFF7A849B),
      panel: switch (app) {
        AppIdentity.admin => const Color(0xFF16264F),
        AppIdentity.teacher => const Color(0xFF0B3F3A),
        AppIdentity.student => const Color(0xFF12345F),
      },
      onPanel: const Color(0xFFFFFFFF),
      marker: const Color(0xFFBF8300),
      shadow: const Color(0x33141C33),
      status: ClayStatusColors.light,
    );
  }

  /// ألوان ما يُرسم فوق حبر التطبيق ([panel]) في الوضع [brightness]: ألوان الوضع الداكن، وسطوحه وحدوده أفتح من
  /// الحبر نفسه.
  factory ClayPalette.onInk(AppIdentity app, Brightness brightness) {
    final ink = ClayPalette.of(app, brightness).panel;
    final dark = ClayPalette.of(app, Brightness.dark);
    Color over(double alpha) =>
        Color.alphaBlend(Colors.white.withValues(alpha: alpha), ink);
    return ClayPalette(
      brightness: Brightness.dark,
      accent: dark.accent,
      onAccent: dark.onAccent,
      background: ink,
      surface: over(0.08),
      surfacePressed: over(0.14),
      text: dark.text,
      textMuted: const Color(0xFFBAC4D8),
      outline: over(0.18),
      outlineStrong: over(0.50),
      panel: ink,
      onPanel: dark.onPanel,
      marker: dark.marker,
      shadow: dark.shadow,
      status: dark.status,
    );
  }

  static ClayPalette lerp(ClayPalette a, ClayPalette b, double t) =>
      ClayPalette(
        brightness: t < 0.5 ? a.brightness : b.brightness,
        accent: Color.lerp(a.accent, b.accent, t)!,
        onAccent: Color.lerp(a.onAccent, b.onAccent, t)!,
        background: Color.lerp(a.background, b.background, t)!,
        surface: Color.lerp(a.surface, b.surface, t)!,
        surfacePressed: Color.lerp(a.surfacePressed, b.surfacePressed, t)!,
        text: Color.lerp(a.text, b.text, t)!,
        textMuted: Color.lerp(a.textMuted, b.textMuted, t)!,
        outline: Color.lerp(a.outline, b.outline, t)!,
        outlineStrong: Color.lerp(a.outlineStrong, b.outlineStrong, t)!,
        panel: Color.lerp(a.panel, b.panel, t)!,
        onPanel: Color.lerp(a.onPanel, b.onPanel, t)!,
        marker: Color.lerp(a.marker, b.marker, t)!,
        shadow: Color.lerp(a.shadow, b.shadow, t)!,
        status: ClayStatusColors.lerp(a.status, b.status, t),
      );

  List<Object> get _all => [
    brightness,
    accent,
    onAccent,
    background,
    surface,
    surfacePressed,
    text,
    textMuted,
    outline,
    outlineStrong,
    panel,
    onPanel,
    marker,
    shadow,
    status,
  ];

  @override
  bool operator ==(Object other) =>
      other is ClayPalette && listEquals(other._all, _all);

  @override
  int get hashCode => Object.hashAll(_all);
}
