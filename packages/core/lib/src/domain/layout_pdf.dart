import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_text.dart';
import 'print_layout.dart';

/// ما تُملأ به ورقة مصمَّمة: القيم بمفاتيحها، والشعار ورمز QR، وبنّاؤو الأجزاء المركّبة.
class LayoutValues {
  const LayoutValues({
    this.values = const {},
    this.logo,
    this.qr,
    this.blocks = const {},
    this.blockWidths = const {},
  });

  /// مفتاح القيمة ← نصها. القيمة الفارغة لا تُرسم (ولا اسمها).
  final Map<String, String> values;
  final Uint8List? logo;

  /// نص رمز QR، و`null` إن لم يكن.
  final String? qr;

  /// مفتاح الجزء ← ما يرسمه (يُصغَّر ليملأ مكانه).
  final Map<String, pw.Widget Function()> blocks;

  /// أقل عرض بالمليمتر يُرسم به الجزء قبل تصغيره ليملأ مكانه (جدول عريض مثلاً)، فلا تُضغط أعمدته
  /// في مكان ضيق بل يصغر كله.
  final Map<String, double> blockWidths;
}

/// يرسم صفحة بتصميم [PrintLayout]: كل عنصر في موضعه ومقاسه بالمليمتر.
abstract final class LayoutPdf {
  static final PdfColor _ink = PdfColor.fromHex('#1E2433');
  static final PdfColor _accent = PdfColor.fromHex('#4F52C9');
  static final PdfColor _line = PdfColor.fromHex('#C9CEDB');

  /// مقاس الصفحة بلا هوامش: المواضع تُقاس من حافة الورقة.
  static PdfPageFormat format(PrintLayout layout) => PdfPageFormat(
    layout.paper.widthMm * PdfPageFormat.mm,
    layout.paper.heightMm * PdfPageFormat.mm,
  );

  /// صفحة الورقة بتصميمها وقيمها.
  static pw.Page page(PrintLayout layout, LayoutValues values) => pw.Page(
    pageFormat: format(layout),
    textDirection: pw.TextDirection.rtl,
    margin: pw.EdgeInsets.zero,
    build: (_) => content(layout, values),
  );

  /// محتوى الصفحة: عناصرها فوق بعض في مواضعها.
  static pw.Widget content(PrintLayout layout, LayoutValues values) {
    const mm = PdfPageFormat.mm;
    return pw.SizedBox(
      width: layout.paper.widthMm * mm,
      height: layout.paper.heightMm * mm,
      child: pw.Stack(
        children: [
          for (final element in layout.elements)
            if (_visible(element, values))
              pw.Positioned(
                left: element.x * mm,
                top: element.y * mm,
                child: pw.SizedBox(
                  width: element.w * mm,
                  height: element.h * mm,
                  child: _element(layout.kind, element, values),
                ),
              ),
        ],
      ),
    );
  }

  /// يبني ملفاً من صفحات بالتصميم نفسه، صفحة لكل [pages].
  static Future<Uint8List> build(
    PrintLayout layout,
    List<LayoutValues> pages, {
    required Uint8List fontData,
    String title = '',
    String author = '',
  }) {
    final font = pw.Font.ttf(ByteData.sublistView(fontData));
    final doc = pw.Document(
      title: title,
      author: author,
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    for (final values in pages) {
      doc.addPage(page(layout, values));
    }
    return doc.save();
  }

  static bool _visible(PrintElement element, LayoutValues values) =>
      switch (element.type) {
        PrintElementType.field =>
          (values.values[element.key] ?? '').trim().isNotEmpty,
        PrintElementType.text => element.text.trim().isNotEmpty,
        PrintElementType.logo => values.logo != null,
        PrintElementType.qr => (values.qr ?? '').isNotEmpty,
        PrintElementType.block => values.blocks.containsKey(element.key),
        PrintElementType.line || PrintElementType.frame => true,
      };

  static pw.Alignment _alignment(PrintAlign align) => switch (align) {
    PrintAlign.start => pw.Alignment.centerRight,
    PrintAlign.center => pw.Alignment.center,
    PrintAlign.end => pw.Alignment.centerLeft,
  };

  /// نص العنصر كما يُطبع: القيمة، أو اسمها ثم القيمة.
  static String textOf(
    PrintDocKind kind,
    PrintElement element,
    Map<String, String> values,
  ) {
    if (element.type == PrintElementType.text) return element.text;
    final value = values[element.key] ?? '';
    if (!element.showLabel) return value;
    final label = PrintLayout.fieldOf(kind, element.key)?.label;
    return label == null ? value : '$label: $value';
  }

  static pw.Widget _element(
    PrintDocKind kind,
    PrintElement element,
    LayoutValues values,
  ) {
    switch (element.type) {
      case PrintElementType.field:
      case PrintElementType.text:
        return pw.Align(
          alignment: _alignment(element.align),
          // النص الطويل يُصغَّر ليبقى في مكانه ولا يغطي غيره.
          child: pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            alignment: _alignment(element.align),
            child: PdfText.of(
              textOf(kind, element, values.values),
              style: pw.TextStyle(
                color: element.key == 'title' ? _accent : _ink,
                fontSize: element.fontSize,
                fontWeight: element.bold
                    ? pw.FontWeight.bold
                    : pw.FontWeight.normal,
              ),
            ),
          ),
        );
      case PrintElementType.logo:
        return pw.Image(pw.MemoryImage(values.logo!), fit: pw.BoxFit.contain);
      case PrintElementType.qr:
        return pw.Align(
          alignment: _alignment(element.align),
          child: pw.AspectRatio(
            aspectRatio: 1,
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(
                errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium,
              ),
              data: values.qr!,
              drawText: false,
            ),
          ),
        );
      case PrintElementType.line:
        return pw.Align(
          alignment: pw.Alignment.center,
          child: pw.Container(height: 0.8, color: _line),
        );
      case PrintElementType.frame:
        return pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: _accent, width: 1.5),
            borderRadius: pw.BorderRadius.circular(6),
          ),
        );
      case PrintElementType.block:
        // يُرسم الجزء بعرض محدد (عرضه أو أقل عرض له) ثم يُصغَّر ليملأ مكانه دون أن يخرج منه.
        final min = values.blockWidths[element.key] ?? 0;
        final width = (element.w > min ? element.w : min) * PdfPageFormat.mm;
        return pw.FittedBox(
          fit: pw.BoxFit.scaleDown,
          alignment: pw.Alignment.topCenter,
          child: pw.SizedBox(
            width: width,
            child: values.blocks[element.key]!(),
          ),
        );
    }
  }
}
