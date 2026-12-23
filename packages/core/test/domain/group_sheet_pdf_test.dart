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

  test('شرح الورقة يقول كيف يُحسب حق الأستاذ: بالحصة المدفوعة أو بالساعات', () {
    final monthly = data(1);
    final course = GroupSheetData(
      schoolName: monthly.schoolName,
      title: monthly.title,
      subtitle: monthly.subtitle,
      cycleNumber: 1,
      sessionLabels: monthly.sessionLabels,
      rows: monthly.rows,
      paidTotal: 0,
      teacherTotal: 0,
      teacherPending: 0,
      dateText: monthly.dateText,
      hourly: true,
    );
    expect(GroupSheetPdf.legendOf(monthly), contains('عن كل حصة دُفعت'));
    for (final sheet in [
      course,
      course.teacherCopy(),
      course.withRows(const []),
    ]) {
      expect(GroupSheetPdf.legendOf(sheet), contains('ساعات الحصص المنعقدة'));
      expect(GroupSheetPdf.legendOf(sheet), isNot(contains('دُفعت وحضرها')));
    }
  });

  test('فوج كبير يمتد على أكثر من صفحة', () async {
    final bytes = await GroupSheetPdf.build(data(80), fontData: cairo());
    final text = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, greaterThan(1));
  });

  // كانت الورقة ترمي «أكثر من 20 صفحة» في الاختبارات، ويطول رسمها بمربّع عدد الأسطر.
  test('فوج من مئات التلاميذ: كل الأسطر على صفحات متتالية', () async {
    Future<int> pages(int students) async =>
        RegExp(r'/Type\s*/Page\b')
            .allMatches(
              latin1.decode(
                await GroupSheetPdf.build(data(students), fontData: cairo()),
                allowInvalid: true,
              ),
            )
            .length;
    final hundred = await pages(100);
    final many = await pages(700);
    expect(many, greaterThan(20));
    expect(many, greaterThanOrEqualTo((hundred - 1) * 7));
    expect(many, lessThanOrEqualTo(hundred * 7 + 1));
  });

  test('ورقة حضور حصة من مئات التلاميذ: لا تتوقف عند عشرين صفحة', () async {
    final bytes = await AttendancePdf.build(
      AttendanceSheetData(
        schoolName: 'مدرسة النجاح',
        subjectName: 'رياضيات',
        groupNumber: 1,
        teacherName: 'كمال',
        date: '2026-11-14',
        startMinutes: 600,
        endMinutes: 690,
        generatedAt: DateTime(2026, 11, 14, 12),
        rows: [
          for (var i = 0; i < 1000; i++)
            AttendanceSheetRow(
              name: 'تلميذ $i',
              status: AttendanceStatus.present,
              method: AttendanceMethod.manual,
            ),
        ],
      ),
      fontData: cairo(),
    );
    final pages = RegExp(r'/Type\s*/Page\b')
        .allMatches(latin1.decode(bytes, allowInvalid: true))
        .length;
    expect(pages, greaterThan(20));
  });

  test('أوقات الدخول تحت العلامات لا تزيد صفحات الورقة: 12 حصة', () async {
    GroupSheetData sheet(int students, {required bool times}) => GroupSheetData(
      schoolName: 'مدرسة النجاح',
      title: 'رياضيات · الفوج 1',
      subtitle: 'كمال · السبت 10:00',
      cycleNumber: 2,
      sessionLabels: [for (var i = 1; i <= 12; i++) '$i\n10/11\n16:30'],
      rows: [
        for (var i = 0; i < students; i++)
          GroupSheetRow(
            name: 'تلميذ $i',
            marks: [for (var s = 0; s < 12; s++) s.isEven ? 'ح' : 'غ'],
            times: times
                ? [for (var s = 0; s < 12; s++) s.isEven ? '16:0${s ~/ 2}' : '']
                : const [],
            paidSessions: const {0, 1, 2, 3},
            present: 6,
            paid: 1000,
            teacherAmount: 380,
          ),
      ],
      paidTotal: 1000 * students,
      teacherTotal: 380 * students,
      teacherPending: 0,
      dateText: '2026-11-29 10:00',
    );
    int pages(List<int> bytes) =>
        RegExp(r'/Type\s*/Page\b')
            .allMatches(latin1.decode(bytes, allowInvalid: true))
            .length;
    for (final students in [12, 20, 40]) {
      final plain = await GroupSheetPdf.build(
        sheet(students, times: false),
        fontData: cairo(),
      );
      final timed = await GroupSheetPdf.build(
        sheet(students, times: true),
        fontData: cairo(),
      );
      expect(pages(timed), pages(plain), reason: '$students');
      // الأوقات مرسومة فعلاً.
      expect(timed.length, greaterThan(plain.length));
    }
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
