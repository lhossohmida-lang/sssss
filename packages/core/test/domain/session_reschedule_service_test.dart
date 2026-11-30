import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late CycleService cycles;
  late DuesService dues;
  late AttendanceService attendance;
  late EnrolmentService enrolments;
  late PaymentService payments;
  late PayoutService payouts;
  late SessionRescheduleService reschedule;

  // السبت 2026-11-14 أول حصة؛ الفوج يدرس السبت والثلاثاء 10:00، والدورة 4 حصص:
  // 14/11، 17/11، 21/11، 24/11.
  final early = DateTime(2026, 11, 1, 9);

  setUp(() async {
    env = TestEnv();
    cycles = CycleService(env.db, env.writer);
    dues = DuesService(env.db, env.writer);
    attendance = AttendanceService(env.db, env.writer, cycles, dues);
    enrolments = EnrolmentService(env.db, env.writer, dues, cycles);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(3)),
    );
    payouts = PayoutService(env.db, env.writer, dues);
    reschedule = SessionRescheduleService(
      env.db,
      env.writer,
      cycles,
      payouts: payouts,
    );
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 4);
    await env.slot(id: 'sl-sat', weekday: 6);
    await env.slot(id: 'sl-tue', weekday: 2);
    await cycles.topUp('g1', fromDate: '2026-11-14');
  });

  tearDown(() => env.close());

  Future<List<SessionRow>> live() =>
      (env.db.select(env.db.sessions)
            ..where(
              (s) =>
                  s.groupId.equals('g1') &
                  s.deletedAt.isNull() &
                  s.status.equals('cancelled').not(),
            )
            ..orderBy([
              (s) => OrderingTerm(expression: s.date),
              (s) => OrderingTerm(expression: s.startMinutes),
            ]))
          .get();

  Future<List<String>> dates() async => [for (final s in await live()) s.date];

  test('تأخير حصة يحرّك ما بعدها إلى أيام الفوج التالية (R2/R3)', () async {
    final second = (await live())[1];
    final plan = await reschedule.plan(second.id, toDate: '2026-11-21');
    expect(
      [for (final s in plan.shifts) s.date],
      ['2026-11-21', '2026-11-24', '2026-11-28'],
    );
    await reschedule.apply(second.id, toDate: '2026-11-21', now: early);
    expect(await dates(), [
      '2026-11-14',
      '2026-11-21',
      '2026-11-24',
      '2026-11-28',
    ]);
    expect([for (final s in await live()) s.sessionNumber], [1, 2, 3, 4]);
    expect([for (final s in await live()) s.startMinutes], everyElement(600));
  });

  test('تقديم أول حصة يقدّم الدورة كلها حسب أيام الفوج (R4)', () async {
    final first = (await live()).first;
    await reschedule.apply(first.id, toDate: '2026-11-10', now: early);
    expect(await dates(), [
      '2026-11-10',
      '2026-11-14',
      '2026-11-17',
      '2026-11-21',
    ]);
  });

  test('يوم ليس من أيام الفوج: تبقى ساعتها، وما بعدها في أيامه', () async {
    final first = (await live()).first;
    final plan = await reschedule.plan(first.id, toDate: '2026-11-15');
    // الأحد ليس من أيامه؛ الثلاثاء 17 والسبت 21 والثلاثاء 24 كما هي.
    expect(plan.changed, hasLength(1));
    expect(plan.shifts.first.startMinutes, 600);
  });

  test('الحضور ووسم الدفع ينتقلان مع الحصة', () async {
    await env.student(id: 'a');
    await enrolments.enrol(studentId: 'a', groupId: 'g1');
    final second = (await live())[1];
    await attendance.mark(
      sessionId: second.id,
      studentId: 'a',
      status: AttendanceStatus.present,
    );
    await payments.paySession(studentId: 'a', sessionId: second.id);

    final plan = await reschedule.plan(second.id, toDate: '2026-11-21');
    expect(plan.shifts.first.hasAttendance, isTrue);
    await reschedule.apply(second.id, toDate: '2026-11-21', now: early);

    final moved = (await live())[1];
    expect(moved.date, '2026-11-21');
    expect(moved.id, isNot(second.id));
    final marks = await (env.db.select(
      env.db.attendance,
    )..where((a) => a.deletedAt.isNull())).get();
    expect(marks.single.sessionId, moved.id);
    expect(marks.single.status, AttendanceStatus.present.code);
    final paid = await (env.db.select(
      env.db.payments,
    )..where((p) => p.deletedAt.isNull())).getSingle();
    expect(paid.periodKey!.split(','), [moved.id]);
    final coverage = await dues.sessionCoverage(
      studentId: 'a',
      groupId: 'g1',
      cycleNumber: 1,
    );
    expect(coverage!.paid, contains(moved.id));
  });

  test('لا يُختار يوم قبل الحصة السابقة', () async {
    final third = (await live())[2];
    expect(
      () => reschedule.plan(third.id, toDate: '2026-11-16'),
      throwsA(isA<StateError>()),
    );
  });

  test('الحصة الملغاة يبقى يومها محجوزاً فلا تُبرمج فيه حصة', () async {
    final third = (await live())[2];
    await cycles.cancelSession(third.id);
    final first = (await live()).first;
    await reschedule.apply(first.id, toDate: '2026-11-10', now: early);
    // السبت 21 ملغى: الثانية في 14، والثالثة في 17، والرابعة تتجاوز 21 إلى 24.
    expect(await dates(), [
      '2026-11-10',
      '2026-11-14',
      '2026-11-17',
      '2026-11-24',
    ]);
  });

  test(
    'ما صار قبل الآن يُغلق دون غياب ولا رسائل، وتبدأ الدورة التالية من اليوم',
    () async {
      await env.student(id: 'a');
      await enrolments.enrol(studentId: 'a', groupId: 'g1');
      final first = (await live()).first;
      // اليوم الاثنين 30/11: الدورة كلها تصير في أيام مضت.
      await reschedule.apply(
        first.id,
        toDate: '2026-11-03',
        now: DateTime(2026, 11, 30, 9),
      );
      final cycleOne = await cycles.cycleSessions('g1', 1);
      expect(
        [for (final s in cycleOne) s.date],
        ['2026-11-03', '2026-11-07', '2026-11-10', '2026-11-14'],
      );
      expect(cycleOne.every((s) => s.closedAt != null), isTrue);
      final marks = await (env.db.select(
        env.db.attendance,
      )..where((a) => a.deletedAt.isNull())).get();
      expect(marks, isEmpty);
      final group = await env.db.select(env.db.groups).getSingle();
      expect(group.currentCycleNumber, 2);
      final next = await cycles.cycleSessions('g1', 2);
      expect(next.first.date.compareTo('2026-11-30') >= 0, isTrue);
      final payout = await env.db.select(env.db.teacherPayouts).get();
      expect(payout.single.cycleNumber, 1);
    },
  );
}
