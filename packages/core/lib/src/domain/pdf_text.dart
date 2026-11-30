import 'package:pdf/widgets.dart' as pw;

import 'money.dart';

/// جزء من نص: عدد أو غيره.
typedef PdfTextPart = ({String text, bool number});

/// نص PDF عربي تبقى أعداده بترتيبها الصحيح (R21).
///
/// مكتبة PDF ترتّب السطر العربي كلمةً كلمة من اليمين بعد أن تحوّل كل مسافة (ومنها فاصل الآلاف غير
/// المنقسم) إلى مسافة عادية، فينقلب `1 600` إلى `600 1`، وكذلك أرقام الهاتف المفصولة بمسافات.
/// هنا يُقتطع كل عدد من النص ويُرسم كتلة واحدة من اليسار إلى اليمين على خط النص نفسه، ويبقى
/// باقي النص عربياً من اليمين. علامات الاتجاه التي لا يحويها الخط تُحذف فلا تظهر مربعات.
abstract final class PdfText {
  /// عدد: أرقام مع فواصلها (الآلاف، `/` للتاريخ، `:` للوقت، النقطة والفاصلة)، وعلامة السالب،
  /// والنسبة المئوية، ومسافة بين مجموعات رقم هاتف. لا يُقتطع رقم ملتصق بحرف لاتيني (رمز
  /// بطاقة مثل `S-SAMIR00001` يبقى كتلة لاتينية واحدة).
  static final RegExp number = RegExp(
    '(?<![A-Za-z0-9_\\-])[-\u{2212}]?\\d(?:[\\d/:.,%\u{00A0}\u{202F}]|[- ](?=\\d))*(?![A-Za-z0-9])',
  );

  /// يقسم [text] إلى أجزاء أعداد وأجزاء نص.
  static List<PdfTextPart> parts(String text) {
    final clean = Num.stripMarks(text);
    final parts = <PdfTextPart>[];
    var last = 0;
    for (final m in number.allMatches(clean)) {
      if (m.start > last) {
        parts.add((text: clean.substring(last, m.start), number: false));
      }
      parts.add((text: m.group(0)!, number: true));
      last = m.end;
    }
    if (last < clean.length) {
      parts.add((text: clean.substring(last), number: false));
    }
    return parts;
  }

  /// بديل `pw.Text` بالمعاملات نفسها.
  static pw.Widget of(
    String text, {
    pw.TextStyle? style,
    pw.TextAlign? textAlign,
    pw.TextDirection? textDirection,
    bool? softWrap,
    int? maxLines,
    pw.TextOverflow? overflow,
  }) {
    final clean = Num.stripMarks(text);
    pw.Widget plain() => pw.Text(
      clean,
      style: style,
      textAlign: textAlign,
      textDirection: textDirection,
      softWrap: softWrap,
      maxLines: maxLines,
      overflow: overflow,
    );
    if (textDirection == pw.TextDirection.ltr || !number.hasMatch(clean)) {
      return plain();
    }
    return pw.Builder(
      builder: (context) {
        if (pw.Directionality.of(context) == pw.TextDirection.ltr) {
          return plain();
        }
        final merged = pw.Theme.of(context).defaultTextStyle.merge(style);
        final font = merged.font!.getFont(context);
        // يُنزَل العدد بمقدار نزول الخط فيقع خط أساسه على خط أساس النص.
        final drop = -font.descent * merged.fontSize!;
        return pw.RichText(
          textAlign: textAlign,
          softWrap: softWrap,
          maxLines: maxLines,
          overflow: overflow,
          text: pw.TextSpan(
            style: style,
            children: [
              for (final part in parts(clean))
                part.number
                    ? pw.WidgetSpan(
                        baseline: -drop,
                        child: pw.Text(
                          part.text,
                          style: merged,
                          textDirection: pw.TextDirection.ltr,
                        ),
                      )
                    : pw.TextSpan(text: part.text),
            ],
          ),
        );
      },
    );
  }
}
