import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'layout_pdf.dart';
import 'money.dart';
import 'pdf_text.dart';
import 'print_layout.dart';
import 'teacher_statement.dart';

/// بيانات وصل الاستلام.
class ReceiptData {
  const ReceiptData({
    required this.schoolName,
    required this.receiptNumber,
    required this.dateText,
    required this.studentName,
    required this.description,
    required this.amount,
    required this.receivedByName,
    this.schoolAddress = '',
    this.schoolPhone = '',
    this.remaining,
    this.note = '',
    this.startDate,
    this.logo,
    this.labels = ReceiptLabels.student,
  }) : statement = null;

  /// وصل دفع للأستاذ عن فوج (R12): المدرسة تدفع، والأستاذ يوقّع.
  const ReceiptData.teacher({
    required this.schoolName,
    required this.receiptNumber,
    required this.dateText,
    required String teacherName,
    required this.description,
    required this.amount,
    required int remainingAfter,
    required String paidByName,
    this.schoolAddress = '',
    this.schoolPhone = '',
    this.note = '',
    this.logo,
    this.statement,
  }) : startDate = null,
       studentName = teacherName,
       remaining = remainingAfter,
       receivedByName = paidByName,
       labels = ReceiptLabels.teacher;

  final String schoolName;
  final String schoolAddress;
  final String schoolPhone;

  /// رقم الوصل مثل `ABC-000123`.
  final String receiptNumber;

  /// التاريخ والوقت بنص جاهز للعرض.
  final String dateText;
  final String studentName;

  /// ما دُفع عنه (شهر، نقل، حقوق تسجيل) بتفصيله.
  final String description;
  final int amount;

  /// الباقي من هذا البند بعد الدفعة، و`null` إن لم يُعرض.
  final int? remaining;
  final String receivedByName;
  final String note;

  /// تاريخ أول حصة تغطيها الدفعة (R24).
  final String? startDate;
  final Uint8List? logo;

  /// عناوين الوصل (استلام من وليّ أو دفع لأستاذ).
  final ReceiptLabels labels;

  /// تفصيل دفعة الأستاذ (R22): ما دفعه كل تلميذ عن الأشهر المغطاة، ونصيب المدير.
  final TeacherStatement? statement;
}

/// عناوين الوصل.
class ReceiptLabels {
  const ReceiptLabels({
    required this.title,
    required this.party,
    required this.amount,
    required this.remaining,
    required this.settled,
    required this.signer,
    required this.signature,
  });

  static const ReceiptLabels student = ReceiptLabels(
    title: 'وصل استلام',
    party: 'استلمنا من وليّ التلميذ',
    amount: 'المبلغ المستلَم',
    remaining: 'الباقي من هذا البند',
    settled: 'مسدَّد بالكامل',
    signer: 'المستلِم',
    signature: 'التوقيع والختم',
  );

  static const ReceiptLabels teacher = ReceiptLabels(
    title: 'وصل دفع للأستاذ',
    party: 'دفعنا للأستاذ',
    amount: 'المبلغ المدفوع',
    remaining: 'الباقي له بعد هذه الدفعة',
    settled: 'لا شيء: استوفى حقه',
    signer: 'دفعه',
    signature: 'توقيع الأستاذ بالاستلام',
  );

  final String title;
  final String party;
  final String amount;
  final String remaining;
  final String settled;
  final String signer;
  final String signature;
}

/// وصل الاستلام PDF بمقاس A5 عمودياً، بالعربية من اليمين إلى اليسار، جاهز
/// للطباعة والمشاركة (الإجابة 59).
abstract final class ReceiptPdf {
  /// المقاس A5 (148×210 مم) بهوامش 12 مم.
  static const PdfPageFormat format = PdfPageFormat(
    148 * PdfPageFormat.mm,
    210 * PdfPageFormat.mm,
    marginAll: 12 * PdfPageFormat.mm,
  );

  /// يبني ملف PDF لوصل واحد. [fontData] خط Cairo يشكّل الحروف العربية.
  static Future<Uint8List> build(
    ReceiptData data, {
    required Uint8List fontData,
    PrintLayout? layout,
  }) async {
    return buildAll([data], fontData: fontData, layout: layout);
  }

  /// قيم الوصل لتصميم مخصص ([PrintLayout]) بمفاتيح [PrintLayout.fieldsOf].
  static LayoutValues layoutValues(ReceiptData data) {
    final statement = data.statement;
    return LayoutValues(
      values: {
        'school': data.schoolName,
        'address': data.schoolAddress,
        'phone': data.schoolPhone,
        'title': data.labels.title,
        'number': data.receiptNumber,
        'date': data.dateText,
        'party': data.studentName,
        'description': data.description,
        'start': data.startDate ?? '',
        'months': statement != null && statement.cycles.isNotEmpty
            ? _months(statement)
            : '',
        'note': data.note,
        'amount': Money.format(data.amount),
        'remaining': data.remaining == null
            ? ''
            : data.remaining == 0
            ? data.labels.settled
            : Money.format(data.remaining!),
        'signer': data.receivedByName,
        'signature': data.labels.signature,
      },
      logo: data.logo,
      qr: data.receiptNumber,
    );
  }

  /// عدة وصولات في ملف واحد، صفحة لكل وصل (دفع حصة الحاضرين مثلاً). [layout] تصميم المدرسة
  /// (مقاسه وعناصره)، و`null` للشكل الأصلي.
  static Future<Uint8List> buildAll(
    List<ReceiptData> receipts, {
    required Uint8List fontData,
    PrintLayout? layout,
  }) async {
    if (receipts.isEmpty) throw ArgumentError('لا وصولات');
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final theme = pw.ThemeData.withFont(base: font, bold: font);
    final doc = pw.Document(
      title: receipts.length == 1
          ? 'وصل ${receipts.single.receiptNumber}'
          : 'وصولات (${receipts.length})',
      author: receipts.first.schoolName,
      theme: theme,
    );
    final statementFormat = layout == null
        ? format
        : LayoutPdf.format(layout).copyWith(
            marginLeft: 8 * PdfPageFormat.mm,
            marginRight: 8 * PdfPageFormat.mm,
            marginTop: 8 * PdfPageFormat.mm,
            marginBottom: 8 * PdfPageFormat.mm,
          );
    for (final data in receipts) {
      doc.addPage(
        layout == null
            ? pw.Page(
                pageFormat: format,
                textDirection: pw.TextDirection.rtl,
                build: (context) => _page(data),
              )
            : LayoutPdf.page(layout, layoutValues(data)),
      );
      final statement = data.statement;
      if (statement != null && statement.students.isNotEmpty) {
        doc.addPage(
          pw.MultiPage(
            pageFormat: statementFormat,
            textDirection: pw.TextDirection.rtl,
            build: (context) => _statementPage(data, statement),
          ),
        );
      }
    }
    return doc.save();
  }

  static final PdfColor _ink = PdfColor.fromHex('#1E2433');
  static final PdfColor _accent = PdfColor.fromHex('#4F52C9');
  static final PdfColor _muted = PdfColor.fromHex('#5A6378');
  static final PdfColor _line = PdfColor.fromHex('#C9CEDB');

  static pw.Widget _page(ReceiptData data) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _header(data),
        pw.SizedBox(height: 14),
        pw.Row(
          children: [
            pw.Expanded(
              child: PdfText.of(
                data.labels.title,
                style: pw.TextStyle(
                  color: _accent,
                  fontSize: 20,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: PdfText.of(
                data.receiptNumber,
                style: pw.TextStyle(
                  color: _ink,
                  fontSize: 16,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Directionality(
          textDirection: pw.TextDirection.ltr,
          child: pw.Align(
            alignment: pw.Alignment.centerRight,
            child: PdfText.of(
              data.dateText,
              style: pw.TextStyle(color: _muted, fontSize: 10),
            ),
          ),
        ),
        pw.SizedBox(height: 14),
        _row(data.labels.party, data.studentName),
        _row('عن', data.description),
        if (data.startDate != null) _row('يبدأ الدفع من', data.startDate!),
        if (data.note.isNotEmpty) _row('ملاحظة', data.note),
        if (data.statement != null && data.statement!.cycles.isNotEmpty) ...[
          _row('يغطي', _months(data.statement!)),
        ],
        pw.SizedBox(height: 14),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: _accent, width: 1.5),
            borderRadius: pw.BorderRadius.circular(8),
          ),
          child: pw.Row(
            children: [
              pw.Expanded(
                child: PdfText.of(
                  data.labels.amount,
                  style: pw.TextStyle(color: _muted, fontSize: 12),
                ),
              ),
              PdfText.of(
                Money.format(data.amount),
                style: pw.TextStyle(
                  color: _ink,
                  fontSize: 22,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        if (data.remaining != null) ...[
          pw.SizedBox(height: 8),
          _row(
            data.labels.remaining,
            data.remaining == 0
                ? data.labels.settled
                : Money.format(data.remaining!),
          ),
        ],
        pw.Spacer(),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  PdfText.of(
                    data.labels.signer,
                    style: pw.TextStyle(color: _muted, fontSize: 10),
                  ),
                  PdfText.of(
                    data.receivedByName,
                    style: pw.TextStyle(
                      color: _ink,
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 26),
                  pw.Container(width: 120, height: 0.8, color: _line),
                  pw.SizedBox(height: 3),
                  PdfText.of(
                    data.labels.signature,
                    style: pw.TextStyle(color: _muted, fontSize: 9),
                  ),
                ],
              ),
            ),
            pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(
                errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium,
              ),
              data: data.receiptNumber,
              width: 24 * PdfPageFormat.mm,
              height: 24 * PdfPageFormat.mm,
              drawText: false,
            ),
          ],
        ),
      ],
    );
  }

  /// صفحات «حق الأستاذ عن كل تلميذ» بعد وصل الأستاذ (R22): لا ما دفعه التلميذ ولا ما أخذه المدير (10.68).
  static List<pw.Widget> _statementPage(
    ReceiptData data,
    TeacherStatement statement,
  ) {
    pw.Widget line(String name, int amount, {bool bold = false}) =>
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 4),
          decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _line, width: 0.5)),
          ),
          child: pw.Row(
            children: [
              pw.Expanded(
                child: PdfText.of(
                  name,
                  style: pw.TextStyle(
                    color: _ink,
                    fontSize: 11,
                    fontWeight: bold ? pw.FontWeight.bold : null,
                  ),
                ),
              ),
              PdfText.of(
                Money.format(amount),
                style: pw.TextStyle(
                  color: _ink,
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        );
    // فوج «بالساعة»: الأسطر حصص بتاريخها ومدتها لا تلاميذ.
    final bySession = statement.students.every(
      (s) => s.name.startsWith('حصة '),
    );
    return [
      PdfText.of(
        '${bySession ? 'حق الأستاذ عن كل حصة' : 'حق الأستاذ عن كل تلميذ'} · وصل ${data.receiptNumber}',
        style: pw.TextStyle(
          color: _accent,
          fontSize: 14,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      PdfText.of(
        _months(statement),
        style: pw.TextStyle(color: _muted, fontSize: 10),
      ),
      pw.SizedBox(height: 8),
      for (final student in statement.students)
        line(student.name, student.amount),
      pw.SizedBox(height: 6),
      line(
        'حق الأستاذ عن هذه الأشهر (${statement.students.length} ${bySession ? 'حصة' : 'تلميذاً'})',
        statement.teacher,
        bold: true,
      ),
    ];
  }

  static String _months(TeacherStatement statement) =>
      statement.cycles.length == 1
      ? 'الشهر (الدورة) ${statement.cycles.single}'
      : 'الأشهر (الدورات) ${statement.cycles.join('، ')}';

  static pw.Widget _header(ReceiptData data) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 10),
      decoration: pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: _accent, width: 1.5)),
      ),
      child: pw.Row(
        children: [
          if (data.logo != null) ...[
            pw.Image(
              pw.MemoryImage(data.logo!),
              width: 16 * PdfPageFormat.mm,
              height: 16 * PdfPageFormat.mm,
              fit: pw.BoxFit.contain,
            ),
            pw.SizedBox(width: 10),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                PdfText.of(
                  data.schoolName,
                  maxLines: 2,
                  style: pw.TextStyle(
                    color: _ink,
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                if (data.schoolAddress.isNotEmpty)
                  PdfText.of(
                    data.schoolAddress,
                    maxLines: 2,
                    style: pw.TextStyle(color: _muted, fontSize: 9),
                  ),
                if (data.schoolPhone.isNotEmpty)
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: PdfText.of(
                      data.schoolPhone,
                      style: pw.TextStyle(color: _muted, fontSize: 9),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _row(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 105,
            child: PdfText.of(
              label,
              style: pw.TextStyle(color: _muted, fontSize: 11),
            ),
          ),
          pw.Expanded(
            child: PdfText.of(
              value,
              style: pw.TextStyle(
                color: _ink,
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
