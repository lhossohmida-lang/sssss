import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// فوج الدورة: الأستاذ بالساعة، والتلميذ يدفع سعر الدورة كاملة مرة واحدة (50000 دج مثلاً حتى نهايتها).
void main() {
  late TestEnv env;
  late DuesService dues;
  late PaymentService payments;
  late CycleService cycles;

  // دورة من أربع حصص كل اثنين، بسعر 50000 للتلميذ.
  const dates = ['2026-01-05', '2026-01-12', '2026-01-19', '2026-01-26'];

  Future<void> session(int i, {bool closed = false}) => env.db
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
          closedAt: Value(closed ? 5 : null),
        ),
      );

  Future<void> course() =>
      (env.db.update(env.db.groups)..where((g) => g.id.equals('g1'))).write(
        const GroupsCompanion(
          payModel: Value('perHour'),
          hourlyRate: Value(1000),
          monthlyPrice: Value(50000),
        ),
      );

  Future<GroupRow> loadGroup() => (env.db.select(
    env.db.groups,
  )..where((g) => g.id.equals('g1'))).getSingle();

  setUp(() async {
    env = TestEnv();
    dues = DuesService(env.db, env.writer);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(5)),
    );
    cycles = CycleService(env.db, env.writer);
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 4, price: 50000);
    await env.slot(id: 'slot', weekday: DateTime.monday);
    await env.student();
    await course();
    await env.enroll(id: 'e1', studentId: 's1', price: 50000);
    for (var i = 0; i < dates.length; i++) {
      await session(i);
    }
  });
  tearDown(() => env.close());

  test(
    'الأستاذ بالساعة يجعل الفوج فوج دورة، وحصة المراجعة ليست كذلك',
    () async {
      expect((await loadGroup()).isCourse, isTrue);
      await (env.db.update(env.db.groups)..where((g) => g.id.equals('g1')))
          .write(const GroupsCompanion(isReview: Value(true)));
      expect((await loadGroup()).isCourse, isFalse);
      await (env.db.update(
        env.db.groups,
      )..where((g) => g.id.equals('g1'))).write(
        const GroupsCompanion(
          isReview: Value(false),
          payModel: Value('perStudent'),
        ),
      );
      expect((await loadGroup()).isCourse, isFalse);
    },
  );

  test('مستحق واحد بسعر الدورة كلها، يُدفع مرة واحدة أو على أقساط', () async {
    var due = (await dues.cycleDues(studentId: 's1')).single;
    expect(due.cycleNumber, 1);
    expect(due.due, 50000);

    await payments.record(
      studentId: 's1',
      type: PaymentType.month,
      amount: 20000,
      groupId: 'g1',
      cycleNumber: 1,
    );
    due = (await dues.cycleDues(studentId: 's1')).single;
    expect(due.remaining, 30000);

    await payments.record(
      studentId: 's1',
      type: PaymentType.month,
      amount: 30000,
      groupId: 'g1',
      cycleNumber: 1,
    );
    expect(await dues.cycleDues(studentId: 's1', unpaidOnly: true), isEmpty);
    final coverage = await dues.sessionCoverage(
      studentId: 's1',
      groupId: 'g1',
      cycleNumber: 1,
    );
    expect(coverage!.paid, {'se1', 'se2', 'se3', 'se4'});
  });

  test('لا أشهر قادمة للدفع المسبق ولا في الرزنامة', () async {
    final starts = await payments.payStarts(studentId: 's1', groupId: 'g1');
    expect(starts.map((s) => s.cycleNumber).toSet(), {1});
    expect(starts, hasLength(4));
    expect(
      await payments.payStarts(studentId: 's1', groupId: 'g1', fromCycle: 2),
      isEmpty,
    );
    final grids = GroupGridQueries(env.db, dues: dues, cycles: cycles);
    expect(await grids.planned(await loadGroup(), 2), isEmpty);
    final spans = await grids.spans('g1');
    expect(spans.map((s) => s.number), [1]);
    await cycles.materializeThrough('g1', 2);
    expect(
      await (env.db.select(
        env.db.sessions,
      )..where((s) => s.cycleNumber.equals(2))).get(),
      isEmpty,
    );
  });

  test('اكتمال حصص الدورة يُنهيها: يُؤرشف الفوج ولا يبدأ شهر ثانٍ', () async {
    for (final id in ['se1', 'se2', 'se3']) {
      await cycles.closeSession(id);
      expect(
        await cycles.completeCycleIfDone('g1', fromDate: '2026-01-27'),
        isNull,
      );
    }
    await cycles.closeSession('se4');
    expect(await cycles.completeCycleIfDone('g1', fromDate: '2026-01-27'), 1);
    final after = await loadGroup();
    expect(after.currentCycleNumber, 1);
    expect(after.archivedAt, isNotNull);
    // لا تُعاد مرة ثانية (فلا خلاص ولا رسالة اكتمال مكرّرة).
    expect(
      await cycles.completeCycleIfDone('g1', fromDate: '2026-01-28'),
      isNull,
    );
    final sessions = await env.db.select(env.db.sessions).get();
    expect(sessions.map((s) => s.cycleNumber).toSet(), {1});
    expect(sessions, hasLength(4));
    // التلميذ يبقى مديناً بسعر الدورة وحده.
    final all = await dues.cycleDues(studentId: 's1');
    expect(all.map((d) => (d.cycleNumber, d.due)), [(1, 50000)]);
  });

  test('دورة انتهت: لا يتغيّر جدولها ولا أستاذها ولا سعر ساعتها', () async {
    final attendance = AttendanceService(env.db, env.writer, cycles, dues);
    await attendance.closeDueSessions(DateTime(2026, 1, 27));
    final groups = GroupService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      cycles,
    );
    final before = await loadGroup();
    expect(before.archivedAt, isNotNull);
    await expectLater(
      groups.update(
        'g1',
        teacherId: 't1',
        slots: const [
          GroupSlotInput(weekday: 2, startMinutes: 600, endMinutes: 690),
        ],
        today: '2026-01-28',
        hourlyRate: 2000,
      ),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.errors[GroupService.fieldGroup],
          'السبب',
          contains('مؤرشف'),
        ),
      ),
    );
    expect(await loadGroup(), before);
    expect(await env.db.select(env.db.sessions).get(), hasLength(4));
  });

  test('دُفع جزء أثناء الدورة ثم انتهت: يُسلَّم الباقي وحده', () async {
    final payouts = PayoutService(env.db, env.writer, dues);
    final attendance = AttendanceService(env.db, env.writer, cycles, dues);
    await attendance.closeDueSessions(DateTime(2026, 1, 13));
    await payouts.payTeacher(groupId: 'g1', amount: 3000, receiptPrefix: 'A');
    await attendance.closeDueSessions(DateTime(2026, 1, 27));

    final payout = await env.db.select(env.db.teacherPayouts).getSingle();
    expect(payout.amount, 6000);
    final queries = PayoutQueries(env.db, payouts);
    expect((await queries.summary()).unpaid, 3000);
    await payouts.markPaid(
      payout.id,
      paidBy: 'u1',
      receiptPrefix: 'A',
      confirmed: 3000,
    );
    final account = await payouts.teacherAccount('g1');
    expect(account.earned, 6000);
    expect(account.paid, 6000);
    expect((await queries.summary()).unpaid, 0);
  });

  test('لا رصيد يُرحَّل: لا للغياب برخصة ولا للملتحق متأخراً', () async {
    await env.db
        .into(env.db.attendance)
        .insert(
          AttendanceCompanion.insert(
            id: 'a1',
            createdAt: 1,
            updatedAt: 1,
            sessionId: 'se1',
            studentId: 's1',
            status: AttendanceStatus.excused.code,
            method: 'manual',
          ),
        );
    await dues.syncExcusedCredit(sessionId: 'se1', studentId: 's1');

    await env.student(id: 's2');
    await env.enroll(id: 'e2', studentId: 's2', price: 50000, joinedSession: 3);
    expect(await dues.createMidJoinCredit(studentId: 's2', groupId: 'g1'), 0);
    expect(await env.db.select(env.db.studentCredits).get(), isEmpty);
  });

  group('إنشاء الفوج وتعديله', () {
    late GroupService groups;
    const slot = GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690);

    setUp(() async {
      groups = GroupService(
        env.db,
        env.writer,
        ScheduleService(env.db),
        cycles,
      );
      await env.db
          .into(env.db.teacherSubjects)
          .insert(
            TeacherSubjectsCompanion.insert(
              teacherId: 't1',
              subjectId: 'sub',
              updatedAt: 1,
            ),
          );
    });

    Future<Map<String, String>> errors(
      int sessions,
      GroupPayModel model, {
      int? price = 50000,
    }) => groups.validate(
      subjectId: 'sub',
      teacherId: 't1',
      roomId: null,
      sessionsPerCycle: sessions,
      ratePerStudent: null,
      monthlyPrice: price,
      slots: const [slot],
      payModel: model,
      hourlyRate: 1000,
    );

    test('دورة كاملة حتى 200 حصة، والشهر حتى 31', () async {
      expect(
        await errors(48, GroupPayModel.perHour),
        isNot(contains(GroupService.fieldCycleSize)),
      );
      expect(
        (await errors(201, GroupPayModel.perHour))[GroupService.fieldCycleSize],
        'عدد حصص الدورة كاملة من 1 إلى 200',
      );
      expect(
        (await errors(
          48,
          GroupPayModel.perStudent,
        ))[GroupService.fieldCycleSize],
        'عدد حصص الدورة من 1 إلى 31',
      );
      expect(
        (await errors(
          24,
          GroupPayModel.perHour,
          price: 0,
        ))[GroupService.fieldPrice],
        'أدخل سعر الدورة',
      );
    });

    test('ينشئ فوج دورة من 24 حصة يبرمجها كلها', () async {
      final created = await groups.create(
        subjectId: 'sub',
        teacherId: 't1',
        monthlyPrice: 50000,
        sessionsPerCycle: 24,
        slots: const [slot],
        startDate: '2026-11-07',
        payModel: GroupPayModel.perHour,
        hourlyRate: 1000,
      );
      expect(created.isCourse, isTrue);
      final sessions = await (env.db.select(
        env.db.sessions,
      )..where((s) => s.groupId.equals(created.id))).get();
      expect(sessions, hasLength(24));
      expect(sessions.map((s) => s.cycleNumber).toSet(), {1});
    });

    test('نوع الفوج لا يتغيّر بعد ربط تلاميذه به', () async {
      await expectLater(
        groups.update(
          'g1',
          teacherId: 't1',
          slots: const [slot],
          today: '2026-01-01',
          payModel: GroupPayModel.perStudent,
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.errors[GroupService.fieldPayModel],
            'pay model',
            'لا يتغيّر نوع خلاص الأستاذ (ومعه نوع الفوج) بعد ربط تلاميذه به',
          ),
        ),
      );
    });
  });
}
