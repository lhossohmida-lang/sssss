import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late AttendanceService attendance;
  late CycleService cycles;

  // 2026-11-14 سبت، و2026-11-17 ثلاثاء. الحصص من 10:00 إلى 11:30.
  const saturday = '2026-11-14';
  const tuesday = '2026-11-17';

  setUp(() async {
    env = TestEnv();
    cycles = CycleService(env.db, env.writer);
    attendance = AttendanceService(
      env.db,
      env.writer,
      cycles,
      DuesService(env.db, env.writer),
    );
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 2);
    await env.slot(id: 'sl-sat', weekday: 6);
    await env.slot(id: 'sl-tue', weekday: 2);
    await env.student();
    await env.student(id: 's2');
    await env.enroll(id: 'e1', studentId: 's1');
    await env.enroll(id: 'e2', studentId: 's2');
    await cycles.topUp('g1', fromDate: saturday);
  });
  tearDown(() => env.close());

  Future<SessionRow> sessionOn(String date) async =>
      (await cycles.cycleSessions('g1', 1)).firstWhere((s) => s.date == date);

  Future<Map<String, String>> statuses(String sessionId) async {
    final rows = await env.db.select(env.db.attendance).get();
    return {
      for (final r in rows)
        if (r.sessionId == sessionId && r.deletedAt == null)
          r.studentId: r.status,
    };
  }

  Future<List<StudentCreditRow>> credits() => env.db
      .select(env.db.studentCredits)
      .get()
      .then((rows) => rows.where((c) => c.deletedAt == null).toList());

  Future<int> auditCount() async =>
      (await env.db.select(env.db.auditLog).get()).length;

  group('القراءة', () {
    test('حصص اليوم بعدّاداتها', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's2',
        status: AttendanceStatus.absent,
      );
      final day = await attendance.day(saturday);
      expect(day, hasLength(1));
      expect(day.single.students, 2);
      expect(day.single.present, 1);
      expect(day.single.absent, 1);
      expect(day.single.excused, 0);
      expect(day.single.unmarked, 0);
      expect(day.single.groupNumber, 1);
      expect(day.single.subjectName, 'رياضيات');
      expect(await attendance.day('2026-12-01'), isEmpty);
    });

    test('الحصر بأستاذ: حصص أفواجه فقط', () async {
      await env.teacher(id: 't2');
      await env.group(id: 'g2', number: 2, teacherId: 't2');
      await env.slot(
        id: 'sl2',
        groupId: 'g2',
        weekday: 6,
        start: 840,
        end: 930,
      );
      await cycles.topUp('g2', fromDate: saturday);
      expect(await attendance.day(saturday), hasLength(2));
      final mine = await attendance.day(saturday, teacherId: 't1');
      expect(mine.map((d) => d.groupNumber), [1]);
      final other = await attendance.day(saturday, teacherId: 't2');
      expect(other.map((d) => d.groupNumber), [2]);
      expect(await attendance.day(saturday, teacherId: 'nobody'), isEmpty);
    });

    test('حصة بلا تسجيل: كل التلاميذ غير مسجَّلين', () async {
      final day = await attendance.day(tuesday);
      expect(day.single.unmarked, 2);
      expect(day.single.closed, isFalse);
      expect(day.single.cancelled, isFalse);
    });

    test('الحصة الملغاة تظهر في اليوم', () async {
      final tue = await sessionOn(tuesday);
      await cycles.cancelSession(tue.id);
      final day = await attendance.day(tuesday);
      expect(day.single.cancelled, isTrue);
    });

    test(
      'الورقة: التلاميذ مرتبون بحالاتهم، ومن غادر دون حضور لا يظهر',
      () async {
        await env.student(id: 's0');
        await env.enroll(id: 'e0', studentId: 's0');
        await env.db.customStatement(
          "UPDATE group_students SET left_at = 5 WHERE id = 'e0'",
        );
        final sat = await sessionOn(saturday);
        await attendance.mark(
          sessionId: sat.id,
          studentId: 's1',
          status: AttendanceStatus.excused,
          canExcuse: true,
        );
        final roster = (await attendance.roster(sat.id))!;
        expect(roster.students.map((s) => s.studentId), ['s1', 's2']);
        expect(roster.students.first.status, AttendanceStatus.excused);
        expect(roster.students.first.method, AttendanceMethod.manual);
        expect(roster.students.last.status, isNull);
        expect(roster.count(AttendanceStatus.excused), 1);
        expect(roster.unmarked, 1);
        expect(roster.teacherName, 'الأستاذ t1');
      },
    );

    test('من غادر وله حضور في الحصة يبقى ظاهراً', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await env.db.customStatement(
        "UPDATE group_students SET left_at = 5 WHERE id = 'e1'",
      );
      final roster = (await attendance.roster(sat.id))!;
      expect(roster.students.map((s) => s.studentId), contains('s1'));
    });

    test('ورقة حصة مجهولة: null', () async {
      expect(await attendance.roster('nope'), isNull);
    });

    test('watchDay يتحدث بعد التسجيل', () async {
      final sat = await sessionOn(saturday);
      final seen = <int>[];
      final sub = attendance
          .watchDay(saturday)
          .listen((d) => seen.add(d.single.present));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await sub.cancel();
      expect(seen.first, 0);
      expect(seen.last, 1);
    });
  });

  group('التسجيل اليدوي', () {
    test('حاضر ثم تغيير إلى غائب بنفس السجل', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await statuses(sat.id), {'s1': 'absent'});
      expect(await env.db.select(env.db.attendance).get(), hasLength(1));
    });

    test('تكرار نفس الحالة لا يكتب شيئاً', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      final before = await auditCount();
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      expect(await auditCount(), before);
    });

    test('«غائب برخصة» مرفوض دون صلاحية', () async {
      final sat = await sessionOn(saturday);
      await expectLater(
        attendance.mark(
          sessionId: sat.id,
          studentId: 's1',
          status: AttendanceStatus.excused,
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(await statuses(sat.id), isEmpty);
    });

    test('«غائب برخصة» تنشئ رصيداً، وتغييرها إلى حاضر يلغيه', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.excused,
        canExcuse: true,
      );
      final created = await credits();
      expect(created, hasLength(1));
      // 2000 × 1 ÷ 2 حصص.
      expect(created.single.amount, 1000);
      expect(created.single.reason, 'excused');

      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      expect(await credits(), isEmpty);
    });

    test('تلميذ ليس في الفوج، أو حصة مجهولة أو ملغاة: مرفوض', () async {
      await env.student(id: 'x');
      final sat = await sessionOn(saturday);
      await expectLater(
        attendance.mark(
          sessionId: sat.id,
          studentId: 'x',
          status: AttendanceStatus.present,
        ),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        attendance.mark(
          sessionId: 'nope',
          studentId: 's1',
          status: AttendanceStatus.present,
        ),
        throwsA(isA<ValidationException>()),
      );
      await cycles.cancelSession(sat.id);
      await expectLater(
        attendance.mark(
          sessionId: sat.id,
          studentId: 's1',
          status: AttendanceStatus.present,
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('المسح: يزيل التسجيل والرصيد، وممنوع بعد الإغلاق', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.excused,
        canExcuse: true,
      );
      await attendance.clear(sessionId: sat.id, studentId: 's1');
      expect(await statuses(sat.id), isEmpty);
      expect(await credits(), isEmpty);

      // بعد المسح يمكن التسجيل من جديد بنفس السجل المحسوم.
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      expect(await statuses(sat.id), {'s1': 'present'});

      await cycles.closeSession(sat.id);
      await expectLater(
        attendance.clear(sessionId: sat.id, studentId: 's1'),
        throwsA(isA<ValidationException>()),
      );
    });

    test('التصحيح بعد الإغلاق مسموح: غائب تلقائي إلى برخصة', () async {
      final sat = await sessionOn(saturday);
      await attendance.closeDueSessions(DateTime(2026, 11, 14, 12));
      expect(await statuses(sat.id), {'s1': 'absent', 's2': 'absent'});
      final absentSms = (await env.db.select(env.db.smsQueue).get())
          .where((row) => row.kind == SmsTemplateKeys.attendanceAbsent)
          .toList();
      expect(absentSms, hasLength(2));
      final intendedSendAt = DateKey.parse(saturday)
          .add(const Duration(minutes: 11 * 60 + 45))
          .millisecondsSinceEpoch;
      expect(absentSms.every((row) => row.notBefore == intendedSendAt), isTrue);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.excused,
        canExcuse: true,
      );
      expect((await statuses(sat.id))['s1'], 'excused');
      expect(await credits(), hasLength(1));
      final corrected = (await env.db.select(env.db.smsQueue).get())
          .where((row) => row.kind == SmsTemplateKeys.attendanceAbsent)
          .firstWhere((row) => row.eventKey!.endsWith(':s1'));
      expect(corrected.status, SmsStatus.cancelled.code);
      expect(corrected.lastError, SmsEventService.correctedAbsenceMessage);
    });

    test('تسجيل الكل حاضراً لا يمس من سُجّل غائباً', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await attendance.markAllPresent(sat.id), 1);
      expect(await statuses(sat.id), {'s1': 'absent', 's2': 'present'});
      expect(await attendance.markAllPresent(sat.id), 0);
    });
  });

  group('وقت الدخول', () {
    // حصة السبت من 10:00 إلى 11:30، وهامش المسح الافتراضي 30 دقيقة.
    int at(int hour, int minute, {int day = 14}) =>
        DateTime(2026, 11, day, hour, minute).millisecondsSinceEpoch;

    Future<AttendanceRow> rowOf(String sessionId, String studentId) async =>
        (await env.db.select(env.db.attendance).get()).firstWhere(
          (r) => r.sessionId == sessionId && r.studentId == studentId,
        );

    Future<void> mark(
      String sessionId,
      AttendanceStatus status, {
      DateTime? enteredAt,
    }) => attendance.mark(
      sessionId: sessionId,
      studentId: 's1',
      status: status,
      canExcuse: true,
      enteredAt: enteredAt,
    );

    /// مسح رمز التلميذ في الحصة عند [stamp].
    Future<void> scan(String sessionId, int stamp) => env.db
        .into(env.db.attendance)
        .insert(
          AttendanceCompanion.insert(
            id: StableId.attendance(sessionId, 's1'),
            createdAt: stamp,
            updatedAt: stamp,
            sessionId: sessionId,
            studentId: 's1',
            status: AttendanceStatus.present.code,
            method: AttendanceMethod.qr.code,
            scannedAt: Value(stamp),
          ),
        );

    test('حاضر أثناء الحصة: الآن، والطريقة تبقى يدوية', () async {
      final sat = await sessionOn(saturday);
      env.time = at(10, 7);
      await mark(sat.id, AttendanceStatus.present);
      final row = await rowOf(sat.id, 's1');
      expect(row.scannedAt, at(10, 7));
      expect(row.method, AttendanceMethod.manual.code);
    });

    test('حدّا الوقت: من بداية الهامش إلى نهاية الحصة', () async {
      final sat = await sessionOn(saturday);
      Future<int?> markedAt(int hour, int minute) async {
        await attendance.clear(
          sessionId: sat.id,
          studentId: 's1',
          allowClosed: true,
        );
        env.time = at(hour, minute);
        await mark(sat.id, AttendanceStatus.present);
        return (await rowOf(sat.id, 's1')).scannedAt;
      }

      expect(await markedAt(9, 29), isNull);
      expect(await markedAt(9, 30), isNotNull);
      expect(await markedAt(11, 30), isNotNull);
      expect(await markedAt(11, 31), isNull);
    });

    test('الهامش من إعدادات المدرسة', () async {
      final settings = SettingsService(env.db, env.writer);
      await settings.save(
        (await settings.load()).copyWith(scanMarginMinutes: 10),
      );
      final sat = await sessionOn(saturday);
      env.time = at(9, 40);
      await mark(sat.id, AttendanceStatus.present);
      expect((await rowOf(sat.id, 's1')).scannedAt, isNull);
    });

    test('حاضر في حصة يوم آخر: لا يُخترع وقت', () async {
      final sat = await sessionOn(saturday);
      env.time = at(10, 7, day: 17);
      await mark(sat.id, AttendanceStatus.present);
      expect((await rowOf(sat.id, 's1')).scannedAt, isNull);
    });

    test('وقت محدد يُكتب، ويُصحَّح لمن كان حاضراً من قبل', () async {
      final sat = await sessionOn(saturday);
      env.time = at(10, 7, day: 17);
      await mark(
        sat.id,
        AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 14, 10, 5),
      );
      expect((await rowOf(sat.id, 's1')).scannedAt, at(10, 5));
      await mark(
        sat.id,
        AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 14, 10, 20),
      );
      final row = await rowOf(sat.id, 's1');
      expect(row.scannedAt, at(10, 20));
      expect(row.status, AttendanceStatus.present.code);
      expect(row.method, AttendanceMethod.manual.code);

      // الوقت نفسه مرة أخرى لا يكتب شيئاً.
      final before = await auditCount();
      await mark(
        sat.id,
        AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 14, 10, 20),
      );
      expect(await auditCount(), before);
    });

    test('من مسح رمزه ثم أُكّد حضوره يدوياً يبقى وقت مسحه وطريقته', () async {
      final sat = await sessionOn(saturday);
      await scan(sat.id, at(10, 2));
      env.time = at(10, 40);
      await mark(sat.id, AttendanceStatus.present);
      final row = await rowOf(sat.id, 's1');
      expect(row.scannedAt, at(10, 2));
      expect(row.method, AttendanceMethod.qr.code);
    });

    test('غائب أو برخصة: لا وقت، ولو أُعطي أو كان له وقت', () async {
      final sat = await sessionOn(saturday);
      env.time = at(10, 7);
      for (final status in [
        AttendanceStatus.absent,
        AttendanceStatus.excused,
      ]) {
        await mark(sat.id, AttendanceStatus.present);
        expect((await rowOf(sat.id, 's1')).scannedAt, isNotNull);
        await mark(sat.id, status, enteredAt: DateTime(2026, 11, 14, 10, 5));
        expect((await rowOf(sat.id, 's1')).scannedAt, isNull);
      }
    });

    test('غائب صار حاضراً بعد الحصة: يبقى ما كان من وقت', () async {
      final sat = await sessionOn(saturday);
      await scan(sat.id, at(10, 2));
      // سجل قديم: غُيّر إلى غائب وبقي وقت مسحه.
      await env.db.customStatement("UPDATE attendance SET status = 'absent'");
      env.time = at(12, 0);
      await mark(sat.id, AttendanceStatus.present);
      expect((await rowOf(sat.id, 's1')).scannedAt, at(10, 2));
    });

    test('«الكل حاضر» أثناء الحصة يكتب وقت الآن، والحصص السابقة لا', () async {
      final sat = await sessionOn(saturday);
      env.time = at(10, 7);
      await attendance.markAllPresent(sat.id);
      final tue = await sessionOn(tuesday);
      await attendance.writeHistorical(tue, 's1', AttendanceStatus.present);
      final rows = await env.db.select(env.db.attendance).get();
      expect(rows, hasLength(3));
      for (final row in rows) {
        expect(row.method, AttendanceMethod.manual.code);
        expect(row.scannedAt, row.sessionId == sat.id ? at(10, 7) : isNull);
      }
    });

    test('«الكل حاضر» خارج وقت الحصة: بلا وقت', () async {
      final sat = await sessionOn(saturday);
      for (final time in [at(9, 29), at(11, 31), at(10, 7, day: 17)]) {
        env.time = time;
        await attendance.markAllPresent(sat.id);
        final rows = await env.db.select(env.db.attendance).get();
        expect(rows, hasLength(2));
        expect(rows.map((r) => r.scannedAt), everyElement(isNull));
        await attendance.clearSession(sat.id);
      }
    });

    test('«الكل حاضر» لا يغيّر وقت من دخل قبله', () async {
      final sat = await sessionOn(saturday);
      await scan(sat.id, at(10, 2));
      env.time = at(10, 40);
      expect(await attendance.markAllPresent(sat.id), 1);
      expect((await rowOf(sat.id, 's1')).scannedAt, at(10, 2));
      expect((await rowOf(sat.id, 's2')).scannedAt, at(10, 40));
    });

    test('التغييب التلقائي عند نهاية الحصة لا يكتب وقتاً', () async {
      final sat = await sessionOn(saturday);
      env.time = at(11, 30);
      await attendance.closeDueSessions(DateTime(2026, 11, 14, 11, 30));
      final rows = await env.db.select(env.db.attendance).get();
      expect(rows.where((r) => r.sessionId == sat.id), hasLength(2));
      expect(rows.map((r) => r.scannedAt), everyElement(isNull));
    });
  });

  group('التغييب التلقائي', () {
    test('قبل نهاية الحصة لا يُغلق شيء، وعند النهاية تماماً يُغلق', () async {
      final sat = await sessionOn(saturday);
      expect(
        await attendance.closeDueSessions(DateTime(2026, 11, 14, 11, 29)),
        0,
      );
      expect((await sessionOn(saturday)).closedAt, isNull);
      expect(
        await attendance.closeDueSessions(DateTime(2026, 11, 14, 11, 30)),
        1,
      );
      expect((await sessionOn(saturday)).closedAt, isNotNull);
      expect(await statuses(sat.id), {'s1': 'absent', 's2': 'absent'});
    });

    test('من سُجّل حضوره أو رخصته يبقى، والباقي غائب بطريقة يدوية', () async {
      final sat = await sessionOn(saturday);
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await env.student(id: 's3');
      await env.enroll(id: 'e3', studentId: 's3');
      await attendance.mark(
        sessionId: sat.id,
        studentId: 's3',
        status: AttendanceStatus.excused,
        canExcuse: true,
      );
      await attendance.closeDueSessions(DateTime(2026, 11, 14, 12));
      expect(await statuses(sat.id), {
        's1': 'present',
        's2': 'absent',
        's3': 'excused',
      });
      final rows = await env.db.select(env.db.attendance).get();
      expect(
        rows.firstWhere((r) => r.studentId == 's2').method,
        AttendanceMethod.manual.code,
      );
    });

    test('آمن عند التكرار', () async {
      expect(await attendance.closeDueSessions(DateTime(2026, 11, 14, 12)), 1);
      final audit = await auditCount();
      expect(await attendance.closeDueSessions(DateTime(2026, 11, 14, 12)), 0);
      expect(await auditCount(), audit);
    });

    test('التلميذ المحذوف لا يُغيَّب، والحصة الملغاة لا تُغلق', () async {
      final tue = await sessionOn(tuesday);
      await env.db.customStatement(
        "UPDATE students SET deleted_at = 9 WHERE id = 's2'",
      );
      await attendance.closeDueSessions(DateTime(2026, 11, 14, 12));
      expect((await statuses((await sessionOn(saturday)).id)).keys, ['s1']);
      expect((await sessionOn(tuesday)).closedAt, isNull);

      await cycles.cancelSession(tue.id);
      await attendance.closeDueSessions(DateTime(2026, 12, 1));
      final cancelled = (await env.db.select(env.db.sessions).get()).firstWhere(
        (s) => s.id == tue.id,
      );
      expect(cancelled.closedAt, isNull);
    });

    test('فوج مؤرشف لا تُعالج', () async {
      await env.db.customStatement(
        'UPDATE groups SET archived_at = 5 WHERE id = ?',
        ['g1'],
      );
      expect(await attendance.closeDueSessions(DateTime(2026, 12, 1)), 0);
    });

    test('إغلاق آخر حصة يكمل الدورة ويبرمج التالية', () async {
      expect(await attendance.closeDueSessions(DateTime(2026, 11, 18)), 2);
      final group = (await env.db.select(env.db.groups).get()).single;
      expect(group.currentCycleNumber, 2);
      final next = await cycles.cycleSessions('g1', 2);
      expect(next, hasLength(2));
      expect(next.every((s) => s.closedAt == null), isTrue);
      // حصص الدورة الأولى كلها مُغلقة وحضورها مسجَّل.
      for (final s in await cycles.cycleSessions('g1', 1)) {
        expect(s.closedAt, isNotNull);
        expect(await statuses(s.id), {'s1': 'absent', 's2': 'absent'});
      }
      final cycleMessages = (await env.db.select(env.db.smsQueue).get())
          .where((row) => row.kind == SmsTemplateKeys.cycleCompleted)
          .toList();
      expect(cycleMessages, hasLength(1));
      expect(cycleMessages.single.message, contains(Money.format(4000)));
    });

    test('بعد بلوغ حد الحصص المضبوط يرسل تذكيراً واحداً بالمستحقات', () async {
      final settings = SettingsService(env.db, env.writer);
      await settings.save(
        (await settings.load()).copyWith(duesSessionThreshold: 3),
      );
      await env.group(id: 'g2', number: 2, sessionsPerCycle: 4);
      await env.slot(id: 'sl-g2-sat', groupId: 'g2', weekday: 6);
      await env.slot(id: 'sl-g2-tue', groupId: 'g2', weekday: 2);
      await env.enroll(id: 'e-g2', groupId: 'g2', studentId: 's1');
      await cycles.topUp('g2', fromDate: saturday);

      await attendance.closeDueSessions(DateTime(2026, 11, 14, 12));
      expect(
        (await env.db.select(env.db.smsQueue).get()).where(
          (row) => row.kind == SmsTemplateKeys.paymentReminder,
        ),
        isEmpty,
      );
      await attendance.closeDueSessions(DateTime(2026, 11, 17, 12));
      expect(
        (await env.db.select(env.db.smsQueue).get()).where(
          (row) => row.kind == SmsTemplateKeys.paymentReminder,
        ),
        isEmpty,
      );
      await attendance.closeDueSessions(DateTime(2026, 11, 21, 12));

      final reminders = (await env.db.select(env.db.smsQueue).get())
          .where((row) => row.kind == SmsTemplateKeys.paymentReminder)
          .toList();
      expect(reminders, hasLength(1));
      expect(reminders.single.message, contains(Money.format(2000)));
      expect(reminders.single.eventKey, 'payment_reminder:g2:1:+213550123456');
      await attendance.closeDueSessions(DateTime(2026, 11, 25, 12));
      expect(
        (await env.db.select(env.db.smsQueue).get()).where(
          (row) => row.kind == SmsTemplateKeys.paymentReminder,
        ),
        hasLength(1),
      );
    });
  });
}
