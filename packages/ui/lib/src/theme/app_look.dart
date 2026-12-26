import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// شكل التطبيق على هذا الجهاز. الأول لكل الناس هو الشكل المعروف ([classic])، والجديد باختيارهم من زر أعلى الرئيسية.
///
/// الشكل يبدّل الألوان والخط والظلال وترتيب شاشات قليلة؛ الميزات والبيانات واحدة في الاثنين.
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
    await _show(values.asNameMap()[p.getString(_prefsKey)] ?? current);
  }

  /// يبدّل الشكل ويحفظه لهذا الجهاز. يفشل إن تعذّر تنزيل خطه (الويب دون إنترنت)، وإن تعذّر الحفظ وحده يتبدّل
  /// الآن ويعود السابق عند الفتح التالي.
  static Future<void> choose(AppLook look) async {
    await _show(look);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, look.name);
    } on Object {
      // كما في الوصف أعلاه.
    }
  }

  static Future<void> _show(AppLook look) async {
    if (look == AppLook.modern) await loadModernFont();
    current = look;
  }

  static Future<void>? _modernFont;

  /// خط الشكل الجديد يُقرأ حين يُختار: الموقع لا ينزّله لمن بقي على الشكل المعروف.
  static Future<void> loadModernFont() => _modernFont ??= () async {
    final loader = FontLoader('packages/school_ui/IBMPlexSansArabic');
    for (final style in const ['Regular', 'SemiBold']) {
      loader.addFont(
        rootBundle.load(
          'packages/school_ui/assets/fonts/IBMPlexSansArabic-$style.ttf',
        ),
      );
    }
    try {
      await loader.load();
    } on Object {
      _modernFont = null; // انقطع الإنترنت (الويب): يُعاد في المرة التالية.
      rethrow;
    }
  }();
}
