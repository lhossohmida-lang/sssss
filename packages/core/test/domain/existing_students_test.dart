import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// إضافة تلاميذ مسجَّلين دفعة واحدة إلى فوج أو قسم أو حصة، والقوائم التي يُختارون منها: لا عدد أقصى،
/// ومن تعذّرت إضافته لا يوقف غيره، والكل عملية تراجع واحدة.
void main() {
  late TestEnv env;
  late DuesService dues;
  late CycleService cycles;
  late GroupService groups;
  late EnrolmentService enrolments;
  late PaymentService payments;

  setUp(() async {
    env = TestEnv()..time = DateTime(2026, 11, 14, 10).millisecondsSinceEpoch;
    dues = DuesService(env.db, env.writer);
    cycles = CycleService(env.db, env.writer);
    groups = GroupService(env.db, env.writer, ScheduleService(env.db), cycles);
    enrolments = EnrolmentService(env.db, env.writer, dues, cycles);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(7)),
    );
    await env.subject();
    await env.teacher();
    await env.room();
    await env.db
        .into(env.db.teacherSubjects)
        .insert(
          TeacherSubjectsCompanion.insert(
            teacherId: 't1',
            subjectId: 'sub',
            updatedAt: 1,
          ),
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
  });
  tearDown(() => env.close());

  Future<List<String>> pupils(int count, {String prefix = 's'}) async {
    final ids = [for (var i = 0; i < count; i++) '$prefix$i'];
    await env.db.transaction(() async {
      for (final id in ids) {
        await env.student(id: id);
      }
    });
    return ids;
  }

  Future<int> live(String table) async =>
      (await env.db
              .customSelect(
                'SELECT COUNT(*) AS c FROM $table WHERE deleted_at IS NULL',
              )
              .getSingle())
          .read<int>('c');

  group('الفوج', () {
    test('التراجع مرة واحدة يُخرج كل من أُضيفوا معاً', () async {
      await env.group();
      final ids = await pupils(12);
      await enrolments.enrolAll(groupId: 'g1', studentIds: ids);
      expect(await live('group_students'), 12);
      await UndoService(env.db, env.writer).undoLatest();
      expect(await live('group_students'), 0);
    });

    test('من غادر الفوج ثم عاد يعود بسطره نفسه', () async {
      await env.group();
      await pupils(2);
      await env.enroll(id: 'old', studentId: 's0');
      await env.db.customStatement(
        "UPDATE group_students SET left_at = 9 WHERE id = 'old'",
      );
      final result = await enrolments.enrolAll(
        groupId: 'g1',
        studentIds: ['s0', 's1'],
      );
      expect(result.added, ['s0', 's1']);
      final rows = await env.db.select(env.db.groupStudents).get();
      expect(rows, hasLength(2));
      expect(rows.singleWhere((r) => r.studentId == 's0').id, 'old');
      expect(rows.every((r) => r.leftAt == null), isTrue);
    });

    test('سعة القاعة لا تمنع الإضافة إلى فوجها', () async {
      await env.db.customStatement('UPDATE rooms SET capacity = 2');
      await env.group(roomId: 'r1');
      final ids = await pupils(30);
      final result = await enrolments.enrolAll(groupId: 'g1', studentIds: ids);
      expect(result.added, hasLength(30));
      await env.student(id: 'late');
      await enrolments.enrol(studentId: 'late', groupId: 'g1');
      expect(await live('group_students'), 31);
    });

    test('العدد المطلوب لفوج منتظِر تنبيه لا حدّ: يُضاف أكثر منه', () async {
      await env.db
          .into(env.db.userAccounts)
          .insert(
            UserAccountsCompanion.insert(
              id: 'owner',
              createdAt: 1,
              updatedAt: 1,
              email: '0555123456@school.local',
              role: 'owner',
            ),
          );
      final waiting = await groups.createWaiting(
        subjectId: 'sub',
        teacherId: 't1',
        monthlyPrice: 2500,
        ratePerStudent: 1200,
        waitingTarget: 3,
      );
      final ids = await pupils(8);
      final result = await enrolments.enrolAll(
        groupId: waiting.id,
        studentIds: ids,
      );
      expect(result.added, hasLength(8));
      final notes = await env.db.select(env.db.notifications).get();
      expect(notes.single.kind, WaitingGroupService.notifyReady);
    });

    test('قائمة انتظار المادة يخرج منها كل من أُضيف، ويبقى غيرهم', () async {
      await env.group();
      final ids = await pupils(4);
      for (final id in ids) {
        await enrolments.addToWaiting(studentId: id, subjectId: 'sub');
      }
      await enrolments.enrolAll(groupId: 'g1', studentIds: ids.take(3));
      final waiting = [
        for (final e in await env.db.select(env.db.waitingEntries).get())
          if (e.deletedAt == null) e.studentId,
      ];
      expect(waiting, ['s3']);
    });

    test('معرّفات أكثر من حدّ متغيرات SQLite لا تُفشل القراءة', () async {
      await env.group();
      await pupils(3);
      final many = [
        for (var i = 0; i < 40000; i++) 'ghost$i',
        's0',
        's1',
        's2',
      ];
      final result = await enrolments.enrolAll(groupId: 'g1', studentIds: many);
      expect(result.added, ['s0', 's1', 's2']);
      expect(result.skipped, hasLength(40000));
    });
  });

  group('القسم', () {
    late ClassService classes;
    late String classId;

    setUp(() async {
      classes = ClassService(
        env.db,
        env.writer,
        ScheduleService(env.db),
        clock: () => DateTime(2026, 11, 14),
      );
      classId = await classes.create(
        levelId: 'l1',
        name: 'أ',
        registrationFee: 500,
        monthlyFee: 3000,
      );
    });

    test('من في القسم أو في قسم آخر يُتجاوز بسببه، والباقون يُضافون', () async {
      final ids = await pupils(5);
      final other = await classes.create(levelId: 'l1', name: 'ب');
      await classes.addStudent(classId, 's0');
      await classes.addStudent(other, 's1');
      await env.db.customStatement(
        "UPDATE students SET deleted_at = 9 WHERE id = 's2'",
      );
      final result = await classes.addStudents(classId, ids);
      expect(result.added, ['s3', 's4']);
      expect(result.skipped, {
        's0': 'التلميذ في هذا القسم من قبل',
        's1': contains('القسم ب'),
        's2': missingStudentReason,
      });
      expect(await classes.watchStudents(classId).first, hasLength(3));
    });

    test('حقوق التسجيل مرة لكل تلميذ في الفترة، والتراجع واحد', () async {
      final ids = await pupils(6);
      final settings = await SettingsService(env.db, env.writer).load();
      await dues.ensureRegistrationFee(
        studentId: 's0',
        periodKey: settings.feePeriodKey('2026-11-14'),
        amount: 500,
      );
      await classes.addStudents(classId, ids);
      expect(await live('registration_fees'), 6);
      await UndoService(env.db, env.writer).undoLatest();
      expect(await live('class_students'), 0);
      expect(await live('registration_fees'), 1, reason: 'السابق وحده');
    });

    test('من أُخرج يعود بسطره نفسه', () async {
      await pupils(1);
      await classes.addStudent(classId, 's0');
      env.time += 1000;
      await classes.removeStudent(classId, 's0');
      env.time += 1000;
      final result = await classes.addStudents(classId, ['s0']);
      expect(result.added, ['s0']);
      final row = await env.db.select(env.db.classStudents).getSingle();
      expect(row.leftAt, isNull);
    });

    test('توليد رسوم مئتي تلميذ لعشرة أشهر: كلها مرة واحدة', () async {
      final ids = await pupils(200);
      await classes.addStudents(classId, ids);
      final fees = ClassFeeService(
        env.db,
        env.writer,
        clock: () => DateTime(2026, 11, 14),
      );
      final slots = ClassFeeService.planSlots(
        schedule: ClassFeeSchedule.monthly,
        fromDate: '2026-09-01',
        toDate: '2027-06-30',
        amount: 3000,
      );
      final plan = await fees.previewGeneration(
        classId: classId,
        studentIds: ids,
        slots: slots,
      );
      expect(plan, hasLength(2000));
      expect(await fees.generate(classId, plan), 2000);
      // المعاينة القديمة نفسها مرة ثانية: لا تتكرر فترة.
      expect(await fees.generate(classId, plan), 0);
      expect(await live('class_fee_periods'), 2000);
      final again = await fees.previewGeneration(
        classId: classId,
        studentIds: ids,
        slots: slots,
      );
      expect(again.every((row) => row.skipped), isTrue);
      await UndoService(env.db, env.writer).undoLatest();
      expect(await live('class_fee_periods'), 0);
    });
  });

  group('ضيوف الحصة', () {
    late GuestService guests;
    late String sessionId;

    setUp(() async {
      guests = GuestService(env.db, env.writer, payments);
      final review = await groups.createReview(
        subjectId: 'sub',
        teacherId: 't1',
        roomId: 'r1',
        date: '2026-11-20',
        startMinutes: 600,
        endMinutes: 780,
        fee: 500,
        teacherAmount: 300,
        today: '2026-11-14',
      );
      sessionId = (await groups.firstSessionId(review.id))!;
    });

    test('عدة تلاميذ بالثمن نفسه، ولكل من دفع وصله', () async {
      final ids = await pupils(7);
      await guests.addStudent(
        sessionId: sessionId,
        studentId: 's0',
        price: 500,
        teacherAmount: 300,
      );
      final result = await guests.addStudents(
        sessionId: sessionId,
        studentIds: ids,
        price: 500,
        teacherAmount: 300,
        paidNow: 200,
      );
      expect(result.added, hasLength(6));
      expect(result.skipped, {'s0': 'مضاف إلى هذه الحصة من قبل'});
      expect(result.payments, hasLength(6));
      expect({for (final p in result.payments) p.receiptNumber}, hasLength(6));
      expect(result.payments.every((p) => p.amount == 200), isTrue);
      expect(await guests.guests(sessionId), hasLength(7));
    });

    test('مبالغ خاطئة: لا يُضاف أحد', () async {
      final ids = await pupils(2);
      await expectLater(
        guests.addStudents(
          sessionId: sessionId,
          studentIds: ids,
          price: -5,
          teacherAmount: 0,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(await live('session_guests'), 0);
    });
  });

  group('القوائم كاملة', () {
    test('قائمة التلاميذ: الكل لا الصفحة، والسنة تحصر', () async {
      await pupils(130);
      await env.db.customStatement(
        "UPDATE students SET level_id = 'l1' WHERE id IN ('s1', 's2')",
      );
      await env.db.customStatement(
        "UPDATE students SET deleted_at = 9 WHERE id = 's5'",
      );
      final queries = StudentQueries(env.db);
      final page = await queries.watchPage().first;
      expect(page.items.length, lessThan(129));
      expect(page.total, 129);
      final all = await queries.all();
      expect(all, hasLength(129));
      expect(
        [for (final s in all.take(page.items.length)) s.student.id],
        [for (final s in page.items) s.student.id],
        reason: 'بترتيب القائمة نفسه',
      );
      const level = StudentLevelFilter.level('l1');
      expect(await queries.all(level: level), hasLength(2));
      expect((await queries.watchPage(level: level).first).total, 2);
      expect(
        await queries.all(level: StudentLevelFilter.without),
        hasLength(127),
      );
      expect(await queries.all(query: 's12'), hasLength(11));
    });

    test('أرقام الأولياء للرسائل الجماعية: أكثر من مئتين', () async {
      await pupils(450);
      final phones = await ContactService(
        env.db,
        env.writer,
      ).watchStudentPhones().first;
      expect(phones, hasLength(450));
    });

    test('تلاميذ يُضافون إلى خط نقل: أكثر من خمسمئة', () async {
      await pupils(620);
      await env.db.customStatement('UPDATE students SET uses_transport = 1');
      final transport = TransportService(env.db, env.writer);
      final line = await transport.addLine(name: 'الخط 1');
      expect(await transport.otherStudents(line), hasLength(620));
    });

    test('طلبات الالتحاق المعلّقة كلها، وآخر ما بُتّ فيه', () async {
      Future<void> request(String id, String status, int at) => env.db
          .into(env.db.joinRequests)
          .insert(
            JoinRequestsCompanion.insert(
              id: id,
              createdAt: at,
              updatedAt: at,
              source: 'visitor',
              subjectId: 'sub',
              status: status,
              phone: const Value('0550123456'),
            ),
          );
      await env.db.transaction(() async {
        for (var i = 0; i < 350; i++) {
          await request('p$i', JoinStatus.pending, i);
        }
        for (var i = 0; i < 320; i++) {
          await request('h$i', JoinStatus.rejected, 1000 + i);
        }
      });
      final service = JoinRequestService(env.db, env.writer, enrolments);
      final items = await service.watch().first;
      final pending = items.takeWhile((r) => r.isPending).toList();
      expect(pending, hasLength(350));
      expect(pending.first.id, 'p349');
      expect(items, hasLength(350 + JoinRequestService.maxHandled));
      expect(items[350].id, 'h319');
    });
  });
}
