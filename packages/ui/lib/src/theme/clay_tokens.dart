import 'package:flutter/widgets.dart';

// اسم «Clay» في الرموز والمكوّنات اسم تاريخي من الشكل الأول؛ الشكل الحالي سطوح مسطّحة بحدود رقيقة.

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

/// أنصاف أقطار الزوايا: كلما كبر العنصر كبرت زاويته، ولا شيء بشكل حبّة إلا العدّادات والمؤشرات.
abstract final class ClayRadius {
  /// الشارات والخانات الصغيرة.
  static const double sm = 6;

  /// الأزرار والحقول والصفوف.
  static const double md = 10;

  /// البطاقات والجداول.
  static const double lg = 14;

  /// النوافذ والأوراق السفلية.
  static const double xl = 18;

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
  static const double display = 30;
}

/// أوزان الخط. الملفان المضمَّنان: عادي (400) ونصف عريض (600)، وما فوقه يأخذ نصف العريض.
abstract final class ClayFontWeight {
  static const double regular = 400;
  static const double semiBold = 600;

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

/// اسم عائلة خط الواجهة المضمَّن في الحزمة. فيه الحروف المستعملة في الجزائر (ڨ پ ڤ) والفرنسية كاملة، وأرقامه
/// متساوية العرض فتصطف في الجداول.
const String clayFontFamily = 'IBMPlexSansArabic';

/// اسم الحزمة التي تضم الخط، ليجده أي تطبيق يستعمل `school_ui`.
const String clayFontPackage = 'school_ui';
