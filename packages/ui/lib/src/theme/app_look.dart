import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// شكل التطبيق على هذا الجهاز. الأول لكل الناس هو الشكل المعروف ([classic])، والجديد باختيارهم من زر أعلى الرئيسية.
///
/// الشكل يبدّل الألوان والإضاءة والحدود والزوايا وحدها: كل بطاقة وزر ونص في بلاصته نفسها في الاثنين، وفي الاثنين
/// الميزات والبيانات نفسها. يحرس ذلك `lookDifferences` في كل اختبار شاشة.
enum AppLook {
  classic,
  modern;

  static const String _prefsKey = 'app_look';

  /// الشكل الحالي؛ يستمع إليه جذر التطبيق (`ClayApp`) فيعيد رسمه في الحين دون فقد الصفحة المفتوحة.
  static final ValueNotifier<AppLook> notifier = ValueNotifier(
    // للاختبارات وحدها: تُشغَّل كلها على كل شكل (`--dart-define=APP_LOOK=modern`).
    values.byName(
      const String.fromEnvironment('APP_LOOK', defaultValue: 'classic'),
    ),
  );

  static AppLook get current => notifier.value;

  static set current(AppLook look) => notifier.value = look;

  static bool get isClassic => current == AppLook.classic;

  /// يقرأ الشكل المحفوظ في هذا الجهاز.
  static Future<void> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    current = values.asNameMap()[p.getString(_prefsKey)] ?? current;
  }

  /// يبدّل الشكل ويحفظه لهذا الجهاز. إن تعذّر الحفظ يتبدّل الآن ويعود السابق عند الفتح التالي.
  static Future<void> choose(AppLook look) async {
    current = look;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, look.name);
    } on Object {
      // كما في الوصف أعلاه.
    }
  }
}
