import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late Directory dir;
  late AttendanceWorkbookService service;

  setUp(() async {
    env = TestEnv();
    dir = Directory.systemTemp.createTempSync('attendance_workbook_');
    service = AttendanceWorkbookService(
      db: env.db,
      grids: GroupGridQueries(env.db),
      preferences: DevicePreferences(env.db),
      debounce: const Duration(milliseconds: 20),
    );
    await env.subject();
    await env.teacher();
    await env.group();
    await env.student();
    await env.student(id: 's2');
    await env.enroll(id: 'e1', studentId: 's1');
    await env.enroll(id: 'e2', studentId: 's2');
  });

  tearDown(() async {
    await service.dispose();
    await env.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> session(
    String id, {
    String group = 'g1',
    int cycle = 1,
    String date = '2026-11-07',
    String status = 'normal',
  }) => env.db
      .into(env.db.sessions)
      .insert(
        SessionsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          groupId: group,
          cycleNumber: cycle,
          date: date,
          startMinutes: 600,
          endMinutes: 690,
          status: Value(status),
        ),
      );

  Future<void> mark(
    String sessionId,
    String studentId,
    String status, {
    int stamp = 1,
  }) => env.db
      .into(env.db.attendance)
      .insertOnConflictUpdate(
        AttendanceCompanion.insert(
          id: 'a-$sessionId-$studentId',
          createdAt: 1,
          updatedAt: stamp,
          sessionId: sessionId,
          studentId: studentId,
          status: status,
          method: 'manual',
        ),
      );

  File sheetFile(String name) => File('${dir.path}/$name');

  Sheet readSheet(File file) =>
      Excel.decodeBytes(file.readAsBytesSync()).tables['الحضور']!;

  String text(Sheet sheet, int column, int row) =>
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row))
          .value
          ?.toString() ??
      '';

  group('الإعداد', () {
    test('دون مجلد لا يُكتب شيء', () async {
      await session('a');
      final report = await service.sync();
      expect(report.written, 0);
      expect(dir.listSync(), isEmpty);
    });

    test('ضبط المجلد يكتب ورقة كل شهر لكل فوج، وإيقافه يوقف الكتابة', () async {
      await env.group(id: 'g2', number: 2);
      await session('a');
      await session('b', cycle: 2, date: '2026-12-07');
      await session('c', group: 'g2', date: '2026-11-08');
      await service.setFolder(dir.path);
      final report = await service.sync();
      expect(report.written, 3);
      expect(report.error, isNull);
      expect(sheetFile('رياضيات-فوج1/الشهر-01.xlsx').existsSync(), isTrue);
      expect(sheetFile('رياضيات-فوج1/الشهر-02.xlsx').existsSync(), isTrue);
      expect(sheetFile('رياضيات-فوج2/الشهر-01.xlsx').existsSync(), isTrue);

      await service.setFolder(null);
      await session('d', date: '2026-11-14');
      expect((await service.sync()).written, 0);
      expect(await service.folder(), isNull);
    });

    test('مجلد لا يُكتب فيه يرمي استثناء ولا يُضبط', () async {
      final file = File('${dir.path}/blocker')..writeAsStringSync('x');
      await expectLater(
        service.setFolder('${file.path}/sub'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await service.folder(), isNull);
    });
  });

  group('المحتوى', () {
    test('صف لكل تلميذ وعمود لكل حصة بحالته ومجاميعه', () async {
      await session('a');
      await session('b', date: '2026-11-10');
      await session('c', date: '2026-11-14', status: 'cancelled');
      await mark('a', 's1', 'present');
      await mark('b', 's1', 'absent');
      await mark('a', 's2', 'excused');
      await service.setFolder(dir.path);
      await service.sync();

      final sheet = readSheet(sheetFile('رياضيات-فوج1/الشهر-01.xlsx'));
      expect(sheet.isRTL, isTrue);
      expect(text(sheet, 0, 0), contains('الفوج 1'));
      expect(text(sheet, 0, 1), contains('الأستاذ t1'));
      // الترويسة: الرقم، الاسم، ثلاث حصص، ثم المجاميع.
      expect(text(sheet, 1, 3), 'اسم التلميذ');
      expect(text(sheet, 2, 3), contains('2026-11-07'));
      expect(text(sheet, 4, 3), contains('ملغاة'));
      expect(text(sheet, 5, 3), 'حاضر');
      // تلميذ 1: حاضر ثم غائب؛ تلميذ 2: برخصة ثم لا شيء.
      expect(text(sheet, 1, 4), contains('s1'));
      expect(text(sheet, 2, 4), 'ح');
      expect(text(sheet, 3, 4), 'غ');
      expect(text(sheet, 5, 4), '1');
      expect(text(sheet, 6, 4), '1');
      expect(text(sheet, 2, 5), 'ر');
      expect(text(sheet, 7, 5), '1');
      // عدد الحاضرين في كل حصة.
      expect(text(sheet, 1, 6), 'عدد الحاضرين');
      expect(text(sheet, 2, 6), '1');
      expect(text(sheet, 3, 6), '0');
    });

    test('التلميذ الذي غادر الفوج وله حضور يظهر مع «غادر»', () async {
      await env.student(id: 's3');
      await env.enroll(id: 'e3', studentId: 's3');
      await (env.db.update(env.db.groupStudents)
            ..where((g) => g.id.equals('e3')))
          .write(const GroupStudentsCompanion(leftAt: Value(5)));
      await session('a');
      await mark('a', 's3', 'present');
      await service.setFolder(dir.path);
      await service.sync();
      final sheet = readSheet(sheetFile('رياضيات-فوج1/الشهر-01.xlsx'));
      final names = [for (var r = 4; r < 7; r++) text(sheet, 1, r)];
      expect(names.any((n) => n.contains('s3') && n.contains('غادر')), isTrue);
    });
  });

  group('التحديث الفوري', () {
    test('تغيير حضور يعيد كتابة شهره وحده، وما لم يتغير لا يُكتب', () async {
      await session('a');
      await session('b', cycle: 2, date: '2026-12-07');
      await mark('a', 's1', 'present', stamp: 100);
      await service.setFolder(dir.path);
      expect((await service.sync()).written, 2);
      final second = sheetFile('رياضيات-فوج1/الشهر-02.xlsx');
      final secondBefore = second.lastModifiedSync();

      // لا تغيير: لا كتابة.
      expect((await service.sync()).written, 0);

      await mark('a', 's1', 'absent', stamp: 5000000000000);
      final report = await service.sync();
      expect(report.written, 1);
      expect(second.lastModifiedSync(), secondBefore);
      final sheet = readSheet(sheetFile('رياضيات-فوج1/الشهر-01.xlsx'));
      expect(text(sheet, 2, 4), 'غ');
    });

    test('إضافة تلميذ إلى الفوج تحدّث كل أشهره', () async {
      await session('a');
      await session('b', cycle: 2, date: '2026-12-07');
      await service.setFolder(dir.path);
      await service.sync();
      await env.student(id: 's9');
      await env.db
          .into(env.db.groupStudents)
          .insert(
            GroupStudentsCompanion.insert(
              id: 'e9',
              createdAt: 1,
              updatedAt: 5000000000000,
              groupId: 'g1',
              studentId: 's9',
              joinedAt: 1,
              monthlyPrice: 2000,
            ),
          );
      final report = await service.sync();
      expect(report.written, greaterThanOrEqualTo(1));
      final sheet = readSheet(sheetFile('رياضيات-فوج1/الشهر-01.xlsx'));
      expect(
        [for (var r = 4; r < 7; r++) text(sheet, 1, r)]
            .any((n) => n.contains('s9')),
        isTrue,
      );
    });

    test('إعادة ترقيم الفوج تنقل الملف وتحذف القديم', () async {
      await session('a');
      await service.setFolder(dir.path);
      await service.sync();
      expect(sheetFile('رياضيات-فوج1/الشهر-01.xlsx').existsSync(), isTrue);
      await (env.db.update(
        env.db.groups,
      )..where((g) => g.id.equals('g1'))).write(
        const GroupsCompanion(
          number: Value(5),
          updatedAt: Value(5000000000000),
        ),
      );
      await service.sync();
      expect(sheetFile('رياضيات-فوج5/الشهر-01.xlsx').existsSync(), isTrue);
      expect(sheetFile('رياضيات-فوج1/الشهر-01.xlsx').existsSync(), isFalse);
    });

    test('المتابعة تكتب بعد التغيير تلقائياً بلا استدعاء sync', () async {
      await session('a');
      await service.setFolder(dir.path);
      await service.sync();
      service.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await mark(
        'a',
        's2',
        'present',
        stamp: DateTime.now().millisecondsSinceEpoch,
      );
      final file = sheetFile('رياضيات-فوج1/الشهر-01.xlsx');
      for (var i = 0; i < 100; i++) {
        final sheet = readSheet(file);
        if (text(sheet, 2, 5) == 'ح') break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(text(readSheet(file), 2, 5), 'ح');
    });

    test('ملف مقفول أو فشل الكتابة لا يُفقد: يُعاد لاحقاً', () async {
      await session('a');
      await service.setFolder(dir.path);
      // ملف باسم المجلد الفرعي يمنع إنشاءه.
      File('${dir.path}/رياضيات-فوج1').writeAsStringSync('x');
      final failed = await service.sync();
      expect(failed.error, isNotNull);
      expect(failed.written, 0);
      File('${dir.path}/رياضيات-فوج1').deleteSync();
      final ok = await service.sync();
      expect(ok.error, isNull);
      expect(ok.written, 1);
    });
  });
}
