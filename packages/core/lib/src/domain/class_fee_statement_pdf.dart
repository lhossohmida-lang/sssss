import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_text.dart';

/// سطر فترة رسوم في كشف الحساب.
typedef ClassFeeStatementPeriod = ({
  String fromDate,
  String toDate,
  int amount,
  String discount,
  int due,
  int paid,
});

/// سطر دفعة في كشف الحساب.
typedef ClassFeeStatementPayment = ({
  String receiptNumber,
  String dateText,
  String period,
  int amount,
});

/// كشف حساب تلميذ في رسوم قسمه: كل فتراته ودفعاته وما بقي عليه (§4.12).
/// يُبنى في الذاكرة ويُعرض للطباعة ولا يُحفظ.
abstract final class ClassFeeStatementPdf {
  static Future<Uint8List> build({
    required String schoolName,
    required String studentName,
    required String className,
    required String dateText,
    required List<ClassFeeStatementPeriod> periods,
    required List<ClassFeeStatementPayment> payments,
    required Uint8List fontData,
  }) async {
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    final due = periods.fold<int>(0, (sum, p) => sum + p.due);
    final paid = periods.fold<int>(0, (sum, p) => sum + p.paid);
    final remaining = due - paid > 0 ? due - paid : 0;
    const small = pw.TextStyle(fontSize: 10);

    pw.Widget row(List<String> cells, {bool header = false}) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 5),
      decoration: pw.BoxDecoration(
        color: header ? PdfColors.grey200 : null,
        border: const pw.Border(bottom: pw.BorderSide(width: 0.5)),
      ),
      child: pw.Row(
        children: [
          for (final cell in cells)
            pw.Expanded(child: PdfText.of(cell, style: small)),
        ],
      ),
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        build: (context) => [
          PdfText.of(schoolName, style: const pw.TextStyle(fontSize: 16)),
          pw.SizedBox(height: 4),
          PdfText.of(
            'كشف حساب رسوم القسم · $dateText',
            style: const pw.TextStyle(fontSize: 13),
          ),
          pw.SizedBox(height: 4),
          PdfText.of('التلميذ: $studentName · القسم: $className'),
          pw.SizedBox(height: 12),
          PdfText.of('الفترات', style: const pw.TextStyle(fontSize: 12)),
          row(const [
            'من',
            'إلى',
            'المبلغ',
            'التخفيض',
            'المطلوب',
            'المدفوع',
            'الباقي',
          ], header: true),
          for (final p in periods)
            row([
              p.fromDate,
              p.toDate,
              '${p.amount}',
              p.discount.isEmpty ? '-' : p.discount,
              '${p.due}',
              '${p.paid}',
              '${p.due - p.paid > 0 ? p.due - p.paid : 0}',
            ]),
          pw.SizedBox(height: 12),
          PdfText.of('الدفعات', style: const pw.TextStyle(fontSize: 12)),
          row(const ['رقم الوصل', 'التاريخ', 'الفترة', 'المبلغ'], header: true),
          if (payments.isEmpty) row(const ['لا دفعات بعد']),
          for (final p in payments)
            row([p.receiptNumber, p.dateText, p.period, '${p.amount} دج']),
          pw.SizedBox(height: 14),
          PdfText.of(
            'المطلوب: $due دج · المدفوع: $paid دج · الباقي: $remaining دج',
            style: const pw.TextStyle(fontSize: 13),
          ),
        ],
      ),
    );
    return doc.save();
  }
}
