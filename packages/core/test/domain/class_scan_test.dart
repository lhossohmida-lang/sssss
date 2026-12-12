import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// الحضور بالماسح لأقسام المدرسة الخاصة والإغلاق التلقائي (§4.13).
void main() {
  late TestEnv env;
  late ScanService scanner;
  late ClassService classes;
  late ClassAttendanceService attendance;
  late String classId;
  late String first;
  late String second;

  const s1 = 'S-AAAAAAAAAA';
  const s2 = 'S-BBBBBBBBBB';
  const s3 = 'S-CCCCCCCCCC';
  const t2 = 'T-BBBBBBBBBB';

  // الأحد 2026-11-15. فوج الدعم g1 من 10:00 إلى 11:30.
  // حصتا القسم: 08:00–09:00 ثم 09:00–10:00 مع الأستاذ t2.
  DateTime at(int hour, int minute, {int second = 0}) =>
      DateTime(2026, 11, 15, hour, minute, second);

  Future<void> setQr(String table, String id, String qr) => env.db.customUpdate(
    'UPDATE $table SET qr_code = ? WHERE id = ?',
    variables: [Variable<String>(qr), Variable<String>(id)],
  );

  Future<List<ClassAttendanceRow>> rows() =>
      env.db.select(env.db.classAttendance).get();

  Future<ClassSessionRow> session(String id) => (env.db.select(
    env.db.classSessions,
  )..where((s) => s.id.equals(id))).getSingle();

  setUp(() async {
    env = TestEnv();
    scanner = ScanService(
      env.db,
      env.writer,
      CycleService(env.db, env.writer),
      DuesService(env.db, env.writer),
    );
    classes = ClassService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      clock: () => DateTime(2026, 11, 1),
    );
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
    await env.teacher(id: 't1');
    await env.teacher(id: 't2');
    await setQr('teachers', 't2', t2);
    await env.room(id: 'r1');
    await env.group(id: 'g1', teacherId: 't1', roomId: 'r1');
    await env.slot(id: 'sl1', weekday: DateTime.sunday);
    for (final (id, qr) in [('s1', s1), ('s2', s2), ('s3', s3)]) {
      await env.student(id: id);
      await setQr('students', id, qr);
    }
    await env.enroll(id: 'gs1', studentId: 's1');
    classId = await classes.create(levelId: 'l1', name: 'أ', roomId: 'r1');
    Future<String> period(int start) => classes.addPeriod(
      classId: classId,
      weekday: DateTime.sunday,
      startMinutes: start,
      endMinutes: start + 60,
      subjectId: 'sub',
      teacherId: 't2',
    );
    first = await period(480);
    second = await period(540);
    await classes.addStudent(classId, 's2');
    await classes.addStudent(classId, 's3');
    await scanner.loadIndex();
  });

  tearDown(() => env.close());

  test('داخل الهامش: حاضر بالمسح مع القسم والمادة، وتُنشأ الحصة', () async {
    final result = await scanner.scan(s2, now: at(7, 45));
    expect(result.outcome, ScanOutcome.studentOk);
    expect(result.className, 'أ');
    expect(result.subjectName, isNotNull);
    expect(result.roomName, isNotNull);
    expect(result.lateMinutes, 0);
    expect(result.sessionCreated, isTrue);
    expect(result.sessionId, StableId.classSession(first, '2026-11-15'));
    final row = (await rows()).single;
    expect(row.status, 'present');
    expect(row.method, 'qr');
    expect((await session(result.sessionId!)).heldAt, isNotNull);
  });

  test('قبل الهامش بأكثر منه: لا حصة ولا تسجيل', () async {
    final result = await scanner.scan(s2, now: at(7, 20));
    expect(result.outcome, ScanOutcome.studentNoSession);
    expect(await rows(), isEmpty);
    expect(await env.db.select(env.db.classSessions).get(), isEmpty);
  });

  test('متأخر بعد مهلة السماح: يُخزَّن التأخر ويُعاد', () async {
    final result = await scanner.scan(s2, now: at(8, 12));
    expect(result.outcome, ScanOutcome.studentOk);
    expect(result.lateMinutes, 12);
    expect((await rows()).single.lateMinutes, 12);
    final inGrace = await scanner.scan(s3, now: at(8, 4));
    expect(inGrace.lateMinutes, 0);
  });

  test('المسح المكرر: مسجَّل سابقاً دون تغيير', () async {
    await scanner.scan(s2, now: at(8, 0));
    final again = await scanner.scan(s2, now: at(8, 10));
    expect(again.outcome, ScanOutcome.studentAlreadyPresent);
    expect(again.className, 'أ');
    expect((await rows()).single.lateMinutes, 0);
  });

  test('حصتان متتاليتان: يُسجَّل في الجارية ثم في التالية', () async {
    final a = await scanner.scan(s2, now: at(8, 5));
    final b = await scanner.scan(s2, now: at(9, 5));
    expect(a.sessionId, StableId.classSession(first, '2026-11-15'));
    expect(b.sessionId, StableId.classSession(second, '2026-11-15'));
    expect(b.outcome, ScanOutcome.studentOk);
    expect(await rows(), hasLength(2));
  });

  group('تقاطع مع فوج دعم', () {
    setUp(() async {
      await classes.addStudent(classId, 's1');
      await scanner.loadIndex();
    });

    test('حصة القسم أقرب بداية: تُقدَّم ولا تُنشأ حصة الفوج', () async {
      final result = await scanner.scan(s1, now: at(9, 5));
      expect(result.className, 'أ');
      expect(await env.db.select(env.db.sessions).get(), isEmpty);
      expect(await env.db.select(env.db.attendance).get(), isEmpty);
    });

    test('حصة الفوج أقرب: تُسجَّل في الفوج لا في القسم', () async {
      final result = await scanner.scan(s1, now: at(9, 55));
      expect(result.className, isNull);
      expect(result.groupNumber, 1);
      expect(await rows(), isEmpty);
    });

    test('حضر القسم من قبل: الفوج يأخذ المسح الجديد', () async {
      await scanner.scan(s1, now: at(9, 0));
      final result = await scanner.scan(s1, now: at(9, 50));
      expect(result.groupNumber, 1);
      expect(result.outcome, isNot(ScanOutcome.studentAlreadyPresent));
    });
  });

  test('مسح الأستاذ: متأخر في حصة القسم ثم خروج', () async {
    final result = await scanner.scan(t2, now: at(8, 7));
    expect(result.outcome, ScanOutcome.teacherIn);
    expect(result.className, 'أ');
    expect(result.lateMinutes, 7);
    final row = await session(result.sessionId!);
    expect(row.teacherStatus, 'late');
    expect(row.teacherLateMinutes, 7);
    expect(row.heldAt, isNotNull);
    final out = await scanner.scan(t2, now: at(9, 0));
    expect(out.outcome, ScanOutcome.teacherOut);

    final next = await scanner.scan(t2, now: at(9, 2));
    expect(next.outcome, ScanOutcome.teacherIn);
    final second0 = await session(next.sessionId!);
    expect(second0.periodId, second);
    expect(second0.teacherStatus, 'present');
  });

  test('الإغلاق التلقائي يغيّب غير الممسوحين ولا يمس الممسوحين', () async {
    final scanned = await scanner.scan(s2, now: at(8, 0));
    // قبل نهاية الحصة: لا شيء.
    expect(await attendance.closeDueSessions(at(8, 59)), isEmpty);
    final closed = await attendance.closeDueSessions(at(9, 1));
    expect(closed.single.sessionId, scanned.sessionId);
    expect(closed.single.absentStudentIds, ['s3']);
    final all = {for (final r in await rows()) r.studentId: r};
    expect(all['s2']!.status, 'present');
    expect(all['s2']!.method, 'qr');
    expect(all['s3']!.status, 'absent');
    expect(all['s3']!.method, 'auto');
    expect((await session(scanned.sessionId!)).closedAt, isNotNull);
    // آمن عند التكرار، ولا تُنشأ حصة للخانة الثانية التي لم يُسجَّل فيها شيء.
    expect(await attendance.closeDueSessions(at(12, 0)), isEmpty);
    expect(await env.db.select(env.db.classSessions).get(), hasLength(1));
  });

  test('رسوم القسم المتأخرة: حاضر — عليه مستحقات', () async {
    await ClassFeeService(env.db, env.writer).addFeePeriod(
      classId: classId,
      studentId: 's2',
      fromDate: '2026-10-01',
      toDate: '2026-10-31',
      amount: 3000,
    );
    final result = await scanner.scan(s2, now: at(8, 0));
    expect(result.outcome, ScanOutcome.studentDues);
  });
}
