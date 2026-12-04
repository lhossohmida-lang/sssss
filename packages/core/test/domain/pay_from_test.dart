import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late DuesService dues;
  late PaymentService payments;

  // 2026-01-05 اثنين؛ حصة في الأسبوع، أربع في الشهر، والشهر 2000 (500 للحصة).
  const dates = ['2026-01-05', '2026-01-12', '2026-01-19', '2026-01-26'];

  Future<void> session(int i) => env.db
      .into(env.db.sessions)
      .insert(
        SessionsCompanion.insert(
          id: 'se${i + 1}',
          createdAt: 1,
          updatedAt: 1,
          groupId: 'g1',
          cycleNumber: 1,
          sessionNumber: Value(i + 1),
          date: dates[i],
          startMinutes: 600,
          endMinutes: 690,
        ),
      );

  setUp(() async {
    env = TestEnv();
    dues = DuesService(env.db, env.writer);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(7)),
    );
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 4);
    await env.slot(id: 'slot', weekday: DateTime.monday);
    await env.student();
    await env.enroll(id: 'e1', studentId: 's1', price: 2000);
    for (var i = 0; i < dates.length; i++) {
      await session(i);
    }
  });
  tearDown(() => env.close());

  Future<Set<String>> paid(int cycle) async => (await dues.sessionCoverage(
    studentId: 's1',
    groupId: 'g1',
    cycleNumber: cycle,
  ))!.paid;

  Future<List<PayStart>> starts() =>
      payments.payStarts(studentId: 's1', groupId: 'g1');

  test('الأيام: غير المدفوعة من حصص الشهر ثم ما ينتظر من الجدول', () async {
    final list = await starts();
    expect(list.first.date, '2026-01-05');
    expect(list.first.sessionId, 'se1');
    expect(list.length, 12);
    expect(list[4].cycleNumber, 2);
    expect(list[4].date, '2026-02-02');
    expect(list.first.label, 'الاثنين 2026-01-05 · الدورة 1');
  });

  test('من أول حصة: يغطي الحصص بالترتيب ويكتب تاريخ البدء', () async {
    final rows = await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: 'se1',
      amount: 1000,
    );
    expect(rows.single.amount, 1000);
    expect(rows.single.startDate, '2026-01-05');
    expect(await paid(1), {'se1', 'se2'});
  });

  test('من يوم متأخر: ما قبله يبقى مستحقاً', () async {
    final rows = await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: 'se3',
      amount: 1000,
    );
    expect(rows.single.startDate, '2026-01-19');
    expect(await paid(1), {'se3', 'se4'});
    expect((await starts()).first.sessionId, 'se1');
  });

  test('ما زاد عن الشهر ينتقل إلى الذي بعده بوصل ثانٍ', () async {
    final rows = await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: 'se3',
      amount: 1500,
    );
    expect([for (final r in rows) r.amount], [1000, 500]);
    expect([for (final r in rows) r.cycleNumber], [1, 2]);
    expect(rows.last.startDate, '2026-02-02');
    expect(rows.first.receiptNumber, isNot(rows.last.receiptNumber));
    expect(await paid(1), {'se3', 'se4'});
    expect(
      (await starts()).map((s) => s.date),
      containsAllInOrder(['2026-01-05', '2026-01-12', '2026-02-09']),
    );
  });

  test('بعدد حصص، ثم الباقي يبدأ من أول غير مدفوعة', () async {
    await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: 'se2',
      sessions: 1,
    );
    expect(await paid(1), {'se2'});
    final next = (await starts()).first;
    expect(next.sessionId, 'se1');
    await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: next.sessionId,
      amount: 1500,
    );
    expect(await paid(1), {'se1', 'se2', 'se3', 'se4'});
  });

  test('يوم مدفوع أو غير معروف يُرفض', () async {
    await payments.payFrom(
      studentId: 's1',
      groupId: 'g1',
      startSessionId: 'se1',
      sessions: 1,
    );
    await expectLater(
      payments.payFrom(
        studentId: 's1',
        groupId: 'g1',
        startSessionId: 'se1',
        amount: 500,
      ),
      throwsA(isA<ValidationException>()),
    );
  });
}
