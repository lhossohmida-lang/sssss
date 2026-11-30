/// المبالغ تُخزَّن أعداداً صحيحة بالدينار الجزائري.
library;

/// تنسيق الأعداد للعرض، وقراءتها من حقول الإدخال. الدالة المركزية لكل عدد يظهر في التطبيق (R21):
/// المبالغ ([Money.format]) والأعداد الكبيرة والسالبة. التنسيق للعرض فقط: القيم المخزّنة
/// والمصدَّرة أعداد كما هي.
///
/// لماذا: في سطر عربي (من اليمين إلى اليسار) تُرتَّب الكتل من اليمين، فإن فصلت مسافةٌ عادية
/// مجموعتي أرقام صار كل منهما كتلة وانقلب ترتيبهما (`1 600` يُقرأ `600 1`). لذا:
/// * فاصل الآلاف مسافة غير منقسمة (U+00A0)، فئتها الثنائية «فاصل مشترك» فيبقى العدد كتلة واحدة
///   تُقرأ من اليسار إلى اليمين، ولا ينكسر السطر في وسطه؛
/// * والعدد السالب تسبقه علامة «من اليسار إلى اليمين» (U+200E، لا تُرى) فتبقى علامة السالب
///   ملتصقة بيساره (`-1 600`) لا منقولة إلى يمينه.
///
/// ملفات PDF تُرسم بمكتبة لا تتبع هذه القواعد، فتمر نصوصها بـ`PdfText` الذي يرسم كل عدد كتلة
/// من اليسار إلى اليمين.
abstract final class Num {
  /// فاصل الآلاف: مسافة غير منقسمة (U+00A0).
  static const String thousandsSeparator = '\u{00A0}';

  /// علامة «من اليسار إلى اليمين» (LRM، لا تُرى) أمام العدد السالب.
  static const String ltrMark = '\u{200E}';

  /// علامات الاتجاه التي لا تُرى (LRM وRLM والعزل والتضمين).
  static final RegExp directionMarks = RegExp(
    '[\u{200E}\u{200F}\u{202A}-\u{202E}\u{2066}-\u{2069}]',
  );

  /// العدد بفاصل الآلاف: `0`، `280`، `1 600`، `1 234 567`، و`-1 600` للسالب.
  static String format(int value) {
    final digits = value.abs().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buffer.write(thousandsSeparator);
      }
      buffer.write(digits[i]);
    }
    return value < 0 ? '$ltrMark-$buffer' : buffer.toString();
  }

  /// يقرأ عدداً صحيحاً كتبه المستخدم أو نسخه من الشاشة: يقبل فاصل الآلاف (مسافة عادية أو غير
  /// منقسمة)، وعلامات الاتجاه، والأرقام العربية الهندية (٠–٩) والفارسية، وعلامة السالب. يعيد
  /// `null` لنص ليس عدداً.
  static int? tryParse(String text) {
    var clean = text
        .replaceAll(directionMarks, '')
        .replaceAll(RegExp('[\\s\u{00A0}\u{202F}\u{2009}]'), '')
        .replaceAll('\u{2212}', '-');
    clean = clean.replaceAllMapped(
      RegExp('[\u{0660}-\u{0669}\u{06F0}-\u{06F9}]'),
      (m) {
        final code = m.group(0)!.codeUnitAt(0);
        final zero = code >= 0x06F0 ? 0x06F0 : 0x0660;
        return '${code - zero}';
      },
    );
    return int.tryParse(clean);
  }

  /// يحذف علامات الاتجاه (لنصوص تُرسم بخط لا يحويها، كملفات PDF).
  static String stripMarks(String text) => text.replaceAll(directionMarks, '');
}

/// أدوات المال: التقريب والتنسيق.
abstract final class Money {
  /// رمز العملة الظاهر في الواجهة.
  static const String currency = 'دج';

  /// يقرّب المبلغ إلى أقرب 10 دج (النصف يُقرَّب للأعلى).
  static int roundToTen(num amount) {
    if (amount.isNaN || amount.isInfinite) {
      throw ArgumentError.value(amount, 'amount', 'مبلغ غير صالح');
    }
    return ((amount / 10) + 0.5).floor() * 10;
  }

  /// فاصل الآلاف ([Num.thousandsSeparator]).
  static const String thousandsSeparator = Num.thousandsSeparator;

  /// ينسّق المبلغ بفاصل للآلاف مع رمز العملة، مثل `12 500 دج` (عبر [Num.format]).
  static String format(int amount) => '${Num.format(amount)} $currency';

  /// المبلغ بإشارته دائماً (`+1 600 دج` أو `-1 600 دج`)، والإشارة ملتصقة بيسار العدد.
  static String signed(int amount) {
    final sign = amount < 0 ? '-' : '+';
    return '${Num.ltrMark}$sign${Num.format(amount.abs())} $currency';
  }
}
