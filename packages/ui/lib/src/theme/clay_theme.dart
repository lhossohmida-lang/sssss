import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:school_core/school_core.dart';

import 'app_look.dart';
import 'clay_colors.dart';
import 'clay_tokens.dart';

/// رموز التصميم كاملة كامتداد لـ [ThemeData]: `ClayTheme.of(context)`.
@immutable
class ClayTheme extends ThemeExtension<ClayTheme> {
  const ClayTheme({required this.app, required this.palette});

  /// يبني الرموز لتطبيق [app] في الوضع [brightness].
  factory ClayTheme.of(AppIdentity app, Brightness brightness) =>
      ClayTheme(app: app, palette: ClayPalette.of(app, brightness));

  final AppIdentity app;
  final ClayPalette palette;

  @override
  ClayTheme copyWith({AppIdentity? app, ClayPalette? palette}) =>
      ClayTheme(app: app ?? this.app, palette: palette ?? this.palette);

  @override
  ClayTheme lerp(ThemeExtension<ClayTheme>? other, double t) {
    if (other is! ClayTheme) return this;
    return ClayTheme(
      app: t < 0.5 ? app : other.app,
      palette: ClayPalette.lerp(palette, other.palette, t),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ClayTheme && other.app == app && other.palette == palette;

  @override
  int get hashCode => Object.hash(app, palette);
}

/// اختصار للوصول إلى رموز التصميم من أي ودجت.
extension ClayContext on BuildContext {
  /// الرموز الحالية. وجود [ClayThemeData.build] في أعلى الشجرة شرط.
  ClayTheme get clay {
    final theme = Theme.of(this).extension<ClayTheme>();
    assert(theme != null, 'استعمل ClayThemeData.build في MaterialApp.theme');
    return theme!;
  }

  /// لوحة الألوان الحالية.
  ClayPalette get palette => clay.palette;
}

/// يبني [ThemeData] لتطبيق من التطبيقات الثلاثة.
abstract final class ClayThemeData {
  /// الوضع الفاتح لتطبيق [app].
  static ThemeData light(AppIdentity app) => build(app, Brightness.light);

  /// الوضع الداكن لتطبيق [app].
  static ThemeData dark(AppIdentity app) => build(app, Brightness.dark);

  /// نمط نص بخط الواجهة.
  static TextStyle textStyle({
    required Color color,
    required double size,
    double weight = ClayFontWeight.regular,
    double height = 1.5,
  }) => TextStyle(
    fontFamily: clayFontFamily,
    package: clayFontPackage,
    fontSize: size,
    fontWeight: ClayFontWeight.asFontWeight(weight),
    fontVariations: AppLook.isClassic ? [FontVariation.weight(weight)] : null,
    height: height,
    color: color,
  );

  static TextTheme _classicTextTheme(ClayPalette p) {
    TextStyle style(double size, double weight, {Color? color}) =>
        textStyle(color: color ?? p.text, size: size, weight: weight);
    return TextTheme(
      displaySmall: style(ClayFontSize.display, ClayFontWeight.bold),
      headlineMedium: style(ClayFontSize.headline, ClayFontWeight.bold),
      headlineSmall: style(ClayFontSize.headline, ClayFontWeight.semiBold),
      titleLarge: style(ClayFontSize.title, ClayFontWeight.bold),
      titleMedium: style(ClayFontSize.bodyLarge, ClayFontWeight.semiBold),
      titleSmall: style(ClayFontSize.body, ClayFontWeight.semiBold),
      bodyLarge: style(ClayFontSize.bodyLarge, ClayFontWeight.regular),
      bodyMedium: style(ClayFontSize.body, ClayFontWeight.regular),
      bodySmall: style(
        ClayFontSize.caption,
        ClayFontWeight.regular,
        color: p.textMuted,
      ),
      labelLarge: style(ClayFontSize.body, ClayFontWeight.semiBold),
      labelMedium: style(ClayFontSize.caption, ClayFontWeight.medium),
      labelSmall: style(
        ClayFontSize.caption,
        ClayFontWeight.medium,
        color: p.textMuted,
      ),
    );
  }

  static TextTheme _textTheme(ClayPalette p) {
    if (p.classic) return _classicTextTheme(p);
    TextStyle style(
      double size,
      double weight, {
      Color? color,
      double height = 1.5,
    }) => textStyle(
      color: color ?? p.text,
      size: size,
      weight: weight,
      height: height,
    );
    return TextTheme(
      displaySmall: style(
        ClayFontSize.display,
        ClayFontWeight.semiBold,
        height: 1.3,
      ),
      headlineMedium: style(
        ClayFontSize.headline,
        ClayFontWeight.semiBold,
        height: 1.35,
      ),
      headlineSmall: style(
        ClayFontSize.headline,
        ClayFontWeight.semiBold,
        height: 1.35,
      ),
      titleLarge: style(ClayFontSize.title, ClayFontWeight.semiBold),
      titleMedium: style(ClayFontSize.bodyLarge, ClayFontWeight.semiBold),
      titleSmall: style(ClayFontSize.body, ClayFontWeight.semiBold),
      bodyLarge: style(ClayFontSize.bodyLarge, ClayFontWeight.regular),
      bodyMedium: style(ClayFontSize.body, ClayFontWeight.regular),
      bodySmall: style(
        ClayFontSize.caption,
        ClayFontWeight.regular,
        color: p.textMuted,
      ),
      labelLarge: style(ClayFontSize.body, ClayFontWeight.semiBold),
      labelMedium: style(ClayFontSize.caption, ClayFontWeight.semiBold),
      labelSmall: style(
        ClayFontSize.caption,
        ClayFontWeight.regular,
        color: p.textMuted,
      ),
    );
  }

  /// يبني الثيم الكامل: الخط والألوان هنا، والاتجاه في [ClayApp].
  static ThemeData build(AppIdentity app, Brightness brightness) =>
      _build(app, ClayPalette.of(app, brightness));

  /// ثيم ما يُرسم فوق حبر التطبيق (القائمة الجانبية و[ClayPanel] وشاشة الدخول) داخل ثيم بالوضع [brightness].
  static ThemeData onInk(AppIdentity app, Brightness brightness) =>
      _build(app, ClayPalette.onInk(app, brightness));

  /// ثيم الشكل المعروف: ألوانه وخطه فوق ثيم Material، بلا أبعاد خاصة لعناصره.
  static ThemeData _buildClassic(AppIdentity app, ClayPalette p) {
    final text = _textTheme(p);
    return ThemeData(
      useMaterial3: true,
      brightness: p.brightness,
      colorScheme: ColorScheme(
        brightness: p.brightness,
        primary: p.accent,
        onPrimary: p.onAccent,
        secondary: p.accent,
        onSecondary: p.onAccent,
        error: p.status.danger,
        onError: p.onAccent,
        surface: p.surface,
        onSurface: p.text,
        outline: p.outline,
        surfaceContainerHighest: p.surfacePressed,
        onSurfaceVariant: p.textMuted,
      ),
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      textTheme: text,
      primaryTextTheme: text,
      fontFamily: clayFontFamily,
      package: clayFontPackage,
      fontFamilyFallback: const ['Roboto'],
      dividerColor: p.outline,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: p.isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
      extensions: [ClayTheme(app: app, palette: p)],
    );
  }

  static ThemeData _build(AppIdentity app, ClayPalette p) {
    if (p.classic) return _buildClassic(app, p);
    final brightness = p.brightness;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: p.accent,
      onSecondary: p.onAccent,
      error: p.status.danger,
      onError: p.onAccent,
      surface: p.surface,
      onSurface: p.text,
      outline: p.outlineStrong,
      outlineVariant: p.outline,
      primaryContainer: p.soft(p.accent),
      onPrimaryContainer: p.accent,
      secondaryContainer: p.soft(p.accent),
      onSecondaryContainer: p.accent,
      surfaceTint: Colors.transparent,
      surfaceContainerHighest: p.surfacePressed,
      onSurfaceVariant: p.textMuted,
    );
    final text = _textTheme(p);
    // عناصر Material المستعملة مباشرة في بعض الشاشات تأخذ أبعاد مكوّنات النظام وألوانها، فلا تظهر لغة ثانية.
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ClayRadius.md),
    );
    final buttonStyle = ButtonStyle(
      shape: WidgetStatePropertyAll(shape),
      textStyle: WidgetStatePropertyAll(text.labelLarge),
      minimumSize: const WidgetStatePropertyAll(
        Size(ClaySpacing.minTouchTarget, ClaySpacing.minTouchTarget),
      ),
      elevation: const WidgetStatePropertyAll(0),
    );
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(ClayRadius.md),
          borderSide: BorderSide(color: color, width: width),
        );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      textTheme: text,
      primaryTextTheme: text,
      fontFamily: clayFontFamily,
      package: clayFontPackage,
      fontFamilyFallback: const ['Roboto'],
      dividerColor: p.outline,
      splashFactory: NoSplash.splashFactory,
      highlightColor: p.accent.withValues(alpha: 0.10),
      hoverColor: p.accent.withValues(alpha: 0.06),
      focusColor: p.accent.withValues(alpha: 0.16),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
      dividerTheme: DividerThemeData(color: p.outline, thickness: 1, space: 1),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle.copyWith(
          backgroundColor: WidgetStatePropertyAll(p.surface),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? p.textMuted : p.text,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? p.outline
                  : p.outlineStrong,
            ),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ClayRadius.lg),
          side: BorderSide(color: p.outline),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: p.surface,
        hintStyle: text.bodyLarge!.copyWith(color: p.textMuted),
        labelStyle: text.bodyLarge!.copyWith(color: p.textMuted),
        floatingLabelStyle: text.labelMedium!.copyWith(color: p.text),
        prefixIconColor: p.textMuted,
        suffixIconColor: p.textMuted,
        contentPadding: const EdgeInsets.all(ClaySpacing.md),
        border: field(p.outlineStrong),
        enabledBorder: field(p.outlineStrong),
        focusedBorder: field(p.accent, 2),
        disabledBorder: field(p.outline),
        errorBorder: field(p.status.danger),
        focusedErrorBorder: field(p.status.danger, 2),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: p.text,
        unselectedLabelColor: p.textMuted,
        labelStyle: text.titleSmall,
        unselectedLabelStyle: text.bodyMedium,
        labelPadding: const EdgeInsets.symmetric(horizontal: ClaySpacing.sm),
        indicatorSize: TabBarIndicatorSize.label,
        indicatorColor: p.marker,
        dividerColor: p.outline,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.soft(p.accent),
        surfaceTintColor: Colors.transparent,
        labelStyle: text.labelLarge,
        side: BorderSide(color: p.outlineStrong),
        shape: shape,
        showCheckmark: true,
        checkmarkColor: p.accent,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(style: buttonStyle),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: p.shadow,
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ClayRadius.xl),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accent,
        linearTrackColor: p.surfacePressed,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.isDark ? p.surfacePressed : p.panel,
        contentTextStyle: text.bodyMedium!.copyWith(
          color: p.isDark ? p.text : p.onPanel,
        ),
        actionTextColor: p.isDark ? p.accent : p.onPanel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ClayRadius.md),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: p.shadow,
        elevation: 6,
        textStyle: text.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ClayRadius.md),
          side: BorderSide(color: p.outline),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.isDark ? p.surfacePressed : p.panel,
          borderRadius: BorderRadius.circular(ClayRadius.sm),
        ),
        textStyle: text.labelMedium!.copyWith(
          color: p.isDark ? p.text : p.onPanel,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.sm,
          vertical: ClaySpacing.xs,
        ),
      ),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values)
            platform: const _QuickFadeTransitions(),
        },
      ),
      extensions: [ClayTheme(app: app, palette: p)],
    );
  }
}

/// جذر التطبيق: عربي (الجزائر)، من اليمين إلى اليسار، بثيم التطبيق الفاتح
/// أو الداكن حسب نظام الجهاز.
class ClayApp extends StatelessWidget {
  const ClayApp({
    required this.app,
    this.home,
    this.routerConfig,
    this.themeMode = ThemeMode.system,
    this.title,
    this.overlay,
    this.footer,
    super.key,
  }) : assert(
         (home != null) != (routerConfig != null),
         'حدّد home أو routerConfig واحداً منهما',
       );

  final AppIdentity app;
  final Widget? home;
  final RouterConfig<Object>? routerConfig;
  final ThemeMode themeMode;
  final String? title;

  /// طبقة فوق كل الصفحات والنوافذ (بطاقة التحديث)؛ لا تمنع اللمس خارج ما ترسمه.
  final Widget? overlay;

  /// شريط تحت كل الصفحات يأخذ مكانه منها فلا يغطي أزرارها (بطاقة تثبيت نسخة
  /// الويب). يُرسم بلا ارتفاع حين لا يكون فيه شيء.
  final Widget? footer;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppLook>(
    valueListenable: AppLook.notifier,
    builder: (context, _, _) => _app(),
  );

  Widget _app() {
    final common = (
      title: title ?? app.displayName,
      theme: ClayThemeData.light(app),
      darkTheme: ClayThemeData.dark(app),
      themeMode: themeMode,
      locale: AppLanguage.current.locale,
    );
    final top = overlay;
    final bottom = footer;
    Widget rtl(BuildContext context, Widget? child) {
      var body = child!;
      if (bottom != null) {
        body = Column(
          children: [
            Expanded(child: body),
            bottom,
          ],
        );
      }
      if (top != null) {
        body = Stack(fit: StackFit.expand, children: [body, top]);
      }
      return Directionality(
        textDirection: AppLanguage.current.direction,
        child: body,
      );
    }

    if (routerConfig != null) {
      return MaterialApp.router(
        title: common.title,
        theme: common.theme,
        darkTheme: common.darkTheme,
        themeMode: common.themeMode,
        locale: common.locale,
        supportedLocales: [for (final l in AppLanguage.values) l.locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: rtl,
        routerConfig: routerConfig,
        debugShowCheckedModeBanner: false,
      );
    }
    return MaterialApp(
      title: common.title,
      theme: common.theme,
      darkTheme: common.darkTheme,
      themeMode: common.themeMode,
      locale: common.locale,
      supportedLocales: [for (final l in AppLanguage.values) l.locale],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: rtl,
      home: home,
      debugShowCheckedModeBanner: false,
    );
  }
}

/// انتقال بين الصفحات: تلاشٍ قصير بلا تحريك، ولا شيء لمن اختار «تقليل الحركة».
class _QuickFadeTransitions extends PageTransitionsBuilder {
  const _QuickFadeTransitions();

  @override
  Duration get transitionDuration => ClayDuration.normal;

  @override
  Duration get reverseTransitionDuration => ClayDuration.fast;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => MediaQuery.disableAnimationsOf(context)
      ? child
      : FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
}
