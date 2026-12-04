import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R26: الحضور والغياب يُعدَّلان في أي شهر: مضى، أو الحالي، أو لم يبدأ، ولو أُغلقت الحصة.
void main() {
  late TestEnv env;
  late CycleService cycles;
  late DuesService dues;
  late EnrolmentService enrolments;
  late AttendanceService attendance;
  late GroupGridQueries grids;

  setUp(() async {
    env = TestEnv();
    cycles = CycleService(env.db, env.writer);
    dues = DuesService(env.db, env.writer);
    enrolments = EnrolmentService(env.db, env.writer, dues, cycles);
    attendance = AttendanceService(env.db, env.writer, cycles, dues);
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

  test('حضور في شهر لم يبدأ: تُكتب حصصه بمواعيدها المتوقَّعة نفسها', () async {
    final before = (await grids.load('g1', cycleNumber: 3))!;
    await cycles.materializeThrough('g1', 3);
    final after = (await grids.load('g1', cycleNumber: 3))!;
    expect(
      [for (final s in after.sessions) s.id],
      [for (final s in before.sessions) s.id],
    );
    // لا فراغ: الشهر الذي بينهما كامل.
    expect(await cycles.cycleSessions('g1', 2), hasLength(4));

    await attendance.mark(
      sessionId: after.sessions.first.id,
      studentId: 'a',
      status: AttendanceStatus.absent,
    );
    final marked = (await grids.load('g1', cycleNumber: 3))!;
    expect(
      marked.students.single.cells[after.sessions.first.id],
      AttendanceStatus.absent,
    );
    // لا يُحسب مستحقاً قبل أن يبدأ.
    final due = await dues.cycleDues(studentId: 'a', groupId: 'g1');
    expect([for (final d in due) d.cycleNumber], [1]);

    // مرة ثانية لا تضيف شيئاً، والشهر التالي يأتي بعده.
    await cycles.materializeThrough('g1', 3);
    expect(await cycles.cycleSessions('g1', 3), hasLength(4));
    final fourth = (await grids.load('g1', cycleNumber: 4))!;
    expect(
      fourth.sessions.first.date.compareTo(after.sessions.last.date),
      greaterThan(0),
    );
    expect([for (final s in await grids.spans('g1')) s.number], [1, 2, 3]);
  });

  test('حين يبدأ الشهر المكتوب لا تتكرر حصصه', () async {
    await cycles.materializeThrough('g1', 2);
    final planned = await cycles.cycleSessions('g1', 2);
    for (final session in await cycles.cycleSessions('g1', 1)) {
      await cycles.closeSession(session.id);
    }
    await cycles.completeCycleIfDone('g1', fromDate: '2026-11-25');
    final current = await cycles.cycleSessions('g1', 2);
    expect([for (final s in current) s.id], [for (final s in planned) s.id]);
  });

  test('الحصة المغلقة: تُغيَّر، وتُمسح للإدارة وحدها', () async {
    final session = (await cycles.cycleSessions('g1', 1)).first;
    await cycles.closeSession(session.id);
    await attendance.mark(
      sessionId: session.id,
      studentId: 'a',
      status: AttendanceStatus.present,
    );
    await expectLater(
      attendance.clear(sessionId: session.id, studentId: 'a'),
      throwsA(isA<ValidationException>()),
    );
    await attendance.clear(
      sessionId: session.id,
      studentId: 'a',
      allowClosed: true,
    );
    final grid = (await grids.load('g1'))!;
    expect(grid.students.single.cells[session.id], isNull);
  });
}
