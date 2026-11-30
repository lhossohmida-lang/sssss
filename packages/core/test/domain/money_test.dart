import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  test('التقريب إلى أقرب 10 دج', () {
    expect(Money.roundToTen(1500), 1500);
    expect(Money.roundToTen(1504.9), 1500);
    expect(Money.roundToTen(1505), 1510);
    expect(Money.roundToTen(1506), 1510);
    expect(Money.roundToTen(0), 0);
    expect(Money.roundToTen(4), 0);
    expect(Money.roundToTen(666.67), 670);
  });

  test('المبلغ غير الصالح يرمي خطأ', () {
    expect(() => Money.roundToTen(double.nan), throwsArgumentError);
    expect(() => Money.roundToTen(double.infinity), throwsArgumentError);
  });

  test('التنسيق بفاصل الآلاف ورمز العملة', () {
    const nb = '\u{00A0}';
    expect(Money.format(0), '0 دج');
    expect(Money.format(500), '500 دج');
    expect(Money.format(1500), '1${nb}500 دج');
    expect(Money.format(12500), '12${nb}500 دج');
    expect(Money.format(1250000), '1${nb}250${nb}000 دج');
    // السالب تسبقه علامة «من اليسار إلى اليمين» فتبقى الإشارة يسار العدد.
    expect(Money.format(-2000), '\u{200E}-2${nb}000 دج');
  });

  test('فاصل الآلاف مسافة غير منقسمة حتى لا تنقلب مجموعات الأرقام في السطر العربي', () {
    // المسافة العادية (U+0020) تقسم العدد في فقرة من اليمين إلى اليسار فيظهر
    // `1 500` هكذا `500 1`؛ وU+00A0 فئتها «فاصل مشترك» فيبقى العدد كتلة واحدة.
    expect(Money.thousandsSeparator.runes.single, 0x00A0);
    final amount = Money.format(1250000);
    expect(amount.split('\u{00A0}'), ['1', '250', '000 دج']);
    expect(amount.split(' '), ['1\u{00A0}250\u{00A0}000', 'دج']);
  });

  group('R21: الدالة المركزية لتنسيق الأعداد', () {
    const nb = '\u{00A0}';
    const lrm = '\u{200E}';

    test('القيم المطلوبة', () {
      expect(Num.format(0), '0');
      expect(Num.format(5), '5');
      expect(Num.format(280), '280');
      expect(Num.format(1600), '1${nb}600');
      expect(Num.format(12500), '12${nb}500');
      expect(Num.format(1234567), '1${nb}234${nb}567');
      expect(Num.format(-1600), '$lrm-1${nb}600');
      expect(Money.format(1600), '1${nb}600 دج');
      expect(Money.format(-1600), '$lrm-1${nb}600 دج');
    });

    test('الأرقام من 0 إلى 9 فقط، وفاصل الآلاف لا ينكسر', () {
      for (final v in [0, 5, 280, 1600, 12500, 1234567, -1600]) {
        final text = Num.format(v);
        expect(RegExp('^$lrm?-?[0-9$nb]+\$').hasMatch(text), isTrue);
        expect(
          text.contains(' '),
          isFalse,
          reason: 'لا مسافة عادية داخل العدد',
        );
      }
    });

    test('المبلغ بإشارته', () {
      expect(Money.signed(1600), '$lrm+1${nb}600 دج');
      expect(Money.signed(-1600), '$lrm-1${nb}600 دج');
    });

    test('حقول الإدخال تقبل الفاصل والأرقام العربية', () {
      expect(Num.tryParse('1600'), 1600);
      expect(Num.tryParse(' 1 600 '), 1600);
      expect(Num.tryParse('1${nb}600'), 1600);
      expect(Num.tryParse(Num.format(1234567)), 1234567);
      expect(Num.tryParse(Num.format(-1600)), -1600);
      expect(Num.tryParse('١٦٠٠'), 1600);
      expect(Num.tryParse('۱۲ ۵۰۰'), 12500);
      expect(Num.tryParse('\u{2212}50'), -50);
      expect(Num.tryParse(''), isNull);
      expect(Num.tryParse('أ1'), isNull);
    });
  });
}
