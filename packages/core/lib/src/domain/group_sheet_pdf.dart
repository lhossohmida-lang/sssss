import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'layout_pdf.dart';
import 'money.dart';
import 'pdf_long_table.dart';
import 'pdf_text.dart';
import 'print_layout.dart';

/// تلميذ في ورقة الفوج: حالته في كل حصة، وما دفعه، وما يأخذه الأستاذ عنه.
class GroupSheetRow {
  const GroupSheetRow({
    required this.name,
    required this.marks,
    required this.paidSessions,
    required this.present,
    required this.paid,
    required this.teacherAmount,
    this.times = const [],
    this.note = '',
  });

  final String name;

  /// علامة كل حصة بترتيبها: «ح» حاضر، «غ» غائب، «ر» برخصة، و«» بلا تسجيل.
  final List<String> marks;

  /// وقت دخوله إلى كل حصة بترتيبها `HH:mm`، و«» لما لم يُسجَّل وقته. يُكتب صغيراً تحت العلامة.
  final List<String> times;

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
    this.hourly = false,
  });

  final String schoolName;

  /// «رياضيات · الفوج 1».
  final String title;

  /// الأستاذ والمواعيد.
  final String subtitle;
  final int cycleNumber;

  /// عنوان كل حصة: رقمها، ثم تاريخها، ثم وقت بدايتها، كلٌّ في سطر.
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

  /// فوج «بالساعة»: حق الأستاذ من ساعات الحصص المنعقدة، لا عن كل تلميذ.
  final bool hourly;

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
    hourly: hourly,
  );

  int get adminTotal => paidTotal - teacherTotal;

  /// الورقة نفسها بأسطر [subset] وحدها (صفحة من جدول طويل).
  GroupSheetData withRows(List<GroupSheetRow> subset) => GroupSheetData(
    schoolName: schoolName,
    title: title,
    subtitle: subtitle,
    cycleNumber: cycleNumber,
    sessionLabels: sessionLabels,
    rows: subset,
    paidTotal: paidTotal,
    teacherTotal: teacherTotal,
    teacherPending: teacherPending,
    dateText: dateText,
    forTeacher: forTeacher,
    hourly: hourly,
  );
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

  /// شرح العلامات، وكيف يُحسب حق الأستاذ في هذا الفوج.
  static String legendOf(GroupSheetData data) =>
      'ح حاضر · غ غائب · ر غائب برخصة · تحت العلامة وقت الدخول · الخانة الزرقاء حصة مدفوعة. '
      '${data.hourly ? 'يأخذ الأستاذ أجر ساعات الحصص المنعقدة.' : 'يأخذ الأستاذ عن كل حصة دُفعت وحضرها التلميذ أو غاب عنها دون رخصة.'}';

  /// صفحات الورقة بتصميم المدرسة [layout]: التلاميذ مقسومون على الصفحات بـ[PrintLayout.rowsPerPage]،
  /// والمجاميع وشرح الرموز في آخر صفحة.
  static List<LayoutValues> layoutPages(
    GroupSheetData data,
    PrintLayout layout,
  ) {
    final per = layout.rowsPerPage;
    final count = data.rows.isEmpty ? 1 : (data.rows.length + per - 1) ~/ per;
    return [
      for (var page = 0; page < count; page++)
        LayoutValues(
          values: {
            'school': data.schoolName,
            'title': '${data.title} · الدورة ${data.cycleNumber}',
            'subtitle': data.subtitle,
            'date': data.dateText,
            'page': '${page + 1}/$count',
          },
          blockWidths: const {'grid': 277, 'totals': 200, 'legend': 200},
          blocks: {
            'grid': () => _table(
              data.withRows(data.rows.skip(page * per).take(per).toList()),
            ),
            if (page == count - 1) 'totals': () => _totals(data),
            if (page == count - 1)
              'legend': () => PdfText.of(
                legendOf(data),
                style: pw.TextStyle(color: _muted, fontSize: 8),
              ),
          },
        ),
    ];
  }

  /// يبني الورقة. [fontData] خط Cairo للعربية. [layout] تصميم المدرسة، و`null` للشكل الأصلي.
  static Future<Uint8List> build(
    GroupSheetData data, {
    required Uint8List fontData,
    PrintLayout? layout,
  }) async {
    if (layout != null) {
      return LayoutPdf.build(
        layout,
        layoutPages(data, layout),
        fontData: fontData,
        title: '${data.title} · الدورة ${data.cycleNumber}',
        author: data.schoolName,
      );
    }
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final doc = pw.Document(
      title: '${data.title} · الدورة ${data.cycleNumber}',
      author: data.schoolName,
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    doc.addPage(
      pw.MultiPage(
        maxPages: PdfLongTable.maxPages,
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
            legendOf(data),
            style: pw.TextStyle(color: _muted, fontSize: 8),
          ),
        ],
      ),
    );
    return doc.save();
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
    pw.TextAlign? textAlign,
  }) => pw.Container(
    color: fill,
    alignment: align,
    padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
    child: PdfText.of(
      text,
      textAlign: textAlign,
      style: pw.TextStyle(
        color: _ink,
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );

  /// ارتفاع صف التلميذ: سطر بخط 8 وهامشاه.
  static const double _rowHeight = 21;

  /// خانة حصة: العلامة، وتحتها وقت الدخول صغيراً. يتداخل فراغ سطريهما فيبقى الصف بارتفاعه المعتاد،
  /// ولا تطول الورقة ولا تصغر.
  static pw.Widget _mark(String mark, String time, {PdfColor? fill}) =>
      time.isEmpty
      ? _cell(mark, fill: fill, bold: true)
      : pw.Container(
          color: fill,
          alignment: pw.Alignment.center,
          child: pw.SizedBox(
            height: _rowHeight,
            child: pw.Stack(
              overflow: pw.Overflow.visible,
              children: [
                pw.Positioned(
                  top: -3,
                  left: 0,
                  right: 0,
                  child: pw.Center(
                    child: PdfText.of(
                      mark,
                      style: pw.TextStyle(
                        color: _ink,
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                pw.Positioned(
                  bottom: -1,
                  left: 0,
                  right: 0,
                  child: pw.Center(
                    child: PdfText.of(
                      time,
                      style: pw.TextStyle(color: _ink, fontSize: 6.5),
                    ),
                  ),
                ),
              ],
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
    return PdfLongTable(
      border: pw.TableBorder.all(color: _line, width: 0.5),
      columnWidths: {for (var i = 0; i < widths.length; i++) i: widths[i]},
      children: [
        pw.TableRow(
          repeat: true,
          decoration: pw.BoxDecoration(color: _head),
          children: rtl([
            _cell('التلميذ', bold: true, align: pw.Alignment.centerRight),
            for (final label in data.sessionLabels)
              _cell(label, bold: true, size: 7, textAlign: pw.TextAlign.center),
            _cell('حضر', bold: true),
            if (owner) _cell('دفع التلميذ', bold: true, size: 7),
            _cell('حق الأستاذ', bold: true, size: 7),
            if (owner) _cell('للمدير', bold: true, size: 7),
          ]),
        ),
        for (final row in data.rows)
          pw.TableRow(
            // خانة بلا وقت بجانب خانة بوقت: لونها يملأ ارتفاع الصف كله.
            verticalAlignment: pw.TableCellVerticalAlignment.full,
            children: rtl([
              _cell(
                row.note.isEmpty ? row.name : '${row.name} (${row.note})',
                align: pw.Alignment.centerRight,
              ),
              for (var i = 0; i < n; i++)
                _mark(
                  i < row.marks.length ? row.marks[i] : '',
                  i < row.times.length ? row.times[i] : '',
                  fill: row.paidSessions.contains(i) ? _paid : null,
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
