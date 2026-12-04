import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_text.dart';

/// ورقة A4 بأسماء الدخول وكلمات السر الجديدة، تُطبع وتُوزَّع (R28). تُبنى في الذاكرة ولا تُحفظ.
abstract final class LoginListPdf {
  static Future<Uint8List> build({
    required String schoolName,
    required List<({String name, String password})> logins,
    required Uint8List fontData,
  }) async {
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        build: (context) => [
          PdfText.of(
            '$schoolName · أسماء الدخول وكلمات السر',
            style: const pw.TextStyle(fontSize: 15),
          ),
          pw.SizedBox(height: 10),
          for (final login in logins)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 8),
              decoration: const pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(width: 0.5)),
              ),
              child: pw.Row(
                children: [
                  pw.Expanded(child: PdfText.of(login.name)),
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: PdfText.of(login.password),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    return doc.save();
  }
}
