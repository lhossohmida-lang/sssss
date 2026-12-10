import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'money.dart';
import 'pdf_text.dart';

/// تلميذ في ورقة الفوج: حالته في كل حصة، وما دفعه، وما يأخذه الأستاذ عنه.
class GroupSheetRow {
  const GroupSheetRow({
    required this.name,
    required this.marks,
    required this.paidSessions,
    required this.present,
    required this.paid,
    required this.teacherAmount,
    this.note = '',
  });

  final String name;

  /// علامة كل حصة بترتيبها: «ح» حاضر، «غ» غائب، «ر» برخصة، و«» بلا تسجيل.
  final List<String> marks;

  /// ترتيب الحصص المدفوعة (تُلوَّن بالأزرق).
  final Set<int> paidSessions;
  final int present;
  final int paid;

  /// حق الأستاذ عنه في هذه الدورة.
  final int teacherAmount;

  /// ما يبقى للمدير عنه: المدفوع ناقص حق الأستاذ (سالب لمجاني على الإدارة يأخذ الأستاذ حقه عنه)،
  /// فمجموعها «أخذه المدير».
  int get adminAmount => paid - teacherAmount;

  /// ملاحظة قصيرة (مجاني، غادر الفوج...).
  final String note;
}

/// بيانات ورقة الفوج للطباعة.
class GroupSheetData {
  const GroupSheetData({
    required this.schoolName,
    required this.title,
    required this.subtitle,
    required this.cycleNumber,
    required this.sessionLabels,
    required this.rows,
    required this.paidTotal,
    required this.teacherTotal,
    required this.teacherPending,
    required this.dateText,
    this.forTeacher = false,
  });

  final String schoolName;

  /// «رياضيات · الفوج 1».
  final String title;

  /// الأستاذ والمواعيد.
  final String subtitle;
  final int cycleNumber;

  /// عنوان كل حصة: رقمها وتاريخها.
  final List<String> sessionLabels;
  final List<GroupSheetRow> rows;
  final int paidTotal;
  final int teacherTotal;
  final int teacherPending;

  /// تاريخ الطباعة.
  final String dateText;

  /// نسخة تُسلَّم للأستاذ مع دفعه (10.68): حقه عن كل تلميذ ومجموعه فقط، بلا ما دفعه التلميذ ولا ما
  /// أخذه المدير.
  final bool forTeacher;

  GroupSheetData teacherCopy() => GroupSheetData(
    schoolName: schoolName,
    title: title,
    subtitle: subtitle,
    cycleNumber: cycleNumber,
    sessionLabels: sessionLabels,
    rows: rows,
    paidTotal: paidTotal,
    teacherTotal: teacherTotal,
    teacherPending: teacherPending,
    dateText: dateText,
    forTeacher: true,
  );

  /// نسخة بنص تاريخ طباعة آخر (للأوراق التي تُرفع آلياً: التاريخ دون الوقت لتثبت بايتاتها خلال اليوم).
  GroupSheetData withDateText(String value) => GroupSheetData(
    schoolName: schoolName,
    title: title,
    subtitle: subtitle,
    cycleNumber: cycleNumber,
    sessionLabels: sessionLabels,
    rows: rows,
    paidTotal: paidTotal,
    teacherTotal: teacherTotal,
    teacherPending: teacherPending,
    dateText: value,
    forTeacher: forTeacher,
  );

  int get adminTotal => paidTotal - teacherTotal;
}

/// ورقة الفوج A4 أفقياً: شبكة الحضور، ولكل تلميذ ما دفعه وحق الأستاذ عنه وما يبقى للمدير، ومجاميعها.
/// ونسخة الأستاذ ([GroupSheetData.forTeacher]) بحقه وحده.
abstract final class GroupSheetPdf {
  static final PdfPageFormat format = PdfPageFormat.a4.landscape.copyWith(
    marginLeft: 10 * PdfPageFormat.mm,
    marginRight: 10 * PdfPageFormat.mm,
    marginTop: 10 * PdfPageFormat.mm,
    marginBottom: 10 * PdfPageFormat.mm,
  );

  static final PdfColor _ink = PdfColor.fromHex('#1E2433');
  static final PdfColor _accent = PdfColor.fromHex('#4F52C9');
  static final PdfColor _muted = PdfColor.fromHex('#5A6378');
  static final PdfColor _line = PdfColor.fromHex('#C9CEDB');
  static final PdfColor _paid = PdfColor.fromHex('#D6E4FF');
  static final PdfColor _head = PdfColor.fromHex('#EEF0F7');

  /// يبني الورقة. [fontData] خط Cairo للعربية.
  ///
  /// [stableDate] (`YYYY-MM-DD`) يثبّت تاريخ إنشاء الملف داخل الـPDF، فتتطابق بايتات الورقة نفسها مهما
  /// تكرر بناؤها في اليوم (مكتبة PDF تكتب الوقت الحالي فيه)؛ به يُعرف أن ورقة Drive لم تتغير.
  static Future<Uint8List> build(
    GroupSheetData data, {
    required Uint8List fontData,
    String? stableDate,
  }) async {
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final doc = pw.Document(
      title: '${data.title} · الدورة ${data.cycleNumber}',
      author: data.schoolName,
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    doc.addPage(
      pw.MultiPage(
        pageFormat: format,
        textDirection: pw.TextDirection.rtl,
        header: (context) => _header(data),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerLeft,
          child: PdfText.of(
            '${context.pageNumber}/${context.pagesCount}',
            style: pw.TextStyle(color: _muted, fontSize: 8),
          ),
        ),
        build: (context) => [
          _table(data),
          pw.SizedBox(height: 10),
          _totals(data),
          pw.SizedBox(height: 6),
          PdfText.of(
            'ح حاضر · غ غائب · ر غائب برخصة · الخانة الزرقاء حصة مدفوعة. '
            'يأخذ الأستاذ عن كل حصة دُفعت وحضرها التلميذ أو غاب عنها دون رخصة.',
            style: pw.TextStyle(color: _muted, fontSize: 8),
          ),
        ],
      ),
    );
    final bytes = await doc.save();
    return stableDate == null ? bytes : _pinCreationDate(bytes, stableDate);
  }

  /// يكتب تاريخ [day] (`YYYY-MM-DD`) في حقل `/CreationDate` بالطول نفسه، فلا تتحرك إزاحات الجدول.
  static Uint8List _pinCreationDate(Uint8List bytes, String day) {
    final digits = day.replaceAll('-', '');
    if (digits.length != 8) return bytes;
    const marker = '/CreationDate(D:';
    final needle = marker.codeUnits;
    outer:
    for (var i = 0; i + needle.length + 14 <= bytes.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (bytes[i + j] != needle[j]) continue outer;
      }
      final start = i + needle.length;
      final fixed = '${digits}000000'.codeUnits;
      for (var k = 0; k < 14; k++) {
        bytes[start + k] = fixed[k];
      }
      break;
    }
    return _pinDocumentId(bytes);
  }

  /// مكتبة PDF تضع في ذيل الملف معرّفاً عشوائياً (`/ID[<hex><hex>]`): يُستبدل بمعرّف مشتق من محتوى الملف
  /// نفسه (SHA-256 بعد تصفير المعرّف)، فيثبت لنفس الورقة ويختلف بتغيّرها. الطول لا يتغير.
  static Uint8List _pinDocumentId(Uint8List bytes) {
    final needle = '/ID[<'.codeUnits;
    outer:
    for (var i = bytes.length - needle.length - 140; i >= 0; i--) {
      for (var j = 0; j < needle.length; j++) {
        if (bytes[i + j] != needle[j]) continue outer;
      }
      final first = i + needle.length;
      var end = first;
      while (end < bytes.length && bytes[end] != 0x3E) {
        end++; // '>'
      }
      final length = end - first;
      // `><` ثم المعرّف الثاني بالطول نفسه.
      final second = end + 2;
      if (length < 8 || second + length > bytes.length) return bytes;
      bytes.fillRange(first, end, 0x30);
      bytes.fillRange(second, second + length, 0x30);
      final hex = sha256.convert(bytes).toString();
      final digits = hex.padRight(length, '0').substring(0, length).codeUnits;
      bytes.setRange(first, end, digits);
      bytes.setRange(second, second + length, digits);
      return bytes;
    }
    return bytes;
  }

  static pw.Widget _header(GroupSheetData data) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 8),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              PdfText.of(
                '${data.title} · الدورة ${data.cycleNumber}',
                style: pw.TextStyle(
                  color: _accent,
                  fontSize: 16,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              PdfText.of(
                data.subtitle,
                style: pw.TextStyle(color: _muted, fontSize: 9),
              ),
            ],
          ),
        ),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            PdfText.of(
              data.schoolName,
              style: pw.TextStyle(
                color: _ink,
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: PdfText.of(
                data.dateText,
                style: pw.TextStyle(color: _muted, fontSize: 8),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  static pw.Widget _cell(
    String text, {
    PdfColor? fill,
    bool bold = false,
    double size = 8,
    pw.Alignment align = pw.Alignment.center,
  }) => pw.Container(
    color: fill,
    alignment: align,
    padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
    child: PdfText.of(
      text,
      style: pw.TextStyle(
        color: _ink,
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );

  static pw.Widget _table(GroupSheetData data) {
    final n = data.sessionLabels.length;
    final owner = !data.forTeacher;
    // جدول PDF يُرسم من اليسار دائماً: تُبنى الأعمدة بالترتيب العربي (الاسم، الحصص، المجاميع) ثم
    // تُقلب، فيظهر الاسم يميناً والحصة الأولى بجانبه.
    final widths = <pw.TableColumnWidth>[
      const pw.FixedColumnWidth(110),
      for (var i = 0; i < n; i++) const pw.FlexColumnWidth(),
      const pw.FixedColumnWidth(30),
      if (owner) const pw.FixedColumnWidth(54),
      const pw.FixedColumnWidth(58),
      if (owner) const pw.FixedColumnWidth(54),
    ].reversed.toList();
    List<pw.Widget> rtl(List<pw.Widget> cells) => cells.reversed.toList();
    return pw.Table(
      border: pw.TableBorder.all(color: _line, width: 0.5),
      columnWidths: {for (var i = 0; i < widths.length; i++) i: widths[i]},
      children: [
        pw.TableRow(
          repeat: true,
          decoration: pw.BoxDecoration(color: _head),
          children: rtl([
            _cell('التلميذ', bold: true, align: pw.Alignment.centerRight),
            for (final label in data.sessionLabels)
              _cell(label, bold: true, size: 7),
            _cell('حضر', bold: true),
            if (owner) _cell('دفع التلميذ', bold: true, size: 7),
            _cell('حق الأستاذ', bold: true, size: 7),
            if (owner) _cell('للمدير', bold: true, size: 7),
          ]),
        ),
        for (final row in data.rows)
          pw.TableRow(
            children: rtl([
              _cell(
                row.note.isEmpty ? row.name : '${row.name} (${row.note})',
                align: pw.Alignment.centerRight,
              ),
              for (var i = 0; i < n; i++)
                _cell(
                  i < row.marks.length ? row.marks[i] : '',
                  fill: row.paidSessions.contains(i) ? _paid : null,
                  bold: true,
                ),
              _cell('${row.present}'),
              if (owner) _cell(Money.format(row.paid)),
              _cell(Money.format(row.teacherAmount), bold: true),
              if (owner) _cell(Money.format(row.adminAmount)),
            ]),
          ),
        pw.TableRow(
          decoration: pw.BoxDecoration(color: _head),
          children: rtl([
            _cell(
              'المجموع (${data.rows.length} تلميذ)',
              bold: true,
              align: pw.Alignment.centerRight,
            ),
            for (var i = 0; i < n; i++) _cell(''),
            _cell(''),
            if (owner) _cell(Money.format(data.paidTotal), bold: true),
            _cell(Money.format(data.teacherTotal), bold: true),
            if (owner) _cell(Money.format(data.adminTotal), bold: true),
          ]),
        ),
      ],
    );
  }

  static pw.Widget _totals(GroupSheetData data) {
    pw.Widget box(String label, int amount, PdfColor color) => pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        margin: const pw.EdgeInsets.symmetric(horizontal: 4),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: color, width: 1.2),
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Column(
          children: [
            PdfText.of(label, style: pw.TextStyle(color: _muted, fontSize: 9)),
            PdfText.of(
              Money.format(amount),
              style: pw.TextStyle(
                color: _ink,
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          children: [
            if (!data.forTeacher) box('دفع التلاميذ', data.paidTotal, _line),
            box('يأخذ الأستاذ', data.teacherTotal, _accent),
            if (!data.forTeacher) box('أخذه المدير', data.adminTotal, _line),
          ],
        ),
        if (data.teacherPending > 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: PdfText.of(
              'وللأستاذ ${Money.format(data.teacherPending)} معلّقة حتى يدفع التلاميذ حصصهم.',
              style: pw.TextStyle(color: _muted, fontSize: 9),
            ),
          ),
      ],
    );
  }
}
