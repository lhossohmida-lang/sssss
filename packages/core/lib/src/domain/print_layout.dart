import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'device_preferences.dart';

/// أنواع الأوراق التي يختار لها المدير طابعة وتصميماً.
enum PrintDocKind {
  /// وصل دفع التلميذ (رسوم الشهر والنقل والتسجيل والفعاليات والأقسام).
  studentReceipt('student_receipt', 'وصل دفع التلميذ'),

  /// وصل دفع الأستاذ (خلاص الأفواج والأقسام).
  teacherPay('teacher_pay', 'خلاص الأساتذة'),

  /// ورقة الفوج: شبكة الحضور ومال الدورة.
  attendance('attendance', 'ورقة الحضور');

  const PrintDocKind(this.code, this.label);

  final String code;
  final String label;

  static PrintDocKind? tryOf(String? code) {
    for (final kind in values) {
      if (kind.code == code) return kind;
    }
    return null;
  }
}

/// مقاس ورق جاهز أو مخصص بالمليمتر.
class PrintPaper {
  const PrintPaper(this.code, this.label, this.widthMm, this.heightMm);

  final String code;
  final String label;
  final double widthMm;
  final double heightMm;

  static const PrintPaper a4 = PrintPaper('a4', 'A4 عمودي', 210, 297);
  static const PrintPaper a4Landscape = PrintPaper(
    'a4_landscape',
    'A4 أفقي',
    297,
    210,
  );
  static const PrintPaper a5 = PrintPaper('a5', 'A5 عمودي', 148, 210);
  static const PrintPaper a5Landscape = PrintPaper(
    'a5_landscape',
    'A5 أفقي',
    210,
    148,
  );
  static const PrintPaper a6 = PrintPaper('a6', 'A6', 105, 148);
  static const PrintPaper roll80 = PrintPaper(
    'roll80',
    'ورق حراري 80 مم',
    80,
    200,
  );
  static const PrintPaper roll58 = PrintPaper(
    'roll58',
    'ورق حراري 58 مم',
    58,
    160,
  );

  static const List<PrintPaper> presets = [
    a4,
    a4Landscape,
    a5,
    a5Landscape,
    a6,
    roll80,
    roll58,
  ];

  /// رمز المقاس المخصص.
  static const String customCode = 'custom';

  /// أصغر مقاس وأكبره بالمليمتر.
  static const double minMm = 40;
  static const double maxMm = 600;

  static PrintPaper custom(double widthMm, double heightMm) => PrintPaper(
    customCode,
    'مخصص',
    widthMm.clamp(minMm, maxMm).toDouble(),
    heightMm.clamp(minMm, maxMm).toDouble(),
  );

  static PrintPaper fromJson(Map<String, Object?> json) {
    final code = json['code'] as String? ?? 'a5';
    for (final preset in presets) {
      if (preset.code == code) return preset;
    }
    return custom(
      (json['w'] as num?)?.toDouble() ?? 148,
      (json['h'] as num?)?.toDouble() ?? 210,
    );
  }

  Map<String, Object?> toJson() => {'code': code, 'w': widthMm, 'h': heightMm};

  @override
  bool operator ==(Object other) =>
      other is PrintPaper &&
      other.code == code &&
      other.widthMm == widthMm &&
      other.heightMm == heightMm;

  @override
  int get hashCode => Object.hash(code, widthMm, heightMm);
}

/// نوع عنصر على ورقة الطباعة.
enum PrintElementType {
  /// قيمة من بيانات الورقة (اسم المدرسة، المبلغ...).
  field('field'),

  /// نص ثابت يكتبه المدير.
  text('text'),

  /// شعار المدرسة.
  logo('logo'),

  /// رمز QR لرقم الوصل.
  qr('qr'),

  /// خط أفقي.
  line('line'),

  /// إطار مستطيل.
  frame('frame'),

  /// جزء مركّب من الورقة (جدول الحضور، المجاميع...) يُصغَّر ليملأ مكانه.
  block('block');

  const PrintElementType(this.code);

  final String code;

  static PrintElementType of(String? code) =>
      values.firstWhere((t) => t.code == code, orElse: () => text);
}

/// محاذاة النص داخل عنصره.
enum PrintAlign {
  /// بداية السطر العربي (اليمين).
  start('start', 'يمين'),
  center('center', 'وسط'),

  /// نهاية السطر العربي (اليسار).
  end('end', 'يسار');

  const PrintAlign(this.code, this.label);

  final String code;
  final String label;

  static PrintAlign of(String? code) =>
      values.firstWhere((a) => a.code == code, orElse: () => start);
}

/// عنصر على الورقة: موضعه ومقاسه بالمليمتر من أعلى يسار الورقة.
class PrintElement {
  const PrintElement({
    required this.id,
    required this.type,
    this.key = '',
    this.text = '',
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.fontSize = 11,
    this.bold = false,
    this.align = PrintAlign.start,
    this.showLabel = false,
  });

  factory PrintElement.fromJson(Map<String, Object?> json) => PrintElement(
    id: json['id'] as String? ?? '',
    type: PrintElementType.of(json['type'] as String?),
    key: json['key'] as String? ?? '',
    text: json['text'] as String? ?? '',
    x: (json['x'] as num?)?.toDouble() ?? 0,
    y: (json['y'] as num?)?.toDouble() ?? 0,
    w: (json['w'] as num?)?.toDouble() ?? 20,
    h: (json['h'] as num?)?.toDouble() ?? 6,
    fontSize: (json['size'] as num?)?.toDouble() ?? 11,
    bold: json['bold'] == true,
    align: PrintAlign.of(json['align'] as String?),
    showLabel: json['label'] == true,
  );

  final String id;
  final PrintElementType type;

  /// مفتاح القيمة لـ[PrintElementType.field] والجزء لـ[PrintElementType.block].
  final String key;

  /// نص [PrintElementType.text].
  final String text;
  final double x;
  final double y;
  final double w;
  final double h;
  final double fontSize;
  final bool bold;
  final PrintAlign align;

  /// يُكتب اسم القيمة قبلها («عن: ...»).
  final bool showLabel;

  /// أصغر مقاس لعنصر بالمليمتر.
  static const double minSize = 1;

  PrintElement copyWith({
    String? text,
    double? x,
    double? y,
    double? w,
    double? h,
    double? fontSize,
    bool? bold,
    PrintAlign? align,
    bool? showLabel,
  }) => PrintElement(
    id: id,
    type: type,
    key: key,
    text: text ?? this.text,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    fontSize: fontSize ?? this.fontSize,
    bold: bold ?? this.bold,
    align: align ?? this.align,
    showLabel: showLabel ?? this.showLabel,
  );

  /// العنصر داخل ورقة [paper]: لا يخرج منها ولا يصغر عن [minSize].
  PrintElement clampTo(PrintPaper paper) {
    final width = w.clamp(minSize, paper.widthMm).toDouble();
    final height = h.clamp(minSize, paper.heightMm).toDouble();
    return copyWith(
      w: width,
      h: height,
      x: x.clamp(0, paper.widthMm - width).toDouble(),
      y: y.clamp(0, paper.heightMm - height).toDouble(),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.code,
    if (key.isNotEmpty) 'key': key,
    if (text.isNotEmpty) 'text': text,
    'x': _round(x),
    'y': _round(y),
    'w': _round(w),
    'h': _round(h),
    'size': _round(fontSize),
    if (bold) 'bold': true,
    'align': align.code,
    if (showLabel) 'label': true,
  };

  static double _round(double v) => (v * 10).roundToDouble() / 10;
}

/// قيمة أو جزء يمكن وضعه على ورقة نوع ما.
class PrintFieldDef {
  const PrintFieldDef(
    this.key,
    this.label, {
    required this.sample,
    this.type = PrintElementType.field,
    this.w = 60,
    this.h = 7,
    this.fontSize = 11,
  });

  final String key;
  final String label;

  /// قيمة مثال تظهر في محرر التصميم.
  final String sample;
  final PrintElementType type;
  final double w;
  final double h;
  final double fontSize;
}

/// تصميم ورقة نوع: مقاسها وعناصرها.
class PrintLayout {
  const PrintLayout({
    required this.kind,
    required this.paper,
    required this.elements,
    this.rowsPerPage = 25,
  });

  factory PrintLayout.fromJson(PrintDocKind kind, Map<String, Object?> json) {
    final paper = PrintPaper.fromJson(
      (json['paper'] as Map?)?.cast<String, Object?>() ?? const {},
    );
    return PrintLayout(
      kind: kind,
      paper: paper,
      rowsPerPage: ((json['rows'] as num?)?.toInt() ?? 25).clamp(1, 200),
      elements: [
        for (final item in (json['elements'] as List?) ?? const [])
          if (item is Map)
            PrintElement.fromJson(item.cast<String, Object?>()).clampTo(paper),
      ],
    );
  }

  /// يقرأ تصميماً محفوظاً، أو `null` لنص فارغ أو غير صالح.
  static PrintLayout? tryParse(PrintDocKind kind, String? text) {
    if (text == null || text.trim().isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      return PrintLayout.fromJson(kind, json.cast<String, Object?>());
    } on FormatException {
      return null;
    }
  }

  final PrintDocKind kind;
  final PrintPaper paper;
  final List<PrintElement> elements;

  /// عدد التلاميذ في كل صفحة من جدول الحضور (ما زاد ينتقل إلى صفحة أخرى بالتصميم نفسه).
  final int rowsPerPage;

  PrintLayout copyWith({
    PrintPaper? paper,
    List<PrintElement>? elements,
    int? rowsPerPage,
  }) => PrintLayout(
    kind: kind,
    paper: paper ?? this.paper,
    elements: elements ?? this.elements,
    rowsPerPage: rowsPerPage ?? this.rowsPerPage,
  );

  /// التصميم على مقاس [next]: تتمدد العناصر وتتحرك بنسبة الورقتين، والخط بنسبة العرض.
  PrintLayout resizedTo(PrintPaper next) {
    final sx = next.widthMm / paper.widthMm;
    final sy = next.heightMm / paper.heightMm;
    final font = sx < sy ? sx : sy;
    return copyWith(
      paper: next,
      elements: [
        for (final e in elements)
          e
              .copyWith(
                x: e.x * sx,
                y: e.y * sy,
                w: e.w * sx,
                h: e.h * sy,
                fontSize: (e.fontSize * font).clamp(4, 72).toDouble(),
              )
              .clampTo(next),
      ],
    );
  }

  String encode() => jsonEncode({
    'v': 1,
    'paper': paper.toJson(),
    if (kind == PrintDocKind.attendance) 'rows': rowsPerPage,
    'elements': [for (final e in elements) e.toJson()],
  });

  /// معرّف جديد لعنصر يُضاف.
  String nextId() {
    var n = elements.length + 1;
    while (elements.any((e) => e.id == 'e$n')) {
      n++;
    }
    return 'e$n';
  }

  /// القيم والأجزاء المتاحة لهذا النوع.
  static List<PrintFieldDef> fieldsOf(PrintDocKind kind) => switch (kind) {
    PrintDocKind.studentReceipt => _receiptFields(teacher: false),
    PrintDocKind.teacherPay => _receiptFields(teacher: true),
    PrintDocKind.attendance => _attendanceFields,
  };

  static PrintFieldDef? fieldOf(PrintDocKind kind, String key) {
    for (final f in fieldsOf(kind)) {
      if (f.key == key) return f;
    }
    return null;
  }

  static List<PrintFieldDef> _receiptFields({required bool teacher}) => [
    const PrintFieldDef(
      'school',
      'اسم المدرسة',
      sample: 'مدرسة النجاح',
      w: 90,
      h: 8,
      fontSize: 14,
    ),
    const PrintFieldDef(
      'address',
      'عنوان المدرسة',
      sample: 'حي السلام، الجزائر',
      w: 90,
      h: 5,
      fontSize: 9,
    ),
    const PrintFieldDef(
      'phone',
      'هاتف المدرسة',
      sample: '0770 00 00 00',
      w: 90,
      h: 5,
      fontSize: 9,
    ),
    PrintFieldDef(
      'title',
      'عنوان الوصل',
      sample: teacher ? 'وصل دفع للأستاذ' : 'وصل استلام',
      w: 80,
      h: 10,
      fontSize: 20,
    ),
    const PrintFieldDef(
      'number',
      'رقم الوصل',
      sample: 'ABC-000123',
      w: 40,
      h: 8,
      fontSize: 14,
    ),
    const PrintFieldDef(
      'date',
      'التاريخ',
      sample: '2026-12-17 10:30',
      w: 50,
      h: 5,
      fontSize: 10,
    ),
    PrintFieldDef(
      'party',
      teacher ? 'دفعنا للأستاذ' : 'استلمنا من وليّ التلميذ',
      sample: teacher ? 'الأستاذ كريم' : 'أمين بلقاسم',
      w: 124,
      h: 7,
      fontSize: 12,
    ),
    const PrintFieldDef(
      'description',
      'عن',
      sample: 'رياضيات · الفوج 2 · الدورة 3',
      w: 124,
      h: 7,
    ),
    if (!teacher)
      const PrintFieldDef(
        'start',
        'يبدأ الدفع من',
        sample: '2026-12-01',
        w: 124,
        h: 7,
      ),
    if (teacher)
      const PrintFieldDef(
        'months',
        'يغطي',
        sample: 'الشهر (الدورة) 3',
        w: 124,
        h: 7,
      ),
    const PrintFieldDef('note', 'ملاحظة', sample: 'دفعة أولى', w: 124, h: 7),
    PrintFieldDef(
      'amount',
      teacher ? 'المبلغ المدفوع' : 'المبلغ المستلَم',
      sample: '2 000,00 دج',
      w: 120,
      h: 12,
      fontSize: 18,
    ),
    PrintFieldDef(
      'remaining',
      teacher ? 'الباقي له بعد هذه الدفعة' : 'الباقي من هذا البند',
      sample: '500,00 دج',
      w: 124,
      h: 7,
    ),
    PrintFieldDef(
      'signer',
      teacher ? 'دفعه' : 'المستلِم',
      sample: 'المدير',
      w: 90,
      h: 7,
    ),
    PrintFieldDef(
      'signature',
      'نص التوقيع',
      sample: teacher ? 'توقيع الأستاذ بالاستلام' : 'التوقيع والختم',
      w: 80,
      h: 5,
      fontSize: 9,
    ),
    const PrintFieldDef(
      'logo',
      'الشعار',
      sample: '',
      type: PrintElementType.logo,
      w: 24,
      h: 16,
    ),
    const PrintFieldDef(
      'qr',
      'رمز QR للوصل',
      sample: '',
      type: PrintElementType.qr,
      w: 24,
      h: 24,
    ),
  ];

  static const List<PrintFieldDef> _attendanceFields = [
    PrintFieldDef('school', 'اسم المدرسة', sample: 'مدرسة النجاح', w: 90, h: 7),
    PrintFieldDef(
      'title',
      'الفوج والدورة',
      sample: 'رياضيات · الفوج 2 · الدورة 3',
      w: 170,
      h: 9,
      fontSize: 16,
    ),
    PrintFieldDef(
      'subtitle',
      'الأستاذ والمواعيد',
      sample: 'الأستاذ كريم · السبت 10:00',
      w: 170,
      h: 5,
      fontSize: 9,
    ),
    PrintFieldDef(
      'date',
      'تاريخ الطباعة',
      sample: '2026-12-17 10:30',
      w: 60,
      h: 5,
      fontSize: 8,
    ),
    PrintFieldDef(
      'page',
      'رقم الصفحة',
      sample: '1/1',
      w: 20,
      h: 5,
      fontSize: 8,
    ),
    PrintFieldDef(
      'grid',
      'جدول الحضور',
      sample: '',
      type: PrintElementType.block,
      w: 277,
      h: 130,
    ),
    PrintFieldDef(
      'totals',
      'المجاميع',
      sample: '',
      type: PrintElementType.block,
      w: 277,
      h: 24,
    ),
    PrintFieldDef(
      'legend',
      'شرح الرموز',
      sample: '',
      type: PrintElementType.block,
      w: 277,
      h: 8,
    ),
  ];

  /// التصميم الافتراضي لكل نوع، قريب من الورقة الأصلية.
  static PrintLayout defaultFor(PrintDocKind kind) => switch (kind) {
    PrintDocKind.studentReceipt => _receipt(kind, teacher: false),
    PrintDocKind.teacherPay => _receipt(kind, teacher: true),
    PrintDocKind.attendance => _attendance(),
  };

  static PrintLayout _receipt(PrintDocKind kind, {required bool teacher}) {
    var n = 0;
    PrintElement f(
      String key,
      double x,
      double y,
      double w,
      double h, {
      double size = 11,
      bool bold = false,
      PrintAlign align = PrintAlign.start,
      bool label = false,
      PrintElementType type = PrintElementType.field,
    }) => PrintElement(
      id: 'e${++n}',
      type: type,
      key: key,
      x: x,
      y: y,
      w: w,
      h: h,
      fontSize: size,
      bold: bold,
      align: align,
      showLabel: label,
    );
    return PrintLayout(
      kind: kind,
      paper: PrintPaper.a5,
      elements: [
        f('logo', 112, 10, 24, 16, type: PrintElementType.logo),
        f('school', 12, 10, 98, 8, size: 14, bold: true),
        f('address', 12, 18, 98, 5, size: 9),
        f('phone', 12, 23, 98, 5, size: 9),
        PrintElement(
          id: 'e${++n}',
          type: PrintElementType.line,
          x: 12,
          y: 30,
          w: 124,
          h: 1,
        ),
        f('title', 50, 34, 86, 10, size: 20, bold: true),
        f(
          'number',
          12,
          34,
          40,
          10,
          size: 14,
          bold: true,
          align: PrintAlign.end,
        ),
        f('date', 12, 44, 124, 5, size: 10),
        f('party', 12, 54, 124, 7, size: 12, label: true),
        f('description', 12, 62, 124, 7, label: true),
        if (!teacher) f('start', 12, 70, 124, 7, label: true),
        if (teacher) f('months', 12, 70, 124, 7, label: true),
        f('note', 12, 78, 124, 7, label: true),
        PrintElement(
          id: 'e${++n}',
          type: PrintElementType.frame,
          x: 12,
          y: 88,
          w: 124,
          h: 18,
        ),
        f('amount', 14, 91, 120, 12, size: 18, bold: true, label: true),
        f('remaining', 12, 110, 124, 7, label: true),
        f('signer', 40, 160, 96, 7, label: true),
        PrintElement(
          id: 'e${++n}',
          type: PrintElementType.line,
          x: 76,
          y: 182,
          w: 60,
          h: 1,
        ),
        f('signature', 56, 184, 80, 5, size: 9),
        f('qr', 12, 162, 24, 24, type: PrintElementType.qr),
      ],
    );
  }

  static PrintLayout _attendance() {
    var n = 0;
    PrintElement f(
      String key,
      double x,
      double y,
      double w,
      double h, {
      double size = 11,
      bool bold = false,
      PrintAlign align = PrintAlign.start,
      PrintElementType type = PrintElementType.field,
    }) => PrintElement(
      id: 'e${++n}',
      type: type,
      key: key,
      x: x,
      y: y,
      w: w,
      h: h,
      fontSize: size,
      bold: bold,
      align: align,
    );
    return PrintLayout(
      kind: PrintDocKind.attendance,
      paper: PrintPaper.a4Landscape,
      elements: [
        f('title', 110, 8, 177, 9, size: 16, bold: true),
        f('subtitle', 110, 17, 177, 5, size: 9),
        f('school', 10, 8, 95, 7, size: 11, bold: true, align: PrintAlign.end),
        f('date', 10, 15, 95, 5, size: 8, align: PrintAlign.end),
        f('grid', 10, 25, 277, 135, type: PrintElementType.block),
        f('totals', 10, 163, 277, 24, type: PrintElementType.block),
        f('legend', 10, 189, 277, 7, type: PrintElementType.block),
        f('page', 10, 200, 20, 5, size: 8, align: PrintAlign.end),
      ],
    );
  }
}

/// طابعة هذا الجهاز لنوع ورقة: عنوانها واسمها عند النظام، وهل تُطبع مباشرة دون معاينة.
class PrinterChoice {
  const PrinterChoice({
    required this.url,
    required this.name,
    this.direct = false,
  });

  final String url;
  final String name;

  /// يطبع على هذه الطابعة مباشرة دون صفحة المعاينة.
  final bool direct;

  static PrinterChoice? tryParse(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map || json['url'] is! String) return null;
      return PrinterChoice(
        url: json['url'] as String,
        name: json['name'] as String? ?? json['url'] as String,
        direct: json['direct'] == true,
      );
    } on FormatException {
      return null;
    }
  }

  String encode() => jsonEncode({'url': url, 'name': name, 'direct': direct});
}

/// حفظ تصاميم الأوراق (للمدرسة كلها، تُزامَن في جدول الإعدادات) وطابعة كل نوع (لهذا الجهاز وحده).
class PrintSettingsStore {
  PrintSettingsStore(this.db, this.writer) : device = DevicePreferences(db);

  final AppDatabase db;
  final SyncWriter writer;
  final DevicePreferences device;

  static String layoutKey(PrintDocKind kind) => 'print_layout.${kind.code}';
  static String printerKey(PrintDocKind kind) => 'printer.${kind.code}';

  /// التصميم المحفوظ لهذا النوع، أو `null` إن لم يُعدَّل (فتُطبع الورقة بشكلها الأصلي).
  Future<PrintLayout?> layout(PrintDocKind kind) async {
    final row =
        await (db.select(db.settings)..where(
              (s) => s.key.equals(layoutKey(kind)) & s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    return PrintLayout.tryParse(kind, row?.value);
  }

  /// التصميم المحفوظ أو الافتراضي (للمحرر).
  Future<PrintLayout> layoutOrDefault(PrintDocKind kind) async =>
      await layout(kind) ?? PrintLayout.defaultFor(kind);

  /// يحفظ تصميم النوع للمدرسة كلها.
  Future<void> saveLayout(PrintLayout layout) => writer.save(
    db.settings,
    SettingsCompanion.insert(
      key: layoutKey(layout.kind),
      value: layout.encode(),
      updatedAt: writer.now(),
      deletedAt: const Value(null),
    ),
    key: {'key': layoutKey(layout.kind)},
  );

  /// يعيد النوع إلى شكله الأصلي.
  Future<void> resetLayout(PrintDocKind kind) =>
      writer.softDelete(db.settings, key: {'key': layoutKey(kind)});

  /// طابعة النوع على هذا الجهاز، أو `null` (نافذة الطباعة في النظام).
  Future<PrinterChoice?> printer(PrintDocKind kind) async =>
      PrinterChoice.tryParse(await device.read(printerKey(kind)));

  /// يحفظ طابعة النوع على هذا الجهاز؛ `null` يمسحها.
  Future<void> savePrinter(PrintDocKind kind, PrinterChoice? choice) =>
      device.write(printerKey(kind), choice?.encode());
}
