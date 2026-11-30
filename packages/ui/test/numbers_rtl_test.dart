import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

/// موضع كل حرف من [text] على الشاشة (يسار صندوقه) في فقرة عربية.
Future<List<double>> layout(WidgetTester tester, String text) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.rtl,
      child: Center(child: Text(text, key: const Key('t'))),
    ),
  );
  final paragraph = tester.renderObject<RenderParagraph>(
    find.byKey(const Key('t')),
  );
  return [
    for (var i = 0; i < text.length; i++)
      paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          )
          .fold<double>(double.infinity, (m, b) => b.left < m ? b.left : m),
  ];
}

void main() {
  // R21: في سطر عربي يُقرأ كل عدد من اليسار إلى اليمين كما يُكتب: أرقامه متصاعدة المواضع،
  // وإشارة السالب يسار أول رقم.
  for (final value in [0, 5, 280, 1600, 12500, 1234567, -1600]) {
    testWidgets('العدد $value يظهر بترتيبه في جملة عربية', (tester) async {
      final amount = Money.format(value);
      final text = 'وللأستاذ $amount معلّقة';
      final x = await layout(tester, text);
      final start = text.indexOf(amount);
      final digits = [
        for (var i = start; i < start + amount.length; i++)
          if (RegExp('[0-9]').hasMatch(text[i])) x[i],
      ];
      for (var i = 1; i < digits.length; i++) {
        expect(digits[i], greaterThan(digits[i - 1]), reason: amount);
      }
      final minus = text.indexOf('-');
      if (minus >= 0) expect(x[minus], lessThan(digits.first));
    });
  }

  testWidgets('التاريخ والحضور والوقت كتلة واحدة', (tester) async {
    for (final sample in ['18/11', '1/4', '10:30', '50%']) {
      final text = 'الحصة $sample اليوم';
      final x = await layout(tester, text);
      final start = text.indexOf(sample);
      final digits = [
        for (var i = start; i < start + sample.length; i++)
          if (RegExp('[0-9]').hasMatch(text[i])) x[i],
      ];
      for (var i = 1; i < digits.length; i++) {
        expect(digits[i], greaterThan(digits[i - 1]), reason: sample);
      }
    }
  });
}
