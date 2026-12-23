import 'package:admin/screens/group_sheet_collector.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  late AppDatabase db;
  late SyncWriter writer;
  var ids = 0;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'u1', userName: 'المدير'),
      idGenerator: () => 'id-${++ids}',
    );
  });
  tearDown(() => db.close());

  test(
    'عنوان الحصة: رقمها ثم تاريخها ثم وقت بدايتها، ووقت دخول الحاضر',
    () async {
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
      final cycles = CycleService(db, writer);
      final dues = DuesService(db, writer);
      final group = await GroupService(db, writer, ScheduleService(db), cycles)
          .create(
            subjectId: 'math',
            teacherId: 't1',
            slots: const [
              GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690),
            ],
            startDate: '2026-11-07',
          );
      await EnrolmentService(
        db,
        writer,
        dues,
        cycles,
      ).enrol(studentId: 's1', groupId: group.id);
      final attendance = AttendanceService(db, writer, cycles, dues);
      final sessions = await cycles.cycleSessions(group.id, 1);
      await attendance.mark(
        sessionId: sessions[0].id,
        studentId: 's1',
        status: AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 7, 10, 7),
      );
      await attendance.mark(
        sessionId: sessions[1].id,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );

      final data =
          await GroupSheetCollector(
            settings: SettingsService(db, writer),
            payouts: PayoutService(db, writer, dues),
            dues: dues,
          ).collect(
            (await GroupGridQueries(
              db,
              cycles: cycles,
              dues: dues,
            ).load(group.id))!,
          );
      expect(data.sessionLabels.first, '1\n07/11\n10:00');
      expect(data.sessionLabels, hasLength(sessions.length));
      final row = data.rows.single;
      expect(row.times, hasLength(sessions.length));
      expect(row.times.take(3), ['10:07', '', '']);
      expect(row.marks.first, 'ح');
    },
  );
}
