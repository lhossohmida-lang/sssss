import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R12: «دفع الأستاذ»: ما يستحقه عن الفوج، والدفع الجزئي بوصل، والباقي يبقى مستحقاً له.
void main() {
  late TestEnv env;
  late DuesService dues;
  late PayoutService payouts;
  var receipt = 0;

  setUp(() async {
    receipt = 0;
    env = TestEnv();
    env.time = DateTime(2026, 11, 20, 10).millisecondsSinceEpoch;
    dues = DuesService(env.db, env.writer);
    payouts = PayoutService(env.db, env.writer, dues);
    await env.subject();
    await env.teacher(); // 1000 عن كل تلميذ في الدورة
    await env.group(); // دورة من 8 حصص
    for (var n = 1; n <= 8; n++) {
      await env.db
          .into(env.db.sessions)
          .insert(
            SessionsCompanion.insert(
              id: 'se$n',
              createdAt: 1,
              updatedAt: 1,
              groupId: 'g1',
              cycleNumber: 1,
              sessionNumber: Value(n),
              date: '2026-11-${(10 + n).toString().padLeft(2, '0')}',
              startMinutes: 600,
              endMinutes: 690,
              closedAt: const Value(5),
            ),
          );
    }
    // تلميذان دفعا الشهر وحضرا 4 حصص: لكلٍ 500 للأستاذ، المجموع 1000.
    for (final id in ['a', 'b']) {
      await env.student(id: id);
      await env.enroll(id: 'gs-$id', studentId: id);
      for (var n = 1; n <= 4; n++) {
        await env.db
            .into(env.db.attendance)
            .insert(
              AttendanceCompanion.insert(
                id: 'att-$id-$n',
                createdAt: 1,
                updatedAt: 1,
                sessionId: 'se$n',
                studentId: id,
                status: 'present',
                method: 'qr',
              ),
            );
      }
      await dues.recordMonthPayment(
        studentId: id,
        groupId: 'g1',
        cycleNumber: 1,
        amount: 2000,
        receivedBy: 'u1',
        receiptNumber: 'A-${(++receipt).toString().padLeft(6, '0')}',
      );
    }
  });

  tearDown(() => env.close());

  test('يعرض ما يستحقه الأستاذ عن الفوج وما دُفع له والباقي', () async {
    final account = await payouts.teacherAccount('g1');
    expect(account.earned, 1000);
    expect(account.paid, 0);
    expect(account.remaining, 1000);
    expect(account.earnedByCycle, {1: 1000});
  });

  test(
    'دفع جزئي بوصل: الباقي يبقى مستحقاً، ولا يُدفع أكثر من الباقي',
    () async {
      final first = await payouts.payTeacher(
        groupId: 'g1',
        amount: 400,
        receiptPrefix: 'ABC',
        note: 'دفعة أولى',
      );
      expect(first.receiptNumber, 'ABC-T00001');
      expect(first.dueBefore, 1000);
      expect(first.teacherId, 't1');
      final account = await payouts.teacherAccount('g1');
      expect(account.paid, 400);
      expect(account.remaining, 600);
      expect(account.payments.single.note, 'دفعة أولى');
      expect(
        () => payouts.payTeacher(
          groupId: 'g1',
          amount: 700,
          receiptPrefix: 'ABC',
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        () =>
            payouts.payTeacher(groupId: 'g1', amount: 0, receiptPrefix: 'ABC'),
        throwsA(isA<ValidationException>()),
      );
      final second = await payouts.payTeacher(
        groupId: 'g1',
        amount: 600,
        receiptPrefix: 'ABC',
      );
      expect(second.receiptNumber, 'ABC-T00002');
      expect((await payouts.teacherAccount('g1')).remaining, 0);
    },
  );

  test(
    'خلاصة الدورة تُعلَّم مسلَّمة متى غطّتها الدفعات، دون أن تُحسب مرتين',
    () async {
      final payout = await payouts.createCyclePayout('g1', 1);
      expect(payout.amount, 1000);
      expect(payout.paidAt, isNull);
      await payouts.payTeacher(
        groupId: 'g1',
        amount: 400,
        receiptPrefix: 'ABC',
      );
      var row = await env.db.select(env.db.teacherPayouts).getSingle();
      expect(row.paidAt, isNull, reason: '400 لا تغطي 1000');
      await payouts.payTeacher(
        groupId: 'g1',
        amount: 600,
        receiptPrefix: 'ABC',
      );
      row = await env.db.select(env.db.teacherPayouts).getSingle();
      expect(row.paidAt, isNotNull);
      expect(row.paidBy, startsWith(PayoutService.settledByPayments));
      final account = await payouts.teacherAccount('g1');
      expect(account.paid, 1000, reason: 'الدفعات وحدها، لا الخلاصة مرة ثانية');
      expect(account.remaining, 0);
      // التقرير المالي: ما سُلِّم فعلاً 1000 لا 2000.
      final report = await MonthlyFinanceReports(env.db).load('2026-11');
      expect(report.teacherPayoutAmount, 1000);
      expect(report.teacherPayoutCount, 2);
    },
  );

  test('دفعة سابقة تغطي خلاصة تُنشأ بعدها', () async {
    await payouts.payTeacher(groupId: 'g1', amount: 1000, receiptPrefix: 'ABC');
    final payout = await payouts.createCyclePayout('g1', 1);
    expect(payout.paidAt, isNotNull);
  });

  test('خلاصة سلّمها «خلاص الأساتذة» تُحسب مدفوعة للأستاذ', () async {
    final payout = await payouts.createCyclePayout('g1', 1);
    await payouts.markPaid(payout.id, paidBy: 'u1');
    final account = await payouts.teacherAccount('g1');
    expect(account.paid, 1000);
    expect(account.remaining, 0);
    final report = await MonthlyFinanceReports(env.db).load('2026-11');
    expect(report.teacherPayoutAmount, 1000);
  });

  test('حساب الأستاذ عن كل أفواجه: الرصيد له أو عليه', () async {
    var list = await payouts.teacherAccounts('t1');
    expect(list, hasLength(1));
    expect(list.single.label, contains('الفوج'));
    expect(list.single.account.balance, 1000);
    await payouts.payTeacher(groupId: 'g1', amount: 400, receiptPrefix: 'ABC');
    list = await payouts.teacherAccounts('t1');
    expect(list.single.account.balance, 600);
    expect(await payouts.teacherAccounts('nobody'), isEmpty);
  });
}
