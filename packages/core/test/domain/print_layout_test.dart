import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

Uint8List cairo() => File('../ui/assets/fonts/Cairo.ttf').readAsBytesSync();

String pdfText(Uint8List bytes) => latin1.decode(bytes, allowInvalid: true);

int pages(Uint8List bytes) =>
    RegExp(r'/Type\s*/Page\b').allMatches(pdfText(bytes)).length;

({double w, double h}) mediaBox(Uint8List bytes) {
  final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
      .firstMatch(pdfText(bytes))!;
  return (w: double.parse(box.group(1)!), h: double.parse(box.group(2)!));
}

const double mm = 72 / 25.4;

void main() {
  group('التصميم', () {
    test('التصاميم الافتراضية: عناصر بمعرّفات فريدة داخل الورقة', () {
      for (final kind in PrintDocKind.values) {
        final layout = PrintLayout.defaultFor(kind);
        final ids = layout.elements.map((e) => e.id).toSet();
        expect(ids, hasLength(layout.elements.length), reason: kind.code);
        for (final e in layout.elements) {
          expect(e.x + e.w, lessThanOrEqualTo(layout.paper.widthMm + 0.01));
          expect(e.y + e.h, lessThanOrEqualTo(layout.paper.heightMm + 0.01));
          if (e.type == PrintElementType.field ||
              e.type == PrintElementType.block) {
            expect(
              PrintLayout.fieldOf(kind, e.key),
              isNotNull,
              reason: '${kind.code}:${e.key}',
            );
          }
        }
      }
    });

    test('يُحفظ ويُقرأ كما هو', () {
      final layout = PrintLayout.defaultFor(PrintDocKind.attendance).copyWith(
        rowsPerPage: 18,
        elements: [
          ...PrintLayout.defaultFor(PrintDocKind.attendance).elements,
          const PrintElement(
            id: 'x',
            type: PrintElementType.text,
            text: 'نص ثابت',
            x: 20,
            y: 30,
            w: 50,
            h: 6,
            fontSize: 13,
            bold: true,
            align: PrintAlign.center,
          ),
        ],
      );
      final back = PrintLayout.tryParse(
        PrintDocKind.attendance,
        layout.encode(),
      )!;
      expect(back.encode(), layout.encode());
      expect(back.rowsPerPage, 18);
      expect(back.paper, PrintPaper.a4Landscape);
      final text = back.elements.last;
      expect(text.text, 'نص ثابت');
      expect(text.bold, isTrue);
      expect(text.align, PrintAlign.center);
    });

    test('نص غير صالح لا يُقرأ تصميماً', () {
      expect(PrintLayout.tryParse(PrintDocKind.teacherPay, null), isNull);
      expect(PrintLayout.tryParse(PrintDocKind.teacherPay, '{'), isNull);
      expect(PrintLayout.tryParse(PrintDocKind.teacherPay, '[1]'), isNull);
    });

    test('العنصر لا يخرج من الورقة', () {
      const e = PrintElement(
        id: 'a',
        type: PrintElementType.line,
        x: 140,
        y: -5,
        w: 300,
        h: 0.2,
      );
      final c = e.clampTo(PrintPaper.a5);
      expect(c.w, 148);
      expect(c.x, 0);
      expect(c.y, 0);
      expect(c.h, PrintElement.minSize);
    });

    test('تغيير المقاس يمدّ العناصر بنسبة الورقتين', () {
      final a5 = PrintLayout.defaultFor(PrintDocKind.studentReceipt);
      final roll = a5.resizedTo(PrintPaper.roll80);
      expect(roll.paper, PrintPaper.roll80);
      final before = a5.elements.firstWhere((e) => e.key == 'school');
      final after = roll.elements.firstWhere((e) => e.key == 'school');
      expect(after.x, closeTo(before.x * 80 / 148, 0.01));
      expect(after.w, closeTo(before.w * 80 / 148, 0.01));
      expect(after.y, closeTo(before.y * 200 / 210, 0.01));
      expect(after.fontSize, lessThan(before.fontSize));
    });

    test('المقاس المخصص محصور بين الحدين', () {
      final paper = PrintPaper.custom(10, 1000);
      expect(paper.widthMm, PrintPaper.minMm);
      expect(paper.heightMm, PrintPaper.maxMm);
      expect(PrintPaper.fromJson(paper.toJson()), paper);
    });
  });

  group('الحفظ', () {
    late TestEnv env;
    late PrintSettingsStore store;
    setUp(() {
      env = TestEnv();
      store = PrintSettingsStore(env.db, env.writer);
    });
    tearDown(() => env.close());

    test('التصميم للمدرسة كلها: يُحفظ ويُعاد للأصل', () async {
      expect(await store.layout(PrintDocKind.studentReceipt), isNull);
      final layout = PrintLayout.defaultFor(PrintDocKind.studentReceipt)
          .resizedTo(PrintPaper.a6);
      await store.saveLayout(layout);
      final saved = await store.layout(PrintDocKind.studentReceipt);
      expect(saved!.paper, PrintPaper.a6);
      // جدول الإعدادات يُزامَن، فيصل التصميم بقية أجهزة المدرسة.
      final outbox = await env.db.select(env.db.outbox).get();
      expect(outbox.map((o) => o.targetTable), contains('settings'));
      await store.resetLayout(PrintDocKind.studentReceipt);
      expect(await store.layout(PrintDocKind.studentReceipt), isNull);
      expect(
        (await store.layoutOrDefault(PrintDocKind.studentReceipt)).paper,
        PrintPaper.a5,
      );
    });

    test('الطابعة لهذا الجهاز وحده', () async {
      expect(await store.printer(PrintDocKind.attendance), isNull);
      await store.savePrinter(
        PrintDocKind.attendance,
        const PrinterChoice(url: 'HP-1', name: 'HP LaserJet', direct: true),
      );
      final choice = await store.printer(PrintDocKind.attendance);
      expect(choice!.name, 'HP LaserJet');
      expect(choice.direct, isTrue);
      expect(await store.printer(PrintDocKind.studentReceipt), isNull);
      await store.savePrinter(PrintDocKind.attendance, null);
      expect(await store.printer(PrintDocKind.attendance), isNull);
    });
  });

  group('الرسم', () {
    ReceiptData receipt() => const ReceiptData(
      schoolName: 'مدرسة النجاح',
      receiptNumber: 'ABC-000123',
      dateText: '2026-11-14 10:30',
      studentName: 'أحمد بن علي',
      description: 'شهر — رياضيات',
      amount: 500,
      remaining: 0,
      receivedByName: 'المدير',
    );

    test('الوصل بتصميم مخصص بمقاس ورق حراري 80 مم', () async {
      final layout = PrintLayout.defaultFor(PrintDocKind.studentReceipt)
          .resizedTo(PrintPaper.roll80);
      final bytes = await ReceiptPdf.build(
        receipt(),
        fontData: cairo(),
        layout: layout,
      );
      expect(pdfText(bytes).startsWith('%PDF-'), isTrue);
      expect(pages(bytes), 1);
      final box = mediaBox(bytes);
      expect(box.w, closeTo(80 * mm, 0.1));
      expect(box.h, closeTo(200 * mm, 0.1));
    });

    test('قيم الوصل: الفارغ لا يُرسم والباقي صفر «مسدَّد»', () {
      final values = ReceiptPdf.layoutValues(receipt()).values;
      expect(values['remaining'], 'مسدَّد بالكامل');
      expect(values['note'], '');
      expect(values['number'], 'ABC-000123');
      expect(
        LayoutPdf.textOf(
          PrintDocKind.studentReceipt,
          const PrintElement(
            id: 'a',
            type: PrintElementType.field,
            key: 'description',
            x: 0,
            y: 0,
            w: 10,
            h: 5,
            showLabel: true,
          ),
          values,
        ),
        'عن: شهر — رياضيات',
      );
    });

    test('وصل الأستاذ بتصميم مخصص يُبقي صفحة التفصيل', () async {
      const data = ReceiptData.teacher(
        schoolName: 'مدرسة النجاح',
        receiptNumber: 'T-00001',
        dateText: '2026-11-14 10:30',
        teacherName: 'كريم',
        description: 'رياضيات · الفوج 1',
        amount: 3000,
        remainingAfter: 0,
        paidByName: 'المدير',
        statement: TeacherStatement(
          cycles: [1],
          students: [(name: 'حصة 2026-11-11 · 1 سا 30 د', amount: 1500)],
          teacher: 1500,
        ),
      );
      final bytes = await ReceiptPdf.build(
        data,
        fontData: cairo(),
        layout: PrintLayout.defaultFor(PrintDocKind.teacherPay),
      );
      expect(pages(bytes), 2);
    });

    test('ورقة الحضور تتوزع على الصفحات بعدد التلاميذ في الصفحة', () async {
      final sheet = GroupSheetData(
        schoolName: 'مدرسة النجاح',
        title: 'رياضيات · الفوج 1',
        subtitle: 'كمال',
        cycleNumber: 1,
        sessionLabels: const ['1', '2'],
        rows: [
          for (var i = 0; i < 23; i++)
            GroupSheetRow(
              name: 'تلميذ $i',
              marks: const ['ح', 'غ'],
              paidSessions: const {0},
              present: 1,
              paid: 1000,
              teacherAmount: 300,
              note: '',
            ),
        ],
        paidTotal: 23000,
        teacherTotal: 6900,
        teacherPending: 0,
        dateText: '2026-11-29 10:00',
      );
      final layout = PrintLayout.defaultFor(PrintDocKind.attendance)
          .copyWith(rowsPerPage: 10);
      final values = GroupSheetPdf.layoutPages(sheet, layout);
      expect(values, hasLength(3));
      expect(values.first.values['page'], '1/3');
      expect(values.first.blocks.keys, ['grid']);
      expect(values.last.blocks.keys, containsAll(['grid', 'totals']));
      final bytes = await GroupSheetPdf.build(
        sheet,
        fontData: cairo(),
        layout: layout,
      );
      expect(pages(bytes), 3);
      final box = mediaBox(bytes);
      expect(box.w, closeTo(297 * mm, 0.1));
    });
  });
}
