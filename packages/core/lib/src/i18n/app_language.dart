import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/date_key.dart';
import '../domain/group_service.dart';
import 'fr_strings.dart';

/// لغة واجهة التطبيق. العربية هي الأصل: كل نص مكتوب بالعربية في الشيفرة، وتمرّ
/// النصوص الظاهرة عبر [tr] فتُعرض بالفرنسية متى اختيرت.
enum AppLanguage {
  ar(Locale('ar', 'DZ'), TextDirection.rtl, 'العربية'),
  fr(Locale('fr', 'DZ'), TextDirection.ltr, 'Français');

  const AppLanguage(this.locale, this.direction, this.nativeName);

  final Locale locale;
  final TextDirection direction;

  /// اسم اللغة بلغتها، فيبقى كما هو أياً كانت لغة الواجهة.
  final String nativeName;

  static const String _prefsKey = 'app_language';

  /// اللغة الحالية للواجهة ومن يستمع لتغييرها (يُعاد بناء التطبيق كله عند
  /// التغيير). تُقرأ عند التشغيل بـ [load] وتُغيَّر بـ [save].
  static final ValueNotifier<AppLanguage> notifier = ValueNotifier(
    AppLanguage.ar,
  );

  static AppLanguage get current => notifier.value;

  static set current(AppLanguage language) => notifier.value = language;

  /// يقرأ اللغة المحفوظة في هذا الجهاز (العربية إن لم تُختر لغة).
  static Future<AppLanguage> load([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    current =
        AppLanguage.values.asNameMap()[p.getString(_prefsKey)] ??
        AppLanguage.ar;
    return current;
  }

  /// يحفظ اللغة لهذا الجهاز ويجعلها الحالية.
  static Future<void> save(
    AppLanguage language, [
    SharedPreferences? prefs,
  ]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(_prefsKey, language.name);
    current = language;
  }
}

/// يعيد [text] (نصاً عربياً) بلغة الواجهة الحالية.
///
/// [text] قد يحمل مواضع `{0}` و`{1}`… تُستبدل بـ [args] بالترتيب، و`{{` و`}}`
/// تُكتبان قوساً واحداً. النص الذي لا ترجمة له يُعرض كما هو، فيصح تمرير نص
/// مُترجم أو اسم كتبه المستخدم.
String tr(String text, [List<Object?> args = const []]) {
  final template = AppLanguage.current == AppLanguage.fr
      ? (frenchStrings[text] ?? text)
      : text;
  if (args.isEmpty && !template.contains('{')) return template;
  return _format(template, args);
}

String _format(String template, List<Object?> args) {
  final out = StringBuffer();
  for (var i = 0; i < template.length; i++) {
    final c = template[i];
    if (c == '{' && i + 1 < template.length && template[i + 1] == '{') {
      out.write('{');
      i++;
    } else if (c == '}' && i + 1 < template.length && template[i + 1] == '}') {
      out.write('}');
      i++;
    } else if (c == '{') {
      final end = template.indexOf('}', i);
      final index = end < 0
          ? null
          : int.tryParse(template.substring(i + 1, end));
      if (index != null && index < args.length) {
        out.write(args[index]);
        i = end;
      } else {
        out.write(c);
      }
    } else {
      out.write(c);
    }
  }
  return out.toString();
}

/// اسم اليوم بلغة الواجهة ([weekday] بترقيم `DateTime.weekday`).
String trWeekday(int weekday) => tr(GroupService.weekdayName(weekday));

/// اسم الشهر بلغة الواجهة.
String trMonthName(int month) => tr(DateKey.monthName(month));

/// «نوفمبر 2026» أو «Novembre 2026» من مفتاح الشهر `YYYY-MM`.
String trMonthLabel(String key) {
  if (AppLanguage.current == AppLanguage.ar) return DateKey.monthLabel(key);
  final parts = key.split('-');
  return '${trMonthName(int.parse(parts[1]))} ${parts[0]}';
}

/// مدة بلغة الواجهة: «ساعتان و30 دقيقة» أو «2 h 30 min».
String trDuration(int minutes) {
  if (AppLanguage.current == AppLanguage.ar) {
    return DateKey.durationText(minutes);
  }
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest min';
  return rest == 0 ? '$hours h' : '$hours h ${rest.toString().padLeft(2, '0')}';
}
