import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// تسجيل حضور عدة تلاميذ من قسم دفعة واحدة، ومسح بطاقاتهم من ورقة الأستاذ.
void main() {
  late TestEnv env;
  late ClassAttendanceService attendance;
  late String sessionId;

  // حصة الأحد 2026-11-15 من 08:00 إلى 09:00.
  Future<void> build(int students) async {
    env = TestEnv();
    attendance = ClassAttendanceService(env.db, env.writer);
    await env.db
        .into(env.db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'l1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 1,
          ),
        );
    await env.subject();
    await env.teacher();
    await env.db
        .into(env.db.schoolClasses)
        .insert(
          SchoolClassesCompanion.insert(
            id: 'c1',
            createdAt: 1,
            updatedAt: 1,
            levelId: 'l1',
            name: 'أ',
          ),
        );
    await env.db
        .into(env.db.classPeriods)
        .insert(
          ClassPeriodsCompanion.insert(
            id: 'p1',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            weekday: DateTime.sunday,
            startMinutes: 480,
            endMinutes: 540,
            subjectId: 'sub',
            teacherId: 't1',
          ),
        );
    await env.db.transaction(() async {
      for (var i = 1; i <= students; i++) {
        await env.student(id: 's$i');
        await env.db
            .into(env.db.classStudents)
            .insert(
              ClassStudentsCompanion.insert(
                id: 'cs$i',
                createdAt: 1,
                updatedAt: 1,
                classId: 'c1',
                studentId: 's$i',
                joinedAt: 1,
              ),
            );
      }
    });
    sessionId = await attendance.sessionFor('p1', '2026-11-15');
    env.time = DateTime(2026, 11, 15, 8, 20).millisecondsSinceEpoch;
  }

  setUp(() => build(4));
  tearDown(() => env.close());

  Future<Map<String, ClassAttendanceRow>> rows() async => {
    for (final row in await env.db.select(env.db.classAttendance).get())
      if (row.deletedAt == null) row.studentId: row,
  };

  test('دفعة واحدة، وتراجع واحد عنها', () async {
    await attendance.mark(sessionId, 's1', AttendanceStatus.absent);
    final result = await attendance.markMany(sessionId, [
      's1',
      's2',
      's3',
      'x',
    ], AttendanceStatus.present);
    expect(result.recorded, 3);
    expect(result.missing, 1);
    expect(result.enteredAt, isNull);
    expect((await rows()).values.map((r) => r.status).toSet(), {'present'});
    expect((await rows())['s2']!.markedBy, 'u1');
    expect((await rows())['s2']!.method, 'manual');

    final again = await attendance.markMany(sessionId, [
      's1',
      's2',
    ], AttendanceStatus.present);
    expect(again.recorded, 0);
    expect(again.unchanged, 2);

    final undo = UndoService(env.db, env.writer);
    expect((await undo.watchLatest().first)!.changeCount, 3);
    expect((await undo.undoLatest()).undone, isTrue);
    expect((await rows()).keys, ['s1']);
    expect((await rows())['s1']!.status, 'absent');
  });

  test('الباقون: من سُجّل لا يُلمس، ويعود من تُراجع عنه', () async {
    await attendance.mark(sessionId, 's1', AttendanceStatus.excused);
    expect(await attendance.markRest(sessionId, AttendanceStatus.present), 3);
    expect((await rows())['s1']!.status, 'excused');
    expect(await attendance.markRest(sessionId, AttendanceStatus.present), 0);
    await UndoService(env.db, env.writer).undoLatest();
    expect(await rows(), hasLength(1));
    expect(await attendance.markRest(sessionId, AttendanceStatus.absent), 3);
    expect(await rows(), hasLength(4));
  });

  test('تصحيح الغياب يلغي رسالته التي لم تُرسل وحدها', () async {
    env.time = DateTime(2026, 11, 15, 9).millisecondsSinceEpoch;
    await attendance.closeDueSessions(DateTime(2026, 11, 15, 9));
    await attendance.markMany(sessionId, [
      's1',
      's2',
    ], AttendanceStatus.present);
    final messages = {
      for (final m in await env.db.select(env.db.smsQueue).get())
        m.eventKey!.split(':').last: m.status,
    };
    expect(messages, {
      's1': 'cancelled',
      's2': 'cancelled',
      's3': 'pending',
      's4': 'pending',
    });
  });

  test('حصة ملغاة: مرفوض', () async {
    await attendance.cancelSession(sessionId);
    await expectLater(
      attendance.markMany(sessionId, ['s1'], AttendanceStatus.present),
      throwsA(isA<ValidationException>()),
    );
    await expectLater(
      attendance.scanCard(sessionId, 'S-s1'),
      throwsA(isA<ValidationException>()),
    );
    expect(await rows(), isEmpty);
  });

  test('مسح البطاقة: حاضر بالمسح دون تأخر، ثم مسجَّل من قبل', () async {
    final first = await attendance.scanCard(sessionId, 'S-s1');
    expect(first.outcome, CardScanOutcome.present);
    expect(first.name, 'تلميذ s1');
    expect(first.enteredAt, isNull);
    final row = (await rows())['s1']!;
    expect(row.method, 'qr');
    expect(row.lateMinutes, 0);
    expect(
      (await attendance.scanCard(sessionId, 'S-s1')).outcome,
      CardScanOutcome.alreadyPresent,
    );
    await env.student(id: 'other');
    expect(
      (await attendance.scanCard(sessionId, 'S-other')).outcome,
      CardScanOutcome.notInSession,
    );
    expect(
      (await attendance.scanCard(sessionId, 'T-ABCDEFGHJK')).outcome,
      CardScanOutcome.notStudent,
    );
    expect(await rows(), hasLength(1));
  });

  test('500 تلميذ في أقل من ثانيتين', () async {
    await env.close();
    await build(500);
    final watch = Stopwatch()..start();
    final result = await attendance.markMany(sessionId, [
      for (var i = 1; i <= 500; i++) 's$i',
    ], AttendanceStatus.present);
    watch.stop();
    expect(result.recorded, 500);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
