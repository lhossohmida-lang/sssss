import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// رسائل SMS لأقسام المدرسة الخاصة (§4.14).
void main() {
  late TestEnv env;
  late ClassService classes;
  late ClassAttendanceService attendance;
  late ClassFeeService fees;
  late SmsEventService sms;
  late String classId;
  late String periodId;
  late DateTime today;

  // الأحد 2026-11-15، حصة القسم 08:00–09:00.
  const sunday = '2026-11-15';

  Future<List<SmsQueueRow>> queue([String? kind]) async {
    final rows = await env.db.select(env.db.smsQueue).get();
    return kind == null ? rows : rows.where((r) => r.kind == kind).toList();
  }

  setUp(() async {
    env = TestEnv();
    today = DateTime(2026, 11, 1);
    classes = ClassService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      clock: () => today,
    );
    attendance = ClassAttendanceService(env.db, env.writer);
    fees = ClassFeeService(env.db, env.writer, clock: () => today);
    sms = SmsEventService(env.db, env.writer);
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
    await env.teacher(id: 't1');
    await env.room(id: 'r1');
    for (final id in ['s1', 's2']) {
      await env.student(id: id);
    }
    classId = await classes.create(levelId: 'l1', name: 'أ', roomId: 'r1');
    periodId = await classes.addPeriod(
      classId: classId,
      weekday: DateTime.sunday,
      startMinutes: 480,
      endMinutes: 540,
      subjectId: 'sub',
      teacherId: 't1',
    );
    await classes.addStudent(classId, 's1');
    await classes.addStudent(classId, 's2');
  });

  tearDown(() => env.close());

  test('الغياب بعد الإغلاق يؤجَّل 15 دقيقة ويُلغى إن صُحّح', () async {
    final session = await attendance.sessionFor(periodId, sunday);
    await attendance.mark(session, 's2', AttendanceStatus.present);
    await attendance.closeDueSessions(DateTime(2026, 11, 15, 9, 30));
    final absent = await queue(SmsTemplateKeys.attendanceAbsent);
    expect(absent, hasLength(1));
    expect(
      absent.single.eventKey,
      SmsEventService.classAbsentKey(session, 's1'),
    );
    expect(
      absent.single.notBefore,
      DateTime(2026, 11, 15, 9, 15).millisecondsSinceEpoch,
    );
    // إغلاق ثانٍ لا يكرر الرسالة.
    await attendance.closeDueSessions(DateTime(2026, 11, 15, 10));
    expect(await queue(SmsTemplateKeys.attendanceAbsent), hasLength(1));
    await attendance.mark(session, 's1', AttendanceStatus.excused);
    final corrected = (await queue(SmsTemplateKeys.attendanceAbsent)).single;
    expect(corrected.status, SmsStatus.cancelled.code);
    expect(corrected.lastError, SmsEventService.correctedAbsenceMessage);
  });

  test('نوع موقوف: لا رسالة غياب', () async {
    await SmsKindPolicy(
      env.db,
      env.writer,
    ).setEnabled(SmsTemplateKeys.attendanceAbsent, enabled: false);
    await attendance.sessionFor(periodId, sunday);
    await attendance.closeDueSessions(DateTime(2026, 11, 15, 9, 30));
    expect(await queue(), isEmpty);
  });

  test('رسالة التأخر معطلة حتى يفعّلها المدير', () async {
    final policy = SmsKindPolicy(env.db, env.writer);
    expect(await policy.isEnabled(SmsTemplateKeys.classLate), isFalse);
    final session = await attendance.sessionFor(periodId, sunday);
    expect(
      await sms.classLate(sessionId: session, studentId: 's1', minutes: 12),
      isFalse,
    );
    await policy.setEnabled(SmsTemplateKeys.classLate, enabled: true);
    expect(await policy.isEnabled(SmsTemplateKeys.classLate), isTrue);
    // تفعيله لا يمس الأنواع الأخرى.
    expect(await policy.isEnabled(SmsTemplateKeys.attendanceAbsent), isTrue);
    expect(
      await sms.classLate(sessionId: session, studentId: 's1', minutes: 12),
      isTrue,
    );
    final late = (await queue(SmsTemplateKeys.classLate)).single;
    expect(late.message, contains('12 دقيقة'));
    await policy.setEnabled(SmsTemplateKeys.classLate, enabled: false);
    expect(await policy.isEnabled(SmsTemplateKeys.classLate), isFalse);
  });

  test('وصل دفع رسوم القسم يُرسل للولي مرة واحدة', () async {
    final fee = await fees.addFeePeriod(
      classId: classId,
      studentId: 's1',
      fromDate: '2026-11-01',
      toDate: '2026-11-30',
      amount: 5000,
    );
    final receipt = await fees.pay(fee, 2000);
    final rows = await queue(SmsTemplateKeys.paymentReceipt);
    expect(rows, hasLength(1));
    expect(rows.single.message, contains(receipt));
    expect(rows.single.message, contains('1 متوسط - أ'));
  });

  test(
    'تذكير المتأخرين: مرة لكل تلميذ في اليوم، والآلي يوم الأحد فقط',
    () async {
      await fees.addFeePeriod(
        classId: classId,
        studentId: 's1',
        fromDate: '2026-11-01',
        toDate: '2026-11-30',
        amount: 5000,
      );
      today = DateTime(2026, 11, 15);
      final late = await fees.watchLate(graceDays: 7).first;
      expect(late.map((l) => l.studentId), ['s1']);
      expect(await sms.classFeeReminders(late, date: sunday), 1);
      expect(await sms.classFeeReminders(late, date: sunday), 0);
      expect(
        (await queue(SmsTemplateKeys.paymentReminder)).single.message,
        contains('رسوم القسم'),
      );

      // الآلي: موقوف افتراضياً، ثم يعمل يوم الأحد فقط.
      expect(await sms.classFeeAutoReminders(DateTime(2026, 11, 22, 8)), 0);
      final settings = SettingsService(env.db, env.writer);
      await settings.save(
        (await settings.load()).copyWith(
          privateClassesEnabled: true,
          classFeeAutoReminder: true,
        ),
      );
      expect(await sms.classFeeAutoReminders(DateTime(2026, 11, 23, 8)), 0);
      expect(await sms.classFeeAutoReminders(DateTime(2026, 11, 22, 8)), 1);
      expect(await queue(SmsTemplateKeys.paymentReminder), hasLength(2));
    },
  );

  test('إلغاء حصة واستعادتها وحصة تعويضية تخبر الأولياء', () async {
    final session = await attendance.sessionFor(periodId, sunday);
    await attendance.cancelSession(session);
    final cancelled = await queue(SmsTemplateKeys.classCancelled);
    // التلميذان بنفس رقم الولي: رسالة واحدة تذكرهما.
    expect(cancelled, hasLength(1));
    expect(cancelled.single.message, contains('أُلغيت'));
    expect(cancelled.single.message, contains('الأحد'));
    await attendance.restoreSession(session);
    expect(await queue(SmsTemplateKeys.scheduleChange), hasLength(1));

    final makeup = await attendance.addMakeup(
      classId: classId,
      date: '2026-11-18',
      startMinutes: 900,
      endMinutes: 960,
      subjectId: 'sub',
      teacherId: 't1',
    );
    expect(await queue(SmsTemplateKeys.scheduleChange), hasLength(2));
    final changes = await attendance.watchChanges(classId, sunday).first;
    expect(changes.map((c) => c.id), contains(makeup));

    final makeupSms = (await queue(SmsTemplateKeys.scheduleChange)).last;
    expect(makeupSms.message, contains('الأربعاء 2026-11-18'));
    expect(makeupSms.message, contains('15:00–16:00'));
  });

  test('الحصة التعويضية: تاريخ في أيام الدراسة ومادة وأستاذ', () async {
    expect(
      () => attendance.addMakeup(
        classId: classId,
        date: '2026-11-20',
        startMinutes: 900,
        endMinutes: 960,
        subjectId: '',
        teacherId: '',
      ),
      throwsA(
        isA<ValidationException>().having(
          (e) => e.errors.keys,
          'keys',
          containsAll(['date', 'subject', 'teacher']),
        ),
      ),
    );
  });

  test('إلغاء حصة مغلقة مرفوض', () async {
    final session = await attendance.sessionFor(periodId, sunday);
    await attendance.closeDueSessions(DateTime(2026, 11, 15, 9, 30));
    expect(
      () => attendance.cancelSession(session),
      throwsA(isA<ValidationException>()),
    );
    expect(await queue(SmsTemplateKeys.classCancelled), isEmpty);
    // الحضور بقي كما هو.
    final rows = await env.db.select(env.db.classAttendance).get();
    expect(rows.map((r) => r.status).toSet(), {'absent'});
  });
}
