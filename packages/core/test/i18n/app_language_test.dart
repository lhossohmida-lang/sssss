import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/src/i18n/fr_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => AppLanguage.current = AppLanguage.ar);

  test('العربية افتراضياً: النص يبقى كما هو', () {
    expect(AppLanguage.current, AppLanguage.ar);
    expect(tr('التلاميذ'), 'التلاميذ');
    expect(tr('يوم {0}', [3]), 'يوم 3');
    expect(AppLanguage.ar.direction, TextDirection.rtl);
  });

  test('الفرنسية: ترجمة واتجاه من اليسار وملء المتغيرات', () {
    AppLanguage.current = AppLanguage.fr;
    expect(tr('التلاميذ'), 'Élèves');
    expect(tr('يوم {0}', [3]), 'Jour 3');
    expect(tr('نص غير مترجم'), 'نص غير مترجم');
    expect(AppLanguage.fr.direction, TextDirection.ltr);
    expect(trWeekday(DateTime.sunday), 'Dimanche');
  });

  test('كل ترجمة تحفظ متغيرات نصها العربي', () {
    final placeholder = RegExp(r'\{\d+\}');
    for (final entry in frenchStrings.entries) {
      final ar = placeholder.allMatches(entry.key).map((m) => m[0]).toSet();
      final fr = placeholder.allMatches(entry.value).map((m) => m[0]).toSet();
      expect(fr, ar, reason: entry.key);
    }
  });

  test('كل رسالة غلط في الدخول والاستعادة مترجمة', () {
    AppLanguage.current = AppLanguage.fr;
    for (final message in [
      for (final f in AuthFailure.values) f.message,
      for (final f in DirectoryFailure.values) f.message,
      for (final r in RecoveryResult.values) r.message,
    ]) {
      expect(frenchStrings, contains(message));
    }
    expect(
      const AuthFailureException(AuthFailure.invalidCredentials).message,
      'Nom ou mot de passe incorrect',
    );
    for (final password in ['', ' 12345678', '1234', '12345678']) {
      expect(
        LoginCredentials.passwordProblem(password),
        isNot(matches(RegExp('[ء-ي]'))),
      );
    }
  });

  test('اللغة تُحفظ وتُقرأ', () async {
    SharedPreferences.setMockInitialValues({});
    await AppLanguage.save(AppLanguage.fr);
    AppLanguage.current = AppLanguage.ar;
    await AppLanguage.load();
    expect(AppLanguage.current, AppLanguage.fr);
  });
}
