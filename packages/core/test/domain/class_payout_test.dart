import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// أجر أساتذة الأقسام بكل نماذجه (§4.11). نوفمبر 2026 فيه 22 يوم دراسة (الأحد إلى الخميس).
void main() {
  late TestEnv env;
  late ClassService classes;
  late ClassAttendanceService attendance;
  late ClassPayoutService payouts;
  late String classA;
  late String classB;

  const month = (from: '2026-11-01', to: '2026-11-30');

  Future<String> period(
    String classId, {
    int weekday = DateTime.sunday,
    int start = 480,
    int end = 540,
    String subjectId = 'sub',
    String teacherId = 't1',
  }) => classes.addPeriod(
    classId: classId,
    weekday: weekday,
    startMinutes: start,
    endMinutes: end,
    subjectId: subjectId,
    teacherId: teacherId,
  );

  /// حصة منعقدة بتاريخ [date]: يحضرها [present] من تلاميذ القسم.
  Future<String> held(
    String periodId,
    String date, {
    List<String> present = const ['s1'],
  }) async {
    final session = await attendance.sessionFor(periodId, date);
    for (final student in present) {
      await attendance.mark(session, student, AttendanceStatus.present);
    }
    return session;
  }

  Future<ClassPayStatement> statementOf(String teacherId) =>
      payouts.statement(teacherId, from: month.from, to: month.to);

  Future<String> rule(
    TeacherPayModel model, {
    String teacherId = 't1',
    String? classId,
    String? subjectId,
    int rate = 0,
    int baseAmount = 0,
    String countBasis = 'present',
    List<PayTier> tiers = const [],
    int? percent,
    int absenceDeduction = 0,
    int lateDeductionPerMinute = 0,
    bool weightByHours = true,
    String validFrom = '2026-11-01',
  }) => payouts.saveRule(
    teacherId: teacherId,
    classId: classId,
    subjectId: subjectId,
    model: model,
    rate: rate,
    baseAmount: baseAmount,
    countBasis: countBasis,
    tiers: tiers,
    percent: percent,
    absenceDeduction: absenceDeduction,
    lateDeductionPerMinute: lateDeductionPerMinute,
    weightByHours: weightByHours,
    validFrom: validFrom,
  );

  setUp(() async {
    env = TestEnv();
    classes = ClassService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      clock: () => DateTime(2026, 11, 1),
    );
    attendance = ClassAttendanceService(env.db, env.writer);
    payouts = ClassPayoutService(
      env.db,
      env.writer,
      clock: () => DateTime(2026, 11, 30),
    );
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
    await env.subject(id: 'sub2');
    await env.teacher(id: 't1');
    await env.teacher(id: 't2');
    await env.room(id: 'r1');
    await env.room(id: 'r2');
    for (final id in ['s1', 's2', 's3']) {
      await env.student(id: id);
    }
    classA = await classes.create(levelId: 'l1', name: 'أ', roomId: 'r1');
    classB = await classes.create(levelId: 'l1', name: 'ب', roomId: 'r2');
    for (final student in ['s1', 's2']) {
      await classes.addStudent(classA, student);
    }
    await classes.addStudent(classB, 's3');
  });

  tearDown(() => env.close());

  test(
    'مادتان في قسمين بأجرين: قاعدة عامة بالساعة وقاعدة قسم بالحصة',
    () async {
      await rule(TeacherPayModel.perHour, rate: 600);
      await rule(TeacherPayModel.perSession, classId: classB, rate: 1500);
      final a = await period(classA, end: 570);
      final b = await period(classB, subjectId: 'sub2', start: 600, end: 660);
      await held(a, '2026-11-01');
      await held(b, '2026-11-01', present: ['s3']);
      // لم تنعقد: لا تلاميذ ولا أستاذ.
      await attendance.sessionFor(a, '2026-11-08');
      final statement = await statementOf('t1');
      expect(statement.total, 900 + 1500);
      expect(
        statement.lines.map((l) => (l.kind, l.sessions, l.amount)),
        containsAll([('sessions', 1, 900), ('sessions', 1, 1500)]),
      );
    },
  );

  test(
    'راتب ثابت لقسم وبالساعة لقسم آخر، والشهر الجزئي بنسبة أيام الدراسة',
    () async {
      await rule(
        TeacherPayModel.monthlySalary,
        classId: classA,
        baseAmount: 22000,
      );
      await rule(TeacherPayModel.perHour, classId: classB, rate: 600);
      final a = await period(classA);
      final b = await period(classB, start: 600, end: 660);
      await held(a, '2026-11-01');
      await held(b, '2026-11-01', present: ['s3']);
      var statement = await statementOf('t1');
      expect(statement.total, 22000 + 600);
      // راتب يسري من 16 نوفمبر: 11 يوم دراسة من 22.
      await rule(
        TeacherPayModel.monthlySalary,
        teacherId: 't2',
        baseAmount: 22000,
        validFrom: '2026-11-16',
      );
      statement = await statementOf('t2');
      expect(statement.total, 11000);
      expect(statement.lines.single.detail, contains('11/22'));
    },
  );

  test(
    'على كل تلميذ: الغائب دون رخصة يُحسب للأستاذ والغائب برخصة لا يُحسب',
    () async {
      await rule(TeacherPayModel.perStudentPerSession, rate: 300);
      final a = await period(classA);
      final absent = await held(a, '2026-11-01');
      await attendance.mark(absent, 's2', AttendanceStatus.absent);
      final excused = await held(a, '2026-11-08');
      await attendance.mark(excused, 's2', AttendanceStatus.excused);
      // الحصة الأولى: حاضر وغائب دون رخصة (2 × 300)، الثانية: حاضر وحده (300).
      expect((await statementOf('t1')).total, 900);
    },
  );

  test('شرائح العدد: بالحاضرين وبالمنتسبين', () async {
    const tiers = [
      PayTier(from: 1, to: 1, amount: 1000),
      PayTier(from: 2, to: null, amount: 2000),
    ];
    await rule(TeacherPayModel.perSessionByCount, tiers: tiers);
    await rule(
      TeacherPayModel.perSessionByCount,
      teacherId: 't2',
      tiers: tiers,
      countBasis: 'enrolled',
    );
    final a = await period(classA);
    final a2 = await period(classA, start: 600, end: 660, teacherId: 't2');
    await held(a, '2026-11-01');
    await held(a2, '2026-11-01');
    // حاضر واحد ← الشريحة الأولى؛ منتسبان ← الثانية.
    expect((await statementOf('t1')).total, 1000);
    expect((await statementOf('t2')).total, 2000);
  });

  test(
    'البديل يأخذ الحصة بقاعدته، والغياب برخصة بلا خصم، والغياب بخصم',
    () async {
      await rule(TeacherPayModel.perSession, rate: 1000, absenceDeduction: 500);
      await rule(TeacherPayModel.perSession, teacherId: 't2', rate: 1200);
      final a = await period(classA);
      final substituted = await held(a, '2026-11-01');
      await attendance.setTeacherStatus(
        substituted,
        ClassTeacherStatus.substitute,
        substituteId: 't2',
      );
      final excused = await attendance.sessionFor(a, '2026-11-08');
      await attendance.setTeacherStatus(excused, ClassTeacherStatus.excused);
      final absent = await attendance.sessionFor(a, '2026-11-15');
      await attendance.setTeacherStatus(absent, ClassTeacherStatus.absent);
      await held(a, '2026-11-22');
      final t1 = await statementOf('t1');
      expect(t1.total, 1000 - 500);
      expect(t1.lines.where((l) => l.kind == 'absence').single.amount, -500);
      expect((await statementOf('t2')).total, 1200);
    },
  );

  test('الملغاة لا تُحسب، والتعويضية تُحسب، والتأخر يُخصم بالدقيقة', () async {
    await rule(
      TeacherPayModel.perSession,
      rate: 1000,
      lateDeductionPerMinute: 10,
    );
    final a = await period(classA);
    final cancelled = await held(a, '2026-11-01');
    await attendance.cancelSession(cancelled);
    final makeup = await attendance.addMakeup(
      classId: classA,
      date: '2026-11-04',
      startMinutes: 900,
      endMinutes: 960,
      subjectId: 'sub',
      teacherId: 't1',
    );
    await attendance.mark(makeup, 's1', AttendanceStatus.present);
    final late = await attendance.sessionFor(a, '2026-11-08');
    await attendance.setTeacherStatus(
      late,
      ClassTeacherStatus.late,
      lateMinutes: 7,
    );
    final statement = await statementOf('t1');
    expect(statement.total, 1000 + 1000 - 70);
  });

  test('تغيير القاعدة في منتصف الشهر: كل حصة بقاعدتها', () async {
    final first = await rule(TeacherPayModel.perSession, rate: 1000);
    await rule(TeacherPayModel.perSession, rate: 2000, validFrom: '2026-11-16');
    final old = await (env.db.select(
      env.db.teacherPayRules,
    )..where((r) => r.id.equals(first))).getSingle();
    expect(old.validTo, '2026-11-15');
    final a = await period(classA);
    await held(a, '2026-11-08');
    await held(a, '2026-11-22');
    expect((await statementOf('t1')).total, 3000);
  });

  test('على كل تلميذ في الشهر موزعاً بالساعات، ونسبة من الرسوم', () async {
    await rule(TeacherPayModel.perStudentPerMonth, rate: 1000);
    await rule(
      TeacherPayModel.percentOfFees,
      teacherId: 't2',
      percent: 10,
      weightByHours: false,
    );
    final a = await period(classA);
    final a2 = await period(classA, start: 600, end: 660, teacherId: 't2');
    await held(a, '2026-11-01');
    await held(a2, '2026-11-01');
    final fee = await ClassFeeService(env.db, env.writer).addFeePeriod(
      classId: classA,
      studentId: 's1',
      fromDate: '2026-11-01',
      toDate: '2026-11-30',
      amount: 10000,
    );
    await env.db
        .into(env.db.classFeePayments)
        .insert(
          ClassFeePaymentsCompanion.insert(
            id: 'pay1',
            createdAt: 1,
            updatedAt: 1,
            feeId: fee,
            studentId: 's1',
            amount: 10000,
            receiptNumber: 'X-C000001',
            paidAt: DateTime(2026, 11, 10).millisecondsSinceEpoch,
            paidBy: 'u1',
          ),
        );
    // منتسبان × 1000 × نصف ساعات القسم.
    expect((await statementOf('t1')).total, 1000);
    expect((await statementOf('t2')).total, 1000);
  });

  test('حصة بلا قاعدة تظهر للتنبيه بلا مبلغ', () async {
    final a = await period(classA);
    await held(a, '2026-11-01');
    final statement = await statementOf('t1');
    expect(statement.total, 0);
    expect(statement.unruledSessions, 1);
  });

  test('التحقق من القاعدة والشرائح', () async {
    Matcher fails(String field) => throwsA(
      isA<ValidationException>().having(
        (e) => e.errors.keys,
        'keys',
        contains(field),
      ),
    );
    expect(() => rule(TeacherPayModel.perSession), fails('rate'));
    expect(() => rule(TeacherPayModel.monthlySalary), fails('baseAmount'));
    expect(
      () => rule(TeacherPayModel.percentOfFees, percent: 120),
      fails('percent'),
    );
    expect(
      PayTier.validate(const [PayTier(from: 2, to: null, amount: 1)]),
      contains('من تلميذ واحد'),
    );
    expect(
      PayTier.validate(const [
        PayTier(from: 1, to: 5, amount: 1),
        PayTier(from: 7, to: null, amount: 2),
      ]),
      contains('تبدأ من 6'),
    );
    expect(
      PayTier.validate(const [
        PayTier(from: 1, to: null, amount: 1),
        PayTier(from: 2, to: 3, amount: 2),
      ]),
      contains('المفتوحة'),
    );
    expect(
      PayTier.validate(const [
        PayTier(from: 1, to: 5, amount: 1),
        PayTier(from: 6, to: null, amount: 2),
      ]),
      isNull,
    );
  });

  test('الدفع بوصل: لا يتجاوز الباقي، ورقم المحذوف لا يُعاد', () async {
    await rule(TeacherPayModel.perSession, rate: 1000);
    final a = await period(classA);
    await held(a, '2026-11-01');
    await held(a, '2026-11-08');
    expect((await payouts.account('t1')).remaining, 2000);
    await expectLater(
      payouts.pay(teacherId: 't1', amount: 2500),
      throwsA(isA<ValidationException>()),
    );
    final first = await payouts.pay(teacherId: 't1', amount: 500);
    final sms = await env.db.select(env.db.smsQueue).getSingle();
    expect(sms.kind, SmsTemplateKeys.teacherPaid);
    expect(sms.message, contains('استلمت 500 دج عن حصص الأقسام، وصل '));
    expect(first.receiptNumber, endsWith('-K00001'));
    expect(first.dueBefore, 2000);
    expect(first.details, contains('lines'));
    var account = await payouts.account('t1');
    expect(account.paid, 500);
    expect(account.remaining, 1500);
    await payouts.deletePayment(first.id);
    final second = await payouts.pay(teacherId: 't1', amount: 2000);
    expect(second.receiptNumber, endsWith('-K00002'));
    account = await payouts.account('t1');
    expect(account.remaining, 0);
    final balances = await payouts.balances();
    expect(balances.map((b) => b.teacherId), ['t1']);
    expect(balances.single.account.earned, 2000);
  });

  test(
    'التقرير الشهري والإحصائيات يضمّان رسوم الأقسام وأجور أساتذتها',
    () async {
      final fee = await ClassFeeService(env.db, env.writer).addFeePeriod(
        classId: classA,
        studentId: 's1',
        fromDate: '2026-11-01',
        toDate: '2026-11-30',
        amount: 8000,
      );
      await env.db
          .into(env.db.classFeePayments)
          .insert(
            ClassFeePaymentsCompanion.insert(
              id: 'fee-pay',
              createdAt: 1,
              updatedAt: 1,
              feeId: fee,
              studentId: 's1',
              amount: 8000,
              receiptNumber: 'X-C000001',
              paidAt: DateTime(2026, 11, 10).millisecondsSinceEpoch,
              paidBy: 'u1',
            ),
          );
      await env.db
          .into(env.db.classTeacherPayments)
          .insert(
            ClassTeacherPaymentsCompanion.insert(
              id: 'teacher-pay',
              createdAt: 1,
              updatedAt: 1,
              teacherId: 't1',
              amount: 3000,
              receiptNumber: 'X-K00001',
              paidAt: DateTime(2026, 11, 12).millisecondsSinceEpoch,
              paidBy: 'u1',
            ),
          );
      final report = await MonthlyFinanceReports(env.db).load('2026-11');
      expect(report.classFeeAmount, 8000);
      expect(report.classFeeCount, 1);
      expect(report.classTeacherPayAmount, 3000);
      expect(report.receivedAmount, 8000);
      expect(report.outgoingAmount, 3000);
      expect(report.netAmount, 5000);
      expect(
        (await MonthlyFinanceReports(env.db).load('2026-10')).netAmount,
        0,
      );

      final snapshot = await StatisticsService(env.db)
          .load(2026, const StatisticsScope(payments: true, payouts: true));
      expect(snapshot.months[10].receipts, 8000);
      expect(snapshot.months[10].payouts, 3000);
    },
  );
}
