import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R5: أشهر الفوج التي لم تبدأ تُعرض بمواعيدها المتوقَّعة، ويُدفع لها مسبقاً، ولا حضور فيها.
void main() {
  late TestEnv env;
  late CycleService cycles;
  late DuesService dues;
  late EnrolmentService enrolments;
  late PaymentService payments;
  late GroupGridQueries grids;

  setUp(() async {
    env = TestEnv();
    cycles = CycleService(env.db, env.writer);
    dues = DuesService(env.db, env.writer);
    enrolments = EnrolmentService(env.db, env.writer, dues, cycles);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(3)),
    );
    grids = GroupGridQueries(env.db, dues: dues, cycles: cycles);
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 4);
    await env.slot(id: 'sl-sat', weekday: 6);
    await env.slot(id: 'sl-tue', weekday: 2);
    // الدورة 1: 14/11، 17/11، 21/11، 24/11.
    await cycles.topUp('g1', fromDate: '2026-11-14');
    await env.student(id: 'a');
    await enrolments.enrol(studentId: 'a', groupId: 'g1');
  });

  tearDown(() => env.close());

  test('الدورة التالية بمواعيدها المتوقَّعة بعد آخر حصص الحالية', () async {
    final grid = (await grids.load('g1', cycleNumber: 2))!;
    expect(grid.isFuture, isTrue);
    expect(
      [for (final s in grid.sessions) s.date],
      ['2026-11-28', '2026-12-01', '2026-12-05', '2026-12-08'],
    );
    expect([for (final s in grid.sessions) s.sessionNumber], [1, 2, 3, 4]);
    expect(grid.students.single.studentId, 'a');
    // لا تُكتب الحصص المتوقَّعة في القاعدة.
    expect(await cycles.cycleSessions('g1', 2), isEmpty);
    final third = (await grids.load('g1', cycleNumber: 3))!;
    expect(third.sessions.first.date, '2026-12-12');
  });

  test('رزنامة الأشهر: الحالي وشهران قادمان بتواريخهما', () async {
    final spans = await grids.spans('g1');
    expect([for (final s in spans) s.number], [1, 2, 3]);
    expect(spans.first.state, CycleState.current);
    expect(spans.first.from, '2026-11-14');
    expect(spans.first.to, '2026-11-24');
    expect(spans[1].state, CycleState.future);
    expect(spans[1].from, '2026-11-28');
    expect(spans[1].to, '2026-12-08');
  });

  test(
    'الدفع المسبق لشهر لم يبدأ، ولا يظهر في المستحقات قبل أن يبدأ',
    () async {
      final due = (await dues.cycleDues(
        studentId: 'a',
        groupId: 'g1',
        cycleNumber: 2,
      )).single;
      expect(due.remaining, 2000);
      await payments.record(
        studentId: 'a',
        type: PaymentType.month,
        amount: 1000,
        groupId: 'g1',
        cycleNumber: 2,
      );
      final after = (await dues.cycleDues(
        studentId: 'a',
        groupId: 'g1',
        cycleNumber: 2,
      )).single;
      expect(after.paid, 1000);
      // المستحقات العامة لا تحسب شهراً لم يبدأ.
      final open = await dues.cycleDues(studentId: 'a', unpaidOnly: true);
      expect([for (final d in open) d.cycleNumber], [1]);
      // في شبكة الشهر القادم: نصف الشهر مدفوع (حصتان).
      final grid = (await grids.load('g1', cycleNumber: 2))!;
      final student = grid.students.single;
      expect(
        [
          for (var i = 0; i < grid.sessions.length; i++)
            student.paidFor(grid.sessions[i].id, i),
        ],
        [true, true, false, false],
      );
    },
  );
}
