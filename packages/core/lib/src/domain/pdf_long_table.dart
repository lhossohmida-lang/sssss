import 'package:pdf/widgets.dart' as pw;

/// جدول PDF مهما كثرت أسطره (فوج بمئات التلاميذ): يمتد على ما يلزم من الصفحات بلا اقتطاع.
///
/// `MultiPage` يقيس قبل كل صفحة ما بقي من الجدول كله ليعرف هل يتسع له، فيتضاعف زمن الورقة مع عدد صفحاتها.
/// هنا يتوقف القياس بعد أطول من أي صفحة: يكفي ليعرف أن الباقي لا يتسع فيُقسم.
class PdfLongTable extends pw.Table {
  PdfLongTable({
    required super.children,
    super.border,
    super.columnWidths,
    super.defaultVerticalAlignment,
  });

  /// أقصى عدد صفحات لجدول واحد في `MultiPage.maxPages` (الأصل 20 صفحة، ثم خطأ في بناء التطوير).
  static const int maxPages = 1000000;

  /// أطول من أي ورقة تُطبع بهذا الجدول (A4 عمودياً 842 نقطة).
  static const double _probeHeight = 1000;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) => super.layout(
    context,
    constraints.maxHeight <= _probeHeight
        ? constraints
        : constraints.copyWith(maxHeight: _probeHeight),
    parentUsesSize: parentUsesSize,
  );
}
