import 'dart:io';

import 'package:admin/screens/drive_sheets.dart';
import 'package:admin/screens/group_sheet_collector.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

/// بلا واجهة: الرفع يكتب ملفات حقيقية، ومنطقة اختبار الواجهة الوهمية لا تُكمل الكتابة على القرص.
void main() {
  late AppDatabase db;
  late SyncWriter writer;
  late Directory staging;
  late DriveSheetsUploader sheets;
  late String groupId;
  var now = DateTime(2026, 12, 11, 9);
  var ids = 0;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'u1', userName: 'المدير'),
      idGenerator: () => 'id-${++ids}',
    );
    staging = await Directory.systemTemp.createTemp('drive_sheets_test');
    await db
        .into(db.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'math',
            createdAt: 1,
            updatedAt: 1,
            name: 'رياضيات',
            monthlyPrice: const Value(2000),
          ),
        );
    await db
        .into(db.teachers)
        .insert(
          TeachersCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 1,
            name: 'كمال',
            phone: '0660000001',
            email: 't1@school.local',
            qrCode: 'T-t1',
            ratePerStudent: const Value(800),
          ),
        );
    await db
        .into(db.teacherSubjects)
        .insert(
          TeacherSubjectsCompanion.insert(
            teacherId: 't1',
            subjectId: 'math',
            updatedAt: 1,
          ),
        );
    final cycles = CycleService(db, writer);
    final groups = GroupService(db, writer, ScheduleService(db), cycles);
    final group = await groups.create(
      subjectId: 'math',
      teacherId: 't1',
      slots: const [
        GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690),
      ],
      startDate: '2026-11-07',
    );
    groupId = group.id;
    await db
        .into(db.students)
        .insert(
          StudentsCompanion.insert(
            id: 's1',
            createdAt: 1,
            updatedAt: 1,
            firstName: 'أحمد',
            lastName: 'بن علي',
            parentPhone: '0550123456',
            qrCode: 'S-s1',
          ),
        );
    final dues = DuesService(db, writer);
    await EnrolmentService(
      db,
      writer,
      dues,
      cycles,
    ).enrol(studentId: 's1', groupId: groupId);
    sheets = DriveSheetsUploader(
      groups: groups,
      grids: GroupGridQueries(db, cycles: cycles, dues: dues),
      collector: GroupSheetCollector(
        settings: SettingsService(db, writer),
        payouts: PayoutService(db, writer, dues),
        dues: dues,
      ),
      preferences: DevicePreferences(db),
      queue: DriveQueueService(db, writer, stagingDirectory: staging),
      fontData: () =>
          File('../../packages/ui/assets/fonts/Cairo.ttf').readAsBytes(),
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
    await staging.delete(recursive: true);
  });

  Future<List<UploadQueueRow>> rows() => db.select(db.uploadQueue).get();

  test('ورقة كل فوج PDF في طابور Drive، ولا تُعاد إلا إذا تغيّرت', () async {
    expect(await sheets.run(), 1);
    final first = await rows();
    expect(first.single.kind, DriveUploadKind.attendanceSheets.code);
    expect(first.single.remotePath, 'أوراق الحضور/فوج 1 - رياضيات.pdf');
    final pdf = await File(first.single.localPath).readAsBytes();
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');

    // لا تغيير: لا ورقة جديدة ولو مرّت ساعة.
    now = now.add(const Duration(hours: 1));
    expect(await sheets.run(), 0);

    // حضور جديد يغيّر الورقة: نسخة جديدة بالمسار نفسه.
    final session =
        await (db.select(db.sessions)
              ..where((s) => s.groupId.equals(groupId))
              ..orderBy([(s) => OrderingTerm(expression: s.date)])
              ..limit(1))
            .getSingle();
    final attendance = AttendanceService(
      db,
      writer,
      CycleService(db, writer),
      DuesService(db, writer),
    );
    await attendance.mark(
      sessionId: session.id,
      studentId: 's1',
      status: AttendanceStatus.present,
    );
    expect(await sheets.run(), 1);

    // تصحيح وقت دخوله وحده يغيّر الورقة أيضاً.
    now = now.add(const Duration(hours: 1));
    await attendance.mark(
      sessionId: session.id,
      studentId: 's1',
      status: AttendanceStatus.present,
      enteredAt: DateKey.parse(session.date)
          .add(Duration(minutes: session.startMinutes + 5)),
    );
    expect(await sheets.run(), 1);
    expect((await rows()).map((r) => r.remotePath).toSet(), {
      'أوراق الحضور/فوج 1 - رياضيات.pdf',
    });

    // «رفع أوراق الحضور الآن» يعيد البناء ولو لم يتغيّر شيء.
    now = now.add(const Duration(hours: 1));
    expect(await sheets.run(force: true), 1);
  });

  test('الإيقاف يُحفظ على الجهاز', () async {
    expect(await sheets.isEnabled(), isTrue);
    await sheets.setEnabled(false);
    expect(await sheets.isEnabled(), isFalse);
    await sheets.setEnabled(true);
    expect(await sheets.isEnabled(), isTrue);
  });

  test('اسم الملف ثابت لكل فوج وبلا محارف ممنوعة', () async {
    final item = (await GroupService(
      db,
      writer,
      ScheduleService(db),
      CycleService(db, writer),
    ).watchAll().first).single;
    expect(DriveSheetsUploader.fileNameFor(item), 'فوج 1 - رياضيات.pdf');
  });

  test(
    'الورقة: غياب عن حصة غير مدفوعة خانة فارغة، ويظهر «غ» بعد الدفع',
    () async {
      final sessions =
          await (db.select(db.sessions)
                ..where((s) => s.groupId.equals(groupId))
                ..orderBy([(s) => OrderingTerm(expression: s.date)]))
              .get();
      Future<void> mark(int i, AttendanceStatus status) => db
          .into(db.attendance)
          .insert(
            AttendanceCompanion.insert(
              id: 'a$i',
              createdAt: 1,
              updatedAt: 1,
              sessionId: sessions[i].id,
              studentId: 's1',
              status: status.code,
              method: 'manual',
            ),
          );
      await mark(0, AttendanceStatus.absent);
      await mark(1, AttendanceStatus.present);
      final cycles = CycleService(db, writer);
      final dues = DuesService(db, writer);
      final grids = GroupGridQueries(db, cycles: cycles, dues: dues);
      final collector = GroupSheetCollector(
        settings: SettingsService(db, writer),
        payouts: PayoutService(db, writer, dues),
        dues: dues,
      );
      Future<List<String>> marks() async =>
          (await collector.collect((await grids.load(groupId))!))
              .rows
              .single
              .marks;

      // لم يدفع: غيابه فراغ، وحضوره «ح».
      expect((await marks()).take(2), ['', 'ح']);

      // دفع الشهر: يظهر غيابه.
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: 'p1',
              createdAt: 1,
              updatedAt: 1,
              studentId: 's1',
              type: PaymentType.month.code,
              groupId: Value(groupId),
              cycleNumber: const Value(1),
              amount: 2000,
              receivedBy: 'u1',
              receiptNumber: 'A-000001',
            ),
          );
      expect((await marks()).take(2), ['غ', 'ح']);
    },
  );
}
