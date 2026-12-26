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
    'الأستاذ يُخبَر برسالة حين يستلم ماله، وتُلغى إن حُذفت الدفعة',
    () async {
      final payment = await payouts.payTeacher(
        groupId: 'g1',
        amount: 400,
        receiptPrefix: 'ABC',
      );
      final message = await env.db.select(env.db.smsQueue).getSingle();
      expect(message.kind, SmsTemplateKeys.teacherPaid);
      expect(message.phone, '+213770000000');
      expect(message.status, SmsStatus.pending.code);
      expect(
        message.message,
        'المدرسة: الأستاذ t1، استلمت 400 دج عن رياضيات (الفوج 1)، وصل ABC-T00001.',
      );
      final sms = SmsEventService(env.db, env.writer);
      final now = DateTime.fromMillisecondsSinceEpoch(env.time);
      expect(await sms.obsolete(message, now), isNull);
      await payouts.deleteTeacherPayment(payment.id);
      expect(
        await sms.obsolete(message, now),
        SmsEventService.deletedPaymentMessage,
      );
    },
  );

  test('تسليم الخلاص من صفحة الخلاصات يُخبَر به الأستاذ مرة واحدة', () async {
    final payout = await payouts.createCyclePayout('g1', 1);
    expect(await payouts.markPaid(payout.id, paidBy: 'u'), isTrue);
    expect(await payouts.markPaid(payout.id, paidBy: 'u'), isFalse);
    final message = await env.db.select(env.db.smsQueue).getSingle();
    expect(message.kind, SmsTemplateKeys.teacherPaid);
    expect(message.message, contains('1'));
    expect(message.eventKey, 'teacher_payout:${payout.id}');
  });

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

  group('خلاصة دُفع جزء منها من قبل', () {
    late PayoutQueries queries;
    late TeacherPayoutRow payout;

    setUp(() async {
      queries = PayoutQueries(env.db, payouts);
      await payouts.payTeacher(
        groupId: 'g1',
        amount: 400,
        receiptPrefix: 'ABC',
      );
      payout = await payouts.createCyclePayout('g1', 1);
    });

    test('القائمة والملخص والرئيسية تعرض الباقي وحده', () async {
      final item = (await queries.list(status: PayoutStatus.unpaid)).single;
      expect(item.amount, 1000);
      expect(item.settled, 400);
      expect(item.due, 600);
      expect((await queries.detail(payout.id))!.item.due, 600);
      final summary = await queries.summary();
      expect(summary.unpaid, 600);
      expect(summary.paid, 400);
      expect((await queries.summary(teacherId: 't1')).unpaid, 600);
      expect((await queries.summary(teacherId: 'other')).unpaid, 0);
      final stats = await DashboardQueries(
        env.db,
        env.writer,
      ).load(now: DateTime(2026, 11, 20));
      expect(stats.payoutsUnpaid, 600);
      expect(stats.payoutsUnpaidCount, 1);
    });

    test('التسليم يدفع الباقي وحده بوصل ويُعلّم الخلاصة مسلَّمة', () async {
      expect(
        await payouts.markPaid(
          payout.id,
          paidBy: 'u1',
          receiptPrefix: 'ABC',
          confirmed: 600,
        ),
        isTrue,
      );
      final account = await payouts.teacherAccount('g1');
      expect(account.earned, 1000);
      expect(account.paid, 1000);
      expect(account.balance, 0);
      expect([for (final p in account.payments) p.amount]..sort(), [400, 600]);
      final row = await env.db.select(env.db.teacherPayouts).getSingle();
      expect(row.paidAt, isNotNull);
      expect(row.amount, 1000);
      final item = (await queries.list()).single;
      expect(item.settled, 0);
      expect(item.due, 1000, reason: 'المسلَّمة تعرض مبلغها كاملاً');
      final summary = await queries.summary();
      expect(summary.unpaid, 0);
      expect(summary.paid, 1000);
      final report = await MonthlyFinanceReports(env.db).load('2026-11');
      expect(report.teacherPayoutAmount, 1000);
      // ومرة ثانية لا يُدفع شيء.
      expect(
        await payouts.markPaid(
          payout.id,
          paidBy: 'u1',
          receiptPrefix: 'ABC',
          confirmed: 600,
        ),
        isFalse,
      );
      expect((await payouts.teacherAccount('g1')).paid, 1000);
    });

    test('من لا يملك صلاحية إضافة دفعة: رسالة ولا يتغيّر شيء', () async {
      await expectLater(
        payouts.markPaid(payout.id, paidBy: 'u1'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.toString(),
            'الرسالة',
            contains('صلاحية «إضافة»'),
          ),
        ),
      );
      final row = await env.db.select(env.db.teacherPayouts).getSingle();
      expect(row.paidAt, isNull);
      expect((await payouts.teacherAccount('g1')).paid, 400);
    });

    test('تغيّر الباقي بعد أن عُرض: لا يُسلَّم حتى يُراجَع', () async {
      await payouts.payTeacher(
        groupId: 'g1',
        amount: 100,
        receiptPrefix: 'XYZ',
      );
      await expectLater(
        payouts.markPaid(
          payout.id,
          paidBy: 'u1',
          receiptPrefix: 'ABC',
          confirmed: 600,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect((await payouts.teacherAccount('g1')).paid, 500);
      await payouts.markPaid(
        payout.id,
        paidBy: 'u1',
        receiptPrefix: 'ABC',
        confirmed: 500,
      );
      expect((await payouts.teacherAccount('g1')).balance, 0);
    });

    test(
      'الدفعة تُنسب إلى الأقدم: خلاصة أحدث تُسلَّم بمبلغها كاملاً',
      () async {
        await env.db
            .into(env.db.teacherPayouts)
            .insert(
              TeacherPayoutsCompanion.insert(
                id: 'later',
                createdAt: 9,
                updatedAt: 9,
                teacherId: 't1',
                groupId: 'g1',
                cycleNumber: 2,
                amount: 700,
              ),
            );
        final due = {for (final i in await queries.list()) i.id: i.due};
        expect(due, {payout.id: 600, 'later': 700});
        expect((await queries.summary()).unpaid, 1300);

        await payouts.markPaid('later', paidBy: 'u1', receiptPrefix: 'ABC');
        expect((await payouts.teacherAccount('g1')).payments, hasLength(1));
        final after = {for (final i in await queries.list()) i.id: i.due};
        expect(after, {payout.id: 600, 'later': 700});
        expect((await queries.summary()).unpaid, 600);
      },
    );

    test('لا يُدفع أكثر مما بقي للأستاذ عن الفوج كله', () async {
      // حُذف حضور تلميذ بعد إنشاء الخلاصة دون أن يُعاد حسابها: حقه عن الفوج صار 500.
      await (env.db.update(env.db.attendance)
            ..where((a) => a.studentId.equals('b')))
          .write(const AttendanceCompanion(deletedAt: Value(9)));
      expect((await payouts.teacherAccount('g1')).remaining, 100);
      await expectLater(
        payouts.markPaid(payout.id, paidBy: 'u1', receiptPrefix: 'ABC'),
        throwsA(isA<ValidationException>()),
      );
      expect((await payouts.teacherAccount('g1')).paid, 400);
    });

    test('ما سُلِّم من قبل لا يتغيّر', () async {
      await payouts.markPaid(payout.id, paidBy: 'u1', receiptPrefix: 'ABC');
      final before = await env.db.select(env.db.teacherPayouts).getSingle();
      await payouts.syncOpenPayouts('g1');
      await payouts.allocateTeacherPayments('g1');
      expect(await env.db.select(env.db.teacherPayouts).getSingle(), before);
    });
  });

  test('خلاصة لم يُدفع منها شيء تُسلَّم كما كانت، بلا دفعة ولا وصل', () async {
    final payout = await payouts.createCyclePayout('g1', 1);
    await payouts.markPaid(
      payout.id,
      paidBy: 'u1',
      receiptPrefix: 'ABC',
      confirmed: 1000,
    );
    expect(await env.db.select(env.db.teacherPayments).get(), isEmpty);
    final row = await env.db.select(env.db.teacherPayouts).getSingle();
    expect(row.paidBy, 'u1');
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
