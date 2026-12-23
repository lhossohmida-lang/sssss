import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// خلاص الأستاذ بالساعة في الأفواج: أجر الساعة × مدة كل حصة منعقدة، دون انتظار دفع التلاميذ.
void main() {
  late TestEnv env;
  late DuesService dues;
  late PayoutService payouts;

  /// حصة من 10:00 إلى 11:30 (90 دقيقة) في الدورة الأولى.
  Future<void> session(
    int n, {
    bool closed = true,
    String status = 'normal',
    int start = 600,
    int end = 690,
  }) => env.db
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
          startMinutes: start,
          endMinutes: end,
          status: Value(status),
          closedAt: Value(closed ? 5 : null),
        ),
      );

  Future<void> hourly(int rate) =>
      (env.db.update(env.db.groups)..where((g) => g.id.equals('g1'))).write(
        GroupsCompanion(
          payModel: const Value('perHour'),
          hourlyRate: Value(rate),
        ),
      );

  setUp(() async {
    env = TestEnv();
    dues = DuesService(env.db, env.writer);
    payouts = PayoutService(env.db, env.writer, dues);
    await env.subject();
    await env.teacher();
    await env.group(rate: 1000);
    await env.student();
    await env.enroll(id: 'e1', studentId: 's1');
  });
  tearDown(() => env.close());

  test('فوج جديد «على كل تلميذ» افتراضياً', () async {
    final group = await env.db.select(env.db.groups).getSingle();
    expect(GroupPayModel.of(group.payModel), GroupPayModel.perStudent);
    expect(group.hourlyRate, isNull);
    expect(GroupPayModel.of('مجهول'), GroupPayModel.perStudent);
  });

  test('أجر كل حصة منعقدة بمدتها، ولا ينتظر دفع التلاميذ', () async {
    await hourly(800);
    await session(1);
    await session(2, start: 840, end: 960); // ساعتان
    await session(3, status: 'cancelled'); // ملغاة: لا تُحسب
    await session(4, closed: false); // لم تنعقد بعد
    final payout = await payouts.compute('g1', 1);
    expect(payout.payModel, GroupPayModel.perHour);
    expect(payout.hourlyRate, 800);
    expect(payout.lines, hasLength(2));
    expect(payout.lines.first.isSession, isTrue);
    expect(payout.lines.first.sessionId, 'se1');
    expect(payout.lines.first.earned, 1200); // 800 × 1.5
    expect(payout.lines.last.earned, 1600); // 800 × 2
    expect(payout.earned, 2800);
    expect(payout.pending, 0);
    expect(payout.minutes, 210);
  });

  test('حصة لم تُغلق وسُجّل فيها حضور تُحسب منعقدة', () async {
    await hourly(600);
    await session(1, closed: false);
    await env.db
        .into(env.db.attendance)
        .insert(
          AttendanceCompanion.insert(
            id: 'a1',
            createdAt: 1,
            updatedAt: 1,
            sessionId: 'se1',
            studentId: 's1',
            status: 'absent',
            method: 'manual',
          ),
        );
    expect((await payouts.compute('g1', 1)).earned, 900);
  });

  test('خلاص الدورة ودفع الأستاذ ووصله بأسطر الحصص', () async {
    await hourly(1000);
    for (var n = 1; n <= 3; n++) {
      await session(n);
    }
    final saved = await payouts.createCyclePayout('g1', 1);
    expect(saved.amount, 4500);
    final lines = PayoutService.linesOf(saved);
    expect(lines.first.minutes, 90);
    expect(lines.first.date, '2026-11-11');
    expect(lines.first.start, 600);
    expect(lines.first.end, 690);
    const label = 'حصة 2026-11-11 · 10:00–11:30 · 1 سا 30 د';
    expect(lines.first.sessionLabel, label);

    final detail = await PayoutQueries(env.db, payouts).detail(saved.id);
    expect(detail!.payModel, GroupPayModel.perHour);
    expect(detail.hourlyRate, 1000);
    expect(detail.lines.first.name, label);

    final account = await payouts.teacherAccount('g1');
    expect(account.earned, 4500);
    final payment = await payouts.payTeacher(
      groupId: 'g1',
      amount: 4500,
      receiptPrefix: 'A',
    );
    final statement = TeacherStatement.tryParse(payment.details)!;
    expect(statement.students, hasLength(3));
    expect(statement.students.first.name, label);
    expect(statement.teacher, 4500);
    // دفعة الأستاذ غطّت الخلاصة.
    final row = await env.db.select(env.db.teacherPayouts).getSingle();
    expect(row.paidAt, isNotNull);
  });

  group('الوقت المسجَّل للحصة', () {
    late SessionTimeService times;

    setUp(() {
      times = SessionTimeService(
        env.db,
        env.writer,
        payouts,
        clock: () => DateTime(2026, 11, 30, 12),
      );
    });

    test('يُحسب به إن سُجّل، وإلا فبمدتها المبرمجة', () async {
      await hourly(800);
      await session(1); // 90 دقيقة كما بُرمجت
      await session(2, start: 840, end: 930);
      await times.setActual('se2', start: 850, end: 970); // 14:10–16:10
      final payout = await payouts.compute('g1', 1);
      expect([for (final l in payout.lines) l.earned], [1200, 1600]);
      expect(payout.earned, 2800);
      expect(payout.minutes, 210);
      expect(
        payout.lines.last.sessionLabel,
        'حصة 2026-11-12 · 14:10–16:10 · 2 سا',
      );

      // الرجوع إلى المبرمج يعيد المبلغ.
      await times.setActual('se2', start: null, end: null);
      final back = await payouts.compute('g1', 1);
      expect(back.earned, 2400);
      expect(back.lines.last.start, 840);
      expect(back.lines.last.end, 930);
    });

    test('مبلغ كل حصة يُقرَّب وحده، والمجموع مجموع الأسطر', () async {
      await hourly(800);
      for (var n = 1; n <= 3; n++) {
        await session(n);
        await times.setActual('se$n', start: 600, end: 700); // 100 دقيقة
      }
      final payout = await payouts.compute('g1', 1);
      expect([for (final l in payout.lines) l.earned], [1330, 1330, 1330]);
      expect(payout.earned, 3990);
      expect(payout.minutes, 300);
    });

    test('حصة بدأت وسُجّل وقتها تُحسب ولو لم تُغلق', () async {
      await hourly(600);
      await session(1, closed: false);
      expect((await payouts.compute('g1', 1)).earned, 0);
      await times.setActual('se1', start: 600, end: 660);
      expect((await payouts.compute('g1', 1)).earned, 600);
      // وإن أُلغيت بعد ذلك خرجت من الحساب.
      await CycleService(env.db, env.writer).cancelSession('se1');
      expect((await payouts.compute('g1', 1)).earned, 0);
    });

    test('خلاصة لم تُسلَّم تتبع الوقت المسجَّل', () async {
      await hourly(1000);
      await session(1);
      await session(2);
      final saved = await payouts.createCyclePayout('g1', 1);
      expect(saved.amount, 3000);
      await times.setActual('se1', start: 600, end: 720);
      final row = await env.db.select(env.db.teacherPayouts).getSingle();
      expect(row.amount, 3500);
      final line = PayoutService.linesOf(row).first;
      expect(line.start, 600);
      expect(line.end, 720);
    });

    test('ما سُلِّم للأستاذ لا يتغيّر، والفرق خلاص جديد يُسلَّم', () async {
      await hourly(1000);
      await session(1);
      final saved = await payouts.createCyclePayout('g1', 1);
      await payouts.markPaid(saved.id, paidBy: 'u1');
      Future<TeacherPayoutRow> handed() => (env.db.select(
        env.db.teacherPayouts,
      )..where((p) => p.id.equals(saved.id))).getSingle();
      final before = await handed();
      final queries = PayoutQueries(env.db, payouts);
      Future<List<PayoutItem>> open() =>
          queries.list(status: PayoutStatus.unpaid);

      await times.setActual('se1', start: 600, end: 720); // 2000
      expect(await handed(), before);
      expect((await payouts.teacherAccount('g1')).balance, 500);
      final difference = (await open()).single;
      expect(difference.due, 500);
      expect(difference.isRelease, isTrue);
      expect(difference.kindLabel, 'فرق في ساعات الحصص');
      expect((await queries.summary()).unpaid, 500);

      // تصحيح ثانٍ يغيّر الفرق نفسه ولا يضيف خلاصاً آخر.
      await times.setActual('se1', start: 600, end: 750); // 2500
      expect((await open()).single.id, difference.id);
      expect((await open()).single.due, 1000);

      // وقت أقصر مما سُلِّم: لا خلاص، والزيادة عليه في رصيده.
      await times.setActual('se1', start: 600, end: 660); // 1000
      expect(await handed(), before);
      expect(await open(), isEmpty);
      expect((await payouts.teacherAccount('g1')).balance, -500);

      // الرجوع إلى الأطول يعيد الفرق، ويُسلَّم فيتوازن الحساب.
      await times.setActual('se1', start: 600, end: 720);
      final again = (await open()).single;
      expect(again.due, 500);
      await payouts.markPaid(again.id, paidBy: 'u1', confirmed: 500);
      expect((await payouts.teacherAccount('g1')).balance, 0);
      expect(await open(), isEmpty);
      expect(await handed(), before);
    });

    test('حصة طالت وأخرى قصرت بعد التسليم: الفرق هو الصافي', () async {
      await hourly(1000);
      await session(1);
      await session(2);
      final saved = await payouts.createCyclePayout('g1', 1);
      await payouts.markPaid(saved.id, paidBy: 'u1'); // 3000
      final queries = PayoutQueries(env.db, payouts);
      Future<PayoutItem> open() async =>
          (await queries.list(status: PayoutStatus.unpaid)).single;

      await times.setActual('se1', start: 600, end: 720); // +500
      expect((await open()).due, 500);
      await times.setActual('se2', start: 600, end: 672); // 1200: -300
      expect((await open()).due, 200);
      expect((await payouts.teacherAccount('g1')).balance, 200);

      await payouts.markPaid((await open()).id, paidBy: 'u1', confirmed: 200);
      expect((await payouts.teacherAccount('g1')).balance, 0);
      await times.setActual('se2', start: null, end: null); // عادت 1500
      expect((await open()).due, 300);
      expect((await payouts.teacherAccount('g1')).balance, 300);
    });

    test('التراجع عن وقت غيّر خلاصاً مسلَّماً يزيل فرقه', () async {
      await hourly(1000);
      await session(1);
      final saved = await payouts.createCyclePayout('g1', 1);
      await payouts.markPaid(saved.id, paidBy: 'u1');
      await times.setActual('se1', start: 600, end: 720);
      final entry =
          await (env.db.select(env.db.undoEntries)
                ..orderBy([(u) => OrderingTerm.desc(u.seq)])
                ..limit(1))
              .getSingle();
      await env.writer.undoOperation(entry.operationId);
      expect((await payouts.teacherAccount('g1')).balance, 0);
      expect((await PayoutQueries(env.db, payouts).summary()).unpaid, 0);
    });

    test('فرق دُفع من صفحة الفوج قبل أن يُسجَّل لا يُطلب مرة ثانية', () async {
      await hourly(1000);
      await session(1);
      await session(2);
      await times.setActual('se1', start: 600, end: 720); // 2000 + 1500
      await payouts.payTeacher(groupId: 'g1', amount: 3500, receiptPrefix: 'A');
      final saved = await payouts.createCyclePayout('g1', 1);
      expect(saved.paidAt, isNotNull);
      await times.setActual('se2', start: 600, end: 720); // +500
      final queries = PayoutQueries(env.db, payouts);
      expect((await queries.summary()).unpaid, 500);
      await payouts.payTeacher(groupId: 'g1', amount: 500, receiptPrefix: 'A');
      expect((await queries.summary()).unpaid, 0);
      expect((await payouts.teacherAccount('g1')).balance, 0);
    });

    test('دفعة «دفع الأستاذ» ووصلها يبقيان كما كانا', () async {
      await hourly(1000);
      await session(1);
      final payment = await payouts.payTeacher(
        groupId: 'g1',
        amount: 1500,
        receiptPrefix: 'A',
      );
      await times.setActual('se1', start: 600, end: 720);
      final row = await env.db.select(env.db.teacherPayments).getSingle();
      expect(row.amount, 1500);
      expect(row.details, payment.details);
      final account = await payouts.teacherAccount('g1');
      expect(account.earned, 2000);
      expect(account.remaining, 500);
    });

    test('تفصيل محفوظ قبل الوقت يُقرأ كما كان', () {
      final line = PayoutLine.fromJson(const {
        'student_id': 'h:se1',
        'attended': 1,
        'covered': 1,
        'earned': 1500,
        'full': 1500,
        'minutes': 90,
        'date': '2026-11-11',
      });
      expect(line.start, isNull);
      expect(line.end, isNull);
      expect(line.sessionLabel, 'حصة 2026-11-11 · 1 سا 30 د');
      expect(line.toJson().keys, isNot(contains('start')));
      expect(line.toJson().keys, isNot(contains('end')));
      expect(line.withEarned(100).sessionLabel, line.sessionLabel);
    });

    test('فوج «على كل تلميذ» لا يتغيّر حسابه بالوقت المسجَّل', () async {
      await session(1);
      final before = (await payouts.compute('g1', 1)).earned;
      await times.setActual('se1', start: 600, end: 900);
      expect((await payouts.compute('g1', 1)).earned, before);
    });
  });

  test('رفع أجر الساعة يُعيد حساب ما لم يُسلَّم وحده', () async {
    await hourly(1000);
    await session(1);
    final saved = await payouts.createCyclePayout('g1', 1);
    expect(saved.amount, 1500);
    await hourly(1200);
    await payouts.syncOpenPayouts('g1');
    final row = await env.db.select(env.db.teacherPayouts).getSingle();
    expect(row.amount, 1800);
  });

  test('الدورات المنتهية لا يُصرف عنها مرتين', () async {
    await hourly(1000);
    await session(1);
    final saved = await payouts.createCyclePayout('g1', 1);
    await payouts.markPaid(saved.id, paidBy: 'u1');
    expect(await payouts.releasePending('g1'), isEmpty);
  });

  group('إنشاء الفوج وتعديله', () {
    late GroupService groups;
    const slot = GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690);

    setUp(() async {
      groups = GroupService(
        env.db,
        env.writer,
        ScheduleService(env.db),
        CycleService(env.db, env.writer),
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

    test('«بالساعة» يحتاج أجر ساعة موجباً من مضاعفات 10', () async {
      Future<Map<String, String>> errors(int? rate) => groups.validate(
        subjectId: 'sub',
        teacherId: 't1',
        roomId: null,
        sessionsPerCycle: 8,
        ratePerStudent: null,
        slots: const [slot],
        payModel: GroupPayModel.perHour,
        hourlyRate: rate,
      );
      expect((await errors(null))[GroupService.fieldHourlyRate], isNotNull);
      expect((await errors(0))[GroupService.fieldHourlyRate], isNotNull);
      expect((await errors(805))[GroupService.fieldHourlyRate], isNotNull);
      expect(await errors(800), isNot(contains(GroupService.fieldHourlyRate)));
    });

    test('ينشئ فوجاً بالساعة ويحفظ نوعه وأجره', () async {
      final group = await groups.create(
        subjectId: 'sub',
        teacherId: 't1',
        monthlyPrice: 2000,
        slots: const [slot],
        startDate: '2026-11-07',
        payModel: GroupPayModel.perHour,
        hourlyRate: 700,
      );
      expect(group.payModel, 'perHour');
      expect(group.hourlyRate, 700);
    });

    test('تغيير النوع ممكن قبل الدفع للأستاذ وممنوع بعده', () async {
      // نوع الفوج لا يتغيّر بعد ربط تلاميذه (فوج الدورة): يُجرَّب على فوج بلا تلاميذ.
      await env.db.delete(env.db.groupStudents).go();
      await groups.update(
        'g1',
        teacherId: 't1',
        slots: const [slot],
        today: '2026-11-01',
        payModel: GroupPayModel.perHour,
        hourlyRate: 900,
      );
      var group = await env.db.select(env.db.groups).getSingle();
      expect(group.payModel, 'perHour');
      expect(group.hourlyRate, 900);

      await session(1);
      await payouts.payTeacher(groupId: 'g1', amount: 100, receiptPrefix: 'A');
      await expectLater(
        groups.update(
          'g1',
          teacherId: 't1',
          slots: const [slot],
          today: '2026-11-01',
          payModel: GroupPayModel.perStudent,
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.errors.keys,
            'keys',
            contains(GroupService.fieldPayModel),
          ),
        ),
      );
      // أجر الساعة نفسه يبقى قابلاً للتعديل.
      await groups.update(
        'g1',
        teacherId: 't1',
        slots: const [slot],
        today: '2026-11-01',
        hourlyRate: 1000,
      );
      group = await env.db.select(env.db.groups).getSingle();
      expect(group.hourlyRate, 1000);
    });
  });

  test('ترقية قاعدة من النسخة 15 تضيف عمودي الخلاص بالساعة', () async {
    final dir = await Directory.systemTemp.createTemp('mig15');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/school.sqlite');
    final old = TestEnv(executor: NativeDatabase(file));
    await old.subject();
    await old.teacher();
    await old.group(rate: 1000);
    await old.db.customStatement('ALTER TABLE "groups" DROP COLUMN pay_model');
    await old.db.customStatement(
      'ALTER TABLE "groups" DROP COLUMN hourly_rate',
    );
    await old.db.customStatement('PRAGMA user_version = 15');
    await old.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    final group = await db.select(db.groups).getSingle();
    expect(group.payModel, 'perStudent');
    expect(group.hourlyRate, isNull);
    expect(group.ratePerStudent, 1000);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, db.schemaVersion);
    expect(db.schemaVersion, greaterThanOrEqualTo(16));
  });
}
