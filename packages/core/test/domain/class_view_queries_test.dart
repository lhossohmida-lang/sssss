import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// قراءات تطبيقي الأستاذ والوليّ للأقسام: حصص اليوم والبرنامج والحضور والرسوم.
void main() {
  late TestEnv env;
  late ClassService classes;
  late ClassAttendanceService attendance;
  late ClassViewQueries views;
  late String classA;
  late String sunday;

  setUp(() async {
    env = TestEnv();
    classes = ClassService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      clock: () => DateTime(2026, 11, 1),
    );
    attendance = ClassAttendanceService(env.db, env.writer);
    views = ClassViewQueries(env.db);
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
    await env.teacher(id: 't1');
    await env.teacher(id: 't2');
    await env.room(id: 'r1');
    await env.student(id: 's1');
    await env.student(id: 's2');
    classA = await classes.create(levelId: 'l1', name: 'أ', roomId: 'r1');
    await classes.addStudent(classA, 's1');
    await classes.addStudent(classA, 's2');
    sunday = await classes.addPeriod(
      classId: classA,
      weekday: DateTime.sunday,
      startMinutes: 600,
      endMinutes: 660,
      subjectId: 'sub',
      teacherId: 't1',
    );
    await classes.addPeriod(
      classId: classA,
      weekday: DateTime.sunday,
      startMinutes: 480,
      endMinutes: 540,
      subjectId: 'sub',
      teacherId: 't2',
    );
    await classes.addPeriod(
      classId: classA,
      weekday: DateTime.thursday,
      startMinutes: 480,
      endMinutes: 540,
      subjectId: 'sub',
      teacherId: 't1',
    );
  });

  tearDown(() => env.close());

  test('أقسام الأستاذ: ما يدرّس فيه حصة على الأقل', () async {
    expect((await classes.watchAll(teacherId: 't1').first).map((c) => c.id), [
      classA,
    ]);
    expect(await classes.watchAll(teacherId: 'nobody').first, isEmpty);
  });

  test('حصص يوم الأستاذ: حصته فقط، وتظهر للبديل وتُعدّ الحضور', () async {
    var day = await views.watchTeacherDay('t1', '2026-11-01').first;
    expect(day, hasLength(1));
    expect(day.single.sessionId, isNull);
    expect(day.single.rosterSize, 2);
    expect(day.single.unmarked, 2);
    expect(day.single.className, '1 متوسط - أ');

    final session = await attendance.sessionFor(sunday, '2026-11-01');
    await attendance.mark(session, 's1', AttendanceStatus.present);
    await attendance.mark(session, 's2', AttendanceStatus.absent);
    day = await views.watchTeacherDay('t1', '2026-11-01').first;
    expect(day.single.sessionId, session);
    expect(
      (day.single.present, day.single.absent, day.single.unmarked),
      (1, 1, 0),
    );

    await attendance.setTeacherStatus(
      session,
      ClassTeacherStatus.substitute,
      substituteId: 't2',
    );
    final t2 = await views.watchTeacherDay('t2', '2026-11-01').first;
    expect(t2.map((d) => d.startMinutes), [480, 600]);
    expect(t2.last.actualTeacherId, 't2');
    // الاثنين بلا حصص.
    expect(await views.watchTeacherDay('t1', '2026-11-02').first, isEmpty);
  });

  test('الوليّ: حصص قسم ابنه اليوم بحاله، وبرنامجه من الأحد', () async {
    final session = await attendance.sessionFor(sunday, '2026-11-01');
    await attendance.mark(session, 's1', AttendanceStatus.excused);
    final day = await views.watchStudentDay('s1', '2026-11-01').first;
    expect(day.map((d) => d.startMinutes), [480, 600]);
    expect(day.last.myStatus, AttendanceStatus.excused);
    expect(day.first.myStatus, isNull);

    final week = await views.watchStudentWeek('s1').first;
    expect(week.map((w) => w.period.weekday), [
      DateTime.sunday,
      DateTime.sunday,
      DateTime.thursday,
    ]);
    expect(week.first.className, '1 متوسط - أ');

    final records = await views.watchStudentAttendance('s1').first;
    expect(records.single.status, AttendanceStatus.excused);
    expect(await views.watchStudentDay('nobody', '2026-11-01').first, isEmpty);
  });

  test('رسوم التلميذ في كل أقسامه وملخصها', () async {
    final fees = ClassFeeService(
      env.db,
      env.writer,
      clock: () => DateTime(2026, 11, 20),
    );
    final fee = await fees.addFeePeriod(
      classId: classA,
      studentId: 's1',
      fromDate: '2026-11-01',
      toDate: '2026-11-30',
      amount: 3000,
    );
    await fees.pay(fee, 1000);
    final items = await fees.watchForStudent('s1').first;
    expect(items.single.remaining, 2000);
    final status = fees.summarize(items, graceDays: 7);
    expect(status.state, ClassFeeState.late);
    expect(status.owed, 2000);
  });
}
