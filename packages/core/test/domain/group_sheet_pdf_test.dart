import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

Uint8List cairo() => File('../ui/assets/fonts/Cairo.ttf').readAsBytesSync();

void main() {
  GroupSheetData data(int students) => GroupSheetData(
    schoolName: 'مدرسة النجاح',
    title: 'رياضيات · الفوج 1',
    subtitle: 'كمال · السبت 10:00',
    cycleNumber: 2,
    sessionLabels: [for (var i = 1; i <= 8; i++) '$i\n0$i/11'],
    rows: [
      for (var i = 0; i < students; i++)
        GroupSheetRow(
          name: 'تلميذ $i',
          marks: const ['ح', 'غ', 'ر', 'ح', '', '', '', ''],
          paidSessions: const {0, 1, 2, 3},
          present: 2,
          paid: 1000,
          teacherAmount: 380,
          note: i == 0 ? 'مجاني' : '',
        ),
    ],
    paidTotal: 1000 * students,
    teacherTotal: 380 * students,
    teacherPending: 120,
    dateText: '2026-11-29 10:00',
  );

  test('بايتات الورقة ثابتة لنفس البيانات (شرط عدم تكرار رفعها إلى Drive)', () async {
    Future<Uint8List> build(GroupSheetData d, String day) =>
        GroupSheetPdf.build(d, fontData: cairo(), stableDate: day);
    final first = await build(data(5), '2026-11-29');
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final second = await build(data(5), '2026-11-29');
    expect(second, first);
    final other = await build(data(5).withDateText('2026-11-30'), '2026-11-30');
    expect(other, isNot(first));
  });

  test('ورقة الفوج: PDF صالح بمقاس A4 أفقياً', () async {
    final bytes = await GroupSheetPdf.build(data(12), fontData: cairo());
    final text = latin1.decode(bytes, allowInvalid: true);
    expect(text.startsWith('%PDF-'), isTrue);
    final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
        .firstMatch(text)!;
    expect(
      double.parse(box.group(1)!),
      greaterThan(double.parse(box.group(2)!)),
    );
  });

  test('فوج كبير يمتد على أكثر من صفحة', () async {
    final bytes = await GroupSheetPdf.build(data(80), fontData: cairo());
    final text = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, greaterThan(1));
  });

  test('حق المدير ما دفعه التلاميذ ناقص حق الأستاذ', () {
    expect(data(3).adminTotal, 3000 - 1140);
  });

  test('نسخة الأستاذ: حقه وحده، PDF صالح', () async {
    final copy = data(12).teacherCopy();
    expect(copy.forTeacher, isTrue);
    expect(data(12).forTeacher, isFalse);
    expect(copy.teacherTotal, 380 * 12);
    final bytes = await GroupSheetPdf.build(copy, fontData: cairo());
    expect(
      latin1.decode(bytes, allowInvalid: true).startsWith('%PDF-'),
      isTrue,
    );
  });
}
