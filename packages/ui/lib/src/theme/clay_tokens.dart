import 'package:flutter/widgets.dart';

import 'app_look.dart';

// كل رمز يختلف بين الشكلين ([AppLook]) يُقرأ من هنا، فلا تعرف الشاشات أيّ شكل مختار.

/// المسافات بالبكسل المنطقي (شبكة 4).
abstract final class ClaySpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double huge = 48;

  /// هامش الشاشة الجانبي على الهاتف.
  static const double screenPadding = 16;

  /// أصغر مساحة لمس مريحة (إرشادات Material و Apple).
  static const double minTouchTarget = 48;
}

/// أنصاف أقطار الزوايا: كلما كبر العنصر كبرت زاويته.
abstract final class ClayRadius {
  /// الشارات والخانات الصغيرة.
  static double get sm => AppLook.isClassic ? 12 : 6;

  /// الأزرار والحقول والصفوف.
  static double get md => AppLook.isClassic ? 18 : 10;

  /// البطاقات والجداول.
  static double get lg => AppLook.isClassic ? 24 : 14;

  /// النوافذ والأوراق السفلية.
  static double get xl => AppLook.isClassic ? 32 : 18;

  /// العدّادات والمؤشرات المستديرة.
  static const double pill = 999;
}

/// أحجام الخط. كل الأرقام لاتينية (المواصفات 71).
abstract final class ClayFontSize {
  static const double caption = 12;
  static const double body = 14;
  static const double bodyLarge = 16;
  static const double title = 18;
  static const double headline = 22;
  static double get display => AppLook.isClassic ? 28 : 30;
}

/// أوزان الخط. Cairo متغيّر المحور `wght` فيُحدَّد الوزن بدقة؛ وIBM Plex بملفين: عادي (400) ونصف عريض (600).
abstract final class ClayFontWeight {
  static const double regular = 400;
  static const double medium = 500;
  static const double semiBold = 600;
  static const double bold = 700;

  /// الوزن كقيمة [FontWeight].
  static FontWeight asFontWeight(double weight) =>
      FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)];
}

/// مدد الحركة: قصيرة، وجواب على فعل المستخدم لا زينة.
abstract final class ClayDuration {
  static const Duration press = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 200);

  /// [duration]، أو صفر لمن اختار «تقليل الحركة» في جهازه.
  static Duration of(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}

/// عائلة خط الواجهة المضمَّنة في الحزمة. في الاثنين الحروف المستعملة في الجزائر (ڨ پ ڤ) والفرنسية كاملة.
String get clayFontFamily => AppLook.isClassic ? 'Cairo' : 'IBMPlexSansArabic';

/// اسم الحزمة التي تضم الخط، ليجده أي تطبيق يستعمل `school_ui`.
const String clayFontPackage = 'school_ui';
