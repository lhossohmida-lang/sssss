import 'dart:async';

import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_selection.dart';
import '../theme/clay_tokens.dart';

/// اختيار لغة الواجهة لهذا الجهاز: العربية أو الفرنسية. كل لغة مكتوبة بلغتها،
/// والتغيير يعيد رسم التطبيق كله بنصوصها واتجاهها.
class LanguageChoice extends StatelessWidget {
  const LanguageChoice({this.center = false, super.key});

  /// في وسط الشاشة (شاشات الدخول) بدل بدايتها.
  final bool center;

  @override
  Widget build(BuildContext context) {
    final current = AppLanguage.current;
    return Wrap(
      alignment: center ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: ClaySpacing.sm,
      children: [
        for (final language in AppLanguage.values)
          ClayChip(
            key: ValueKey('language-${language.name}'),
            label: language.nativeName,
            icon: Icons.translate_outlined,
            selected: language == current,
            onTap: language == current
                ? null
                : () => unawaited(_choose(language)),
          ),
      ],
    );
  }

  Future<void> _choose(AppLanguage language) async {
    try {
      await AppLanguage.save(language);
    } on Object {
      // الحفظ تعذّر: تتغيّر الواجهة الآن وتعود العربية عند الفتح التالي.
      AppLanguage.current = language;
    }
  }
}
