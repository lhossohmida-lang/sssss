import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late ScheduleService schedule;
  late ClassService classes;
  late ClassAttendanceService attendance;
  late ClassFeeService fees;
  var today = DateTime(2026, 12, 20);

  Future<void> level(String id, String name, int order) => env.db
      .into(env.db.levels)
      .insert(
        LevelsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          name: name,
          stage: 'middle',
          sortOrder: order,
        ),
      );

  Future<String> period(
    String classId, {
    int weekday = 7,
    int start = 480,
    int end = 540,
    String teacherId = 't1',
    String? roomId,
  }) => classes.addPeriod(
    classId: classId,
    weekday: weekday,
    startMinutes: start,
    endMinutes: end,
    subjectId: 'sub',
    teacherId: teacherId,
    roomId: roomId,
  );

  Matcher fails(String field, String text) => isA<ValidationException>().having(
    (e) => e.errors[field],
    field,
    contains(text),
  );

  setUp(() async {
    env = TestEnv();
    schedule = ScheduleService(env.db);
    classes = ClassService(env.db, env.writer, schedule);
    attendance = ClassAttendanceService(env.db, env.writer);
    today = DateTime(2026, 12, 20);
    fees = ClassFeeService(env.db, env.writer, clock: () => today);
    await level('l1', '1 متوسط', 1);
    await level('l2', '2 متوسط', 2);
    await env.subject();
    await env.teacher();
    await env.teacher(id: 't2');
    await env.room();
    await env.room(id: 'r2');
    for (final id in ['s1', 's2', 's3']) {
      await env.student(id: id);
    }
  });

  tearDown(() => env.close());

  group('الأقسام', () {
    test('إنشاء قسم وعرضه مع سنته الدراسية', () async {
      final id = await classes.create(levelId: 'l1', name: '  أ  ');
      await classes.create(levelId: 'l2', name: 'أ');
      final all = await classes.watchAll().first;
      expect(all.map((c) => c.fullName), ['1 متوسط - أ', '2 متوسط - أ']);
      final firstYear = await classes.watchAll(levelId: 'l1').first;
      expect(firstYear.single.id, id);
      expect(firstYear.single.studentCount, 0);
    });

    test('لا يتكرر اسم القسم في السنة نفسها', () async {
      await classes.create(levelId: 'l1', name: 'أ');
      expect(
        () => classes.create(levelId: 'l1', name: 'أ'),
        throwsA(fails('name', 'يوجد قسم')),
      );
      expect(
        () => classes.create(levelId: 'l1', name: ' '),
        throwsA(fails('name', 'اكتب اسم القسم')),
      );
    });

    test('لا يُحذف قسم فيه تلاميذ، ويُحذف بعد إخراجهم', () async {
      final id = await classes.create(levelId: 'l1', name: 'أ');
      await classes.addStudent(id, 's1');
      expect(() => classes.delete(id), throwsA(fails('class', 'تلميذ')));
      await classes.removeStudent(id, 's1');
      await classes.delete(id);
      expect(await classes.watchAll().first, isEmpty);
    });

    test('التعديل يغيّر الاسم والرسوم', () async {
      final id = await classes.create(levelId: 'l1', name: 'أ');
      await classes.update(id, name: 'ب', monthlyFee: 5000);
      final item = (await classes.watchAll().first).single;
      expect(item.name, 'ب');
      expect(item.row.monthlyFee, 5000);
    });
  });

  group('برنامج الدراسة', () {
    late String a;
    late String b;

    setUp(() async {
      a = await classes.create(levelId: 'l1', name: 'أ', roomId: 'r1');
      b = await classes.create(levelId: 'l1', name: 'ب', roomId: 'r2');
    });

    test('الحصص مرتبة من الأحد إلى الخميس ثم بالوقت', () async {
      await period(a, weekday: 1, start: 600, end: 660);
      await period(a, weekday: 7, start: 600, end: 660);
      await period(a, weekday: 7, start: 480, end: 540);
      final periods = await classes.watchPeriods(a).first;
      expect(
        [for (final p in periods) '${p.weekday}:${p.startMinutes}'],
        ['7:480', '7:600', '1:600'],
      );
      expect(periods.first.teacherName, 'الأستاذ t1');
    });

    test('الجمعة والسبت عطلة', () async {
      expect(() => period(a, weekday: 5), throwsA(fails('weekday', 'عطلة')));
      expect(() => period(a, weekday: 6), throwsA(fails('weekday', 'عطلة')));
    });

    test('النهاية بعد البداية', () async {
      expect(
        () => period(a, start: 600, end: 600),
        throwsA(fails('time', 'بعد بدايتها')),
      );
    });

    test('حصتان للقسم نفسه لا تتداخلان', () async {
      await period(a, teacherId: 't1');
      expect(
        () => period(a, start: 510, end: 570, teacherId: 't2', roomId: 'r2'),
        throwsA(fails('time', 'القسم مشغول')),
      );
    });

    test('الأستاذ لا يدرّس قسمين في الوقت نفسه', () async {
      await period(a, teacherId: 't1');
      expect(
        () => period(b, teacherId: 't1'),
        throwsA(fails('time', 'القسم أ')),
      );
      // أستاذ آخر في قاعة أخرى: مقبول.
      await period(b, teacherId: 't2');
    });

    test('القاعة لا تُحجز لقسمين في الوقت نفسه', () async {
      await period(a, teacherId: 't1', roomId: 'r2');
      expect(
        () => period(b, teacherId: 't2'),
        throwsA(isA<ValidationException>()),
      );
    });

    test('حصة تبدأ حين تنتهي الأخرى لا تتعارض', () async {
      await period(a, start: 480, end: 540);
      await period(b, start: 540, end: 600, teacherId: 't1');
      expect(await classes.watchPeriods(b).first, hasLength(1));
    });

    test('تتعارض مع فوج دعم للأستاذ نفسه في الاتجاهين', () async {
      await env.group(teacherId: 't1');
      await env.slot(id: 'gs1', weekday: 7, start: 500, end: 560);
      expect(
        () => period(a, teacherId: 't1'),
        throwsA(fails('time', 'الفوج 1')),
      );
      await period(a, weekday: 1, teacherId: 't1');
      final conflicts = await schedule.slotConflicts(
        weekday: 1,
        startMinutes: 500,
        endMinutes: 560,
        teacherId: 't1',
      );
      expect(conflicts.single.className, 'أ');
    });

    test('تعديل الحصة لا يتعارض مع نفسها وحذفها يحرّر الوقت', () async {
      final id = await period(a);
      await classes.updatePeriod(
        id,
        weekday: 7,
        startMinutes: 490,
        endMinutes: 550,
        subjectId: 'sub',
        teacherId: 't1',
      );
      await classes.removePeriod(id);
      await period(b, teacherId: 't1');
      expect(await classes.watchPeriods(a).first, isEmpty);
    });
  });

  group('التلاميذ', () {
    test('للتلميذ قسم واحد في الوقت نفسه', () async {
      final a = await classes.create(levelId: 'l1', name: 'أ');
      final b = await classes.create(levelId: 'l1', name: 'ب');
      await classes.addStudent(a, 's1');
      expect(
        () => classes.addStudent(b, 's1'),
        throwsA(fails('student', 'القسم أ')),
      );
      await classes.removeStudent(a, 's1');
      await classes.addStudent(b, 's1');
      expect((await classes.classOf('s1'))!.id, b);
    });

    test('العودة إلى القسم تستأنف السطر القديم', () async {
      final a = await classes.create(levelId: 'l1', name: 'أ');
      await classes.addStudent(a, 's1');
      await classes.removeStudent(a, 's1');
      await classes.addStudent(a, 's1');
      final rows = await env.db.select(env.db.classStudents).get();
      expect(rows, hasLength(1));
      expect(rows.single.leftAt, isNull);
      expect(await classes.watchStudents(a).first, hasLength(1));
    });
  });

  group('الحضور', () {
    late String classId;
    late String periodId;

    setUp(() async {
      classId = await classes.create(levelId: 'l1', name: 'أ');
      periodId = await period(classId);
      for (final id in ['s1', 's2']) {
        await classes.addStudent(classId, id);
      }
    });

    test('حصة اليوم تُنشأ مرة واحدة وترفض غير يومها', () async {
      final first = await attendance.sessionFor(periodId, '2026-12-13');
      final again = await attendance.sessionFor(periodId, '2026-12-13');
      expect(again, first);
      expect(
        () => attendance.sessionFor(periodId, '2026-12-14'),
        throwsA(fails('date', 'ليس يوم')),
      );
    });

    test('تسجيل الحضور وعدّ الغيابات', () async {
      final session = await attendance.sessionFor(periodId, '2026-12-13');
      await attendance.mark(session, 's1', AttendanceStatus.absent);
      expect(await attendance.markRest(session, AttendanceStatus.present), 1);
      final roster = await attendance.watchRoster(session).first;
      expect(
        {for (final r in roster) r.studentId: r.status},
        {'s1': AttendanceStatus.absent, 's2': AttendanceStatus.present},
      );
      expect(await attendance.watchAbsenceCounts(classId).first, {'s1': 1});
      await attendance.clear(session, 's1');
      expect(await attendance.watchAbsenceCounts(classId).first, isEmpty);
    });
  });

  group('الرسوم', () {
    late String classId;

    setUp(() async {
      classId = await classes.create(levelId: 'l1', name: 'أ');
      await classes.addStudent(classId, 's1');
      await classes.addStudent(classId, 's2');
    });

    test('فترتان متداخلتان مرفوضتان', () async {
      await fees.addFeePeriod(
        classId: classId,
        studentId: 's1',
        fromDate: '2026-12-01',
        toDate: '2026-12-31',
        amount: 5000,
      );
      expect(
        () => fees.addFeePeriod(
          classId: classId,
          studentId: 's1',
          fromDate: '2026-12-15',
          toDate: '2027-01-14',
          amount: 5000,
        ),
        throwsA(fails('fromDate', 'تتداخل')),
      );
    });

    test('الدفع الجزئي ثم الكامل بأرقام وصولات متتالية', () async {
      final fee = await fees.addFeePeriod(
        classId: classId,
        studentId: 's1',
        fromDate: '2026-12-15',
        toDate: '2027-01-14',
        amount: 5000,
      );
      var status = await fees.watchStatuses(classId, graceDays: 7).first;
      expect(status['s1']!.state, ClassFeeState.unpaid);
      final first = await fees.pay(fee, 2000);
      status = await fees.watchStatuses(classId, graceDays: 7).first;
      expect(status['s1']!.state, ClassFeeState.partial);
      expect(status['s1']!.owed, 3000);
      expect(
        () => fees.pay(fee, 4000),
        throwsA(fails('amount', 'أكبر من الباقي')),
      );
      final second = await fees.pay(fee, 3000);
      expect(first, endsWith('-C000001'));
      expect(second, endsWith('-C000002'));
      status = await fees.watchStatuses(classId, graceDays: 7).first;
      expect(status['s1']!.state, ClassFeeState.paid);
      expect(
        () => fees.deleteFeePeriod(fee),
        throwsA(fails('fee', 'احذف الدفعات')),
      );
    });

    test('المتأخر بعد انقضاء المهلة فقط', () async {
      await fees.addFeePeriod(
        classId: classId,
        studentId: 's1',
        fromDate: '2026-12-01',
        toDate: '2026-12-31',
        amount: 5000,
      );
      await fees.addFeePeriod(
        classId: classId,
        studentId: 's2',
        fromDate: '2026-12-15',
        toDate: '2027-01-14',
        amount: 5000,
      );
      var late = await fees.watchLate(graceDays: 7).first;
      expect(late.map((l) => l.studentId), ['s1']);
      expect(late.single.className, '1 متوسط - أ');
      expect(late.single.owed, 5000);
      today = DateTime(2026, 12, 23);
      late = await fees.watchLate(graceDays: 7).first;
      expect(late.map((l) => l.studentId), ['s1', 's2']);
      // من غادر القسم لا يظهر في قائمة المتأخرين.
      await classes.removeStudent(classId, 's1');
      late = await fees.watchLate(graceDays: 7).first;
      expect(late.map((l) => l.studentId), ['s2']);
    });

    test('رقم الوصل المحذوف لا يُعاد', () async {
      final fee = await fees.addFeePeriod(
        classId: classId,
        studentId: 's1',
        fromDate: '2026-12-01',
        toDate: '2026-12-31',
        amount: 5000,
      );
      await fees.pay(fee, 1000);
      final payment = (await fees.watchPayments(fee).first).single;
      await fees.deletePayment(payment.id);
      expect(await fees.pay(fee, 1000), endsWith('-C000002'));
    });
  });

  test('الجداول تُكتب عبر الكاتب فتُزامَن', () async {
    await classes.create(levelId: 'l1', name: 'أ');
    final queued = await env.db
        .customSelect(
          "SELECT COUNT(*) AS n FROM outbox WHERE target_table = 'school_classes'",
        )
        .getSingle();
    expect(queued.read<int>('n'), 1);
  });
}
