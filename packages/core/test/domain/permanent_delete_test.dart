import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R27: حذف دفعة أو دفعة أستاذ أو حضور يمحو السجل ويحدّث الحسابات، والتراجع يعيدها.
void main() {
  late TestEnv env;
  late DuesService dues;
  late PaymentService payments;
  late PayoutService payouts;
  late AttendanceService attendance;
  late CycleService cycles;

  setUp(() async {
    env = TestEnv();
    cycles = CycleService(env.db, env.writer);
    dues = DuesService(env.db, env.writer);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(7)),
    );
    payouts = PayoutService(env.db, env.writer, dues);
    attendance = AttendanceService(env.db, env.writer, cycles, dues);
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 2);
    await env.slot(id: 'sl-sat', weekday: 6);
    await env.slot(id: 'sl-tue', weekday: 2);
    await env.student();
    await env.enroll(id: 'e1', studentId: 's1', price: 2000);
    await cycles.topUp('g1', fromDate: '2026-11-14');
    for (final session in await cycles.cycleSessions('g1', 1)) {
      await attendance.mark(
        sessionId: session.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
    }
  });
  tearDown(() => env.close());

  Future<int> owed() async => (await dues.cycleDue(
    studentId: 's1',
    groupId: 'g1',
    cycleNumber: 1,
  ))!.remaining;

  Future<PaymentRow> pay() => payments.record(
    studentId: 's1',
    type: PaymentType.month,
    groupId: 'g1',
    cycleNumber: 1,
    amount: 2000,
  );

  test(
    'حذف دفعة تلميذ: تعود مستحقة، ويسقط حق الأستاذ، والتراجع يعيدها',
    () async {
      final payment = await pay();
      final before = await payouts.teacherAccount('g1');
      expect(await owed(), 0);
      expect(before.earned, greaterThan(0));

      expect(await payments.deletePayment(payment.id), isTrue);

      expect(await env.db.select(env.db.payments).get(), isEmpty);
      expect(await owed(), 2000);
      expect((await payouts.teacherAccount('g1')).earned, 0);
      expect((await payouts.groupMoney('g1', 1)).paid, 0);

      final result = await UndoService(env.db, env.writer).undoLatest();
      expect(result.status, UndoWriteStatus.undone);
      expect(await owed(), 0);
      expect((await payouts.teacherAccount('g1')).earned, before.earned);
    },
  );

  test('حذف دفعة أستاذ: يعود المبلغ له ورقم الوصل لا يُعاد', () async {
    await pay();
    final due = (await payouts.teacherAccount('g1')).remaining;
    final row = await payouts.payTeacher(
      groupId: 'g1',
      amount: due,
      receiptPrefix: 'A',
    );
    expect((await payouts.teacherAccount('g1')).remaining, 0);

    expect(await payouts.deleteTeacherPayment(row.id), isTrue);

    expect(await env.db.select(env.db.teacherPayments).get(), isEmpty);
    expect((await payouts.teacherAccount('g1')).remaining, due);
    expect(await payouts.nextTeacherReceipt('A'), isNot(row.receiptNumber));
  });

  test('حذف دفعة بعد دفع الأستاذ: المسلَّم لا يتغير والفرق عليه', () async {
    final payment = await pay();
    final due = (await payouts.teacherAccount('g1')).remaining;
    await payouts.payTeacher(groupId: 'g1', amount: due, receiptPrefix: 'A');

    await payments.deletePayment(payment.id);

    final account = await payouts.teacherAccount('g1');
    expect(account.paid, due);
    expect(account.balance, -due);
  });

  test('حذف الحضور يمحوه ويحدّث حق الأستاذ، والتراجع يعيده', () async {
    await pay();
    final before = (await payouts.teacherAccount('g1')).earned;
    final session = (await cycles.cycleSessions('g1', 1)).first;

    expect(await attendance.clearStudent(session.id, 's1'), isTrue);

    expect(await env.db.select(env.db.attendance).get(), hasLength(1));
    expect(
      (await payouts.teacherAccount('g1')).earned,
      lessThanOrEqualTo(before),
    );
    await UndoService(env.db, env.writer).undoLatest();
    expect(await env.db.select(env.db.attendance).get(), hasLength(2));
    expect((await payouts.teacherAccount('g1')).earned, before);
  });
}
