import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:school_core/school_core.dart';

List<String> numbers(String text) => [
  for (final p in PdfText.parts(text))
    if (p.number) p.text,
];

void main() {
  const nb = '\u{00A0}';

  group('PdfText: كل عدد كتلة واحدة من اليسار إلى اليمين في ملفات PDF', () {
    test('المبالغ والجمل', () {
      expect(numbers(Money.format(1600)), ['1${nb}600']);
      expect(numbers('وللأستاذ ${Money.format(2240)} معلّقة'), ['2${nb}240']);
      expect(numbers(Money.format(1234567)), ['1${nb}234${nb}567']);
      // السالب: الإشارة داخل الكتلة، وعلامة الاتجاه تُحذف (لا يحويها الخط فتظهر مربعاً).
      expect(numbers(Money.format(-1600)), ['-1${nb}600']);
      expect(
        PdfText.parts(Money.format(-1600)).map((p) => p.text).join(),
        '-1${nb}600 دج',
      );
    });

    test('التواريخ والأوقات والنسب والحضور والهاتف', () {
      expect(numbers('الحصة 18/11 الساعة 10:30'), ['18/11', '10:30']);
      expect(numbers('حضر 1/4 بنسبة 50%'), ['1/4', '50%']);
      expect(numbers('2026-11-30'), ['2026-11-30']);
      expect(numbers('الهاتف 0550 12 34 56'), ['0550 12 34 56']);
      expect(numbers('0 و5 و280'), ['0', '5', '280']);
    });

    test('الرموز والمعرّفات اللاتينية لا تُقطع', () {
      expect(numbers('الرمز S-SAMIR00001'), isEmpty);
      expect(numbers('R-2026-00042'), isEmpty);
    });

    test('نص بلا أعداد يبقى كما هو', () {
      expect(PdfText.parts('حاضر'), [(text: 'حاضر', number: false)]);
    });

    test('ملف PDF صالح بالأعداد في سطر عربي', () async {
      final font = pw.Font.ttf(
        ByteData.sublistView(
          File('../ui/assets/fonts/Cairo.ttf').readAsBytesSync(),
        ),
      );
      final doc = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          textDirection: pw.TextDirection.rtl,
          build: (_) => pw.Column(
            children: [
              for (final v in [0, 5, 280, 1600, 12500, 1234567, -1600])
                PdfText.of('المبلغ ${Money.format(v)} الآن'),
            ],
          ),
        ),
      );
      final bytes = Uint8List.fromList(await doc.save());
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    });
  });
}
