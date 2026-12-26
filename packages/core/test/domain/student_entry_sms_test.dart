import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// رسالة الوليّ حين يدخل ابنه ببطاقته أو يتأخر: للأفواج والأقسام، ومعها رسالة الغياب.
void main() {
  late TestEnv env;
  late ScanService scanner;
  late AttendanceService attendance;
  late ClassAttendanceService classAttendance;
  late SmsEventService sms;
  late SmsKindPolicy policy;
  late DateTime clock;

  const s1 = 'S-AAAAAAAAAA';
  const s2 = 'S-BBBBBBBBBB';

  // الأحد 2026-11-15. فوج الرياضيات g1 من 10:00 إلى 11:30، وفوج ثانٍ g2 من 14:00 إلى 15:30 (كلاهما
  // فيه s1). والقسم «أ» فيه s2: حصتان 08:00–09:00 و09:00–10:00.
  const sunday = '2026-11-15';

  /// يضبط ساعة الجهاز (ساعة الكتابة وساعة المسح واحدة) ويعيدها.
  DateTime at(int hour, int minute, {int second = 0, int day = 15}) {
    clock = DateTime(2026, 11, day, hour, minute, second);
    env.time = clock.millisecondsSinceEpoch;
    return clock;
  }

  Future<ScanResult> scan(String code, DateTime now) =>
      scanner.scan(code, now: now);

  Future<List<SmsQueueRow>> queue([String? kind]) async {
    final rows = await env.db.select(env.db.smsQueue).get();
    return kind == null ? rows : rows.where((r) => r.kind == kind).toList();
  }

  /// ما يخرج وحده؛ رسائل التأخر تنتظر اختيار المدير وتُقرأ بـ[lateOnes].
  Future<SmsQueueRow> onlyMessage() async =>
      (await queue()).where((r) => r.status != SmsStatus.review.code).single;

  Future<List<SmsQueueRow>> lateOnes() async =>
      (await queue()).where((r) => r.status == SmsStatus.review.code).toList();

  Future<void> disable(String kind) => policy.setEnabled(kind, enabled: false);

  Future<void> setQr(String id, String qr) => env.db.customUpdate(
    'UPDATE students SET qr_code = ? WHERE id = ?',
    variables: [Variable<String>(qr), Variable<String>(id)],
  );

  Future<void> setPhone(String id, String phone) => env.db.customUpdate(
    'UPDATE students SET parent_phone = ? WHERE id = ?',
    variables: [Variable<String>(phone), Variable<String>(id)],
  );

  /// يجعل هذا الجهاز هو المعيَّن للإرسال (كما يفعل هاتف الإدارة).
  Future<void> becomeSender() async {
    final id = await DevicePreferences(env.db).deviceId();
    await env.writer.save(
      env.db.settings,
      SettingsCompanion.insert(
        key: SettingKeys.smsSenderDevice,
        value: id,
        updatedAt: env.writer.now(),
      ),
      key: {'key': SettingKeys.smsSenderDevice},
    );
  }

  setUp(() async {
    env = TestEnv();
    at(7, 0);
    final cycles = CycleService(env.db, env.writer);
    final dues = DuesService(env.db, env.writer);
    scanner = ScanService(env.db, env.writer, cycles, dues);
    attendance = AttendanceService(env.db, env.writer, cycles, dues);
    classAttendance = ClassAttendanceService(env.db, env.writer);
    sms = SmsEventService(env.db, env.writer);
    policy = SmsKindPolicy(env.db, env.writer);
    await env.db
        .into(env.db.settings)
        .insert(
          SettingsCompanion.insert(
            key: SettingKeys.schoolName,
            value: 'مدرسة النجاح',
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
    await env.subject();
    await env.teacher(id: 't1');
    await env.teacher(id: 't2');
    await env.room(id: 'r1');
    await env.group(id: 'g1', teacherId: 't1', roomId: 'r1');
    await env.slot(id: 'sl1', weekday: DateTime.sunday);
    await env.group(id: 'g2', number: 2, teacherId: 't1');
    await env.slot(
      id: 'sl2',
      groupId: 'g2',
      weekday: DateTime.sunday,
      start: 840,
      end: 930,
    );
    await env.student(id: 's1');
    await setQr('s1', s1);
    await env.enroll(id: 'gs1', studentId: 's1');
    await env.enroll(id: 'gs2', groupId: 'g2', studentId: 's1');
    await env.student(id: 's2');
    await setQr('s2', s2);
    final classes = ClassService(
      env.db,
      env.writer,
      ScheduleService(env.db),
      clock: () => DateTime(2026, 11, 1),
    );
    final classId = await classes.create(
      levelId: 'l1',
      name: 'أ',
      roomId: 'r1',
    );
    for (final start in [480, 540]) {
      await classes.addPeriod(
        classId: classId,
        weekday: DateTime.sunday,
        startMinutes: start,
        endMinutes: start + 60,
        subjectId: 'sub',
        teacherId: 't2',
      );
    }
    await classes.addStudent(classId, 's2');
    await scanner.loadIndex();
  });

  tearDown(() => env.close());

  group('الدخول إلى حصة فوج', () {
    test('أوقفها المدير: المسح لا يضع شيئاً', () async {
      for (final kind in [
        SmsTemplateKeys.attendancePresent,
        SmsTemplateKeys.attendanceLate,
        SmsTemplateKeys.attendanceAbsent,
      ]) {
        expect(await policy.isEnabled(kind), isTrue, reason: 'تعمل وحدها');
      }
      await disable(SmsTemplateKeys.attendancePresent);
      final result = await scan(s1, at(9, 50));
      expect(result.outcome, ScanOutcome.studentOk);
      expect(await queue(), isEmpty);
    });

    test('المسح يضع رسالة للوليّ باسم التلميذ والمادة والساعة', () async {
      await scan(s1, at(9, 50));
      final message = await onlyMessage();
      expect(message.kind, SmsTemplateKeys.attendancePresent);
      expect(message.phone, '+213550123456');
      expect(message.status, SmsStatus.pending.code);
      expect(message.notBefore, isNull, reason: 'تخرج في الحين');
      expect(
        message.message,
        'مدرسة النجاح: دخل تلميذ s1 إلى حصة رياضيات على 09:50.',
      );
    });

    test('الرسالة العادية تتسع في رسالة واحدة من الشريحة', () {
      final text = SmsTemplateRenderer.fill(
        SmsTemplateKeys.defaults['attendance_present']!,
        {
          'school': 'مدرسة النجاح',
          'name': 'سمير بن علي',
          'subject': 'الرياضيات',
          'time': '14:05',
        },
      );
      // نص عربي: 70 حرفاً للرسالة الواحدة، وما زاد يُحسب رسالتين.
      expect(text.length, lessThanOrEqualTo(70), reason: text);
    });

    test('بطاقة تُمسح مرتين: رسالة واحدة', () async {
      await scan(s1, at(9, 50));
      await scan(s1, at(9, 50, second: 5));
      await scan(s1, at(10, 20));
      expect(await queue(), hasLength(1));
    });

    test('حصتان في اليوم نفسه: رسالة لكل دخول', () async {
      await scan(s1, at(9, 50));
      await scan(s1, at(13, 55));
      final messages = [for (final m in await queue()) m.message];
      expect(messages, hasLength(2));
      expect(messages.first, contains('09:50'));
      expect(messages.last, contains('13:55'));
    });

    test('سُجّل حاضراً قبل مجيئه ثم مسح بطاقته: الرسالة عند المسح', () async {
      final sessions = CycleService(env.db, env.writer);
      at(8, 0);
      final session = await sessions.addSession(
        groupId: 'g1',
        date: sunday,
        startMinutes: 600,
        endMinutes: 690,
        status: SessionStatus.normal,
      );
      await attendance.mark(
        sessionId: session.id,
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      expect(await queue(), isEmpty, reason: 'التسجيل اليدوي ليس دخولاً');
      await scan(s1, at(9, 55));
      expect((await onlyMessage()).message, contains('09:55'));
    });

    test('وليّ بلا رقم صالح: يُسجَّل الحضور ولا رسالة', () async {
      await setPhone('s1', '');
      final result = await scan(s1, at(9, 50));
      expect(result.outcome, ScanOutcome.studentOk);
      expect(await env.db.select(env.db.attendance).get(), hasLength(1));
      expect(await queue(), isEmpty);
    });

    test('من يحضر مع فوج آخر لمادته: وليّه يُخبَر بدخوله اليوم', () async {
      // s3 في فوج الثلاثاء، ودخل الأحد مع g1.
      await env.group(id: 'g3', number: 3, teacherId: 't1');
      await env.slot(id: 'sl3', groupId: 'g3', weekday: DateTime.tuesday);
      await env.student(id: 's3');
      await setQr('s3', 'S-CCCCCCCCCC');
      await env.enroll(id: 'gs3', groupId: 'g3', studentId: 's3');
      await scanner.loadIndex();
      final result = await scan('S-CCCCCCCCCC', at(10, 20));
      expect(result.attendedGroupNumber, 1);
      final message = await onlyMessage();
      expect(message.kind, SmsTemplateKeys.attendancePresent);
      expect(message.message, contains('10:20'));
    });
  });

  group('التأخر عن حصة فوج', () {
    test('بعد مهلة السماح: «دخل» تخرج وحدها، و«تأخر» تنتظر المدير', () async {
      await scan(s1, at(10, 12));
      final entry = await onlyMessage();
      expect(entry.kind, SmsTemplateKeys.attendancePresent);
      expect(entry.message, contains('10:12'));
      final late = (await lateOnes()).single;
      expect(late.kind, SmsTemplateKeys.attendanceLate);
      expect(
        late.message,
        'مدرسة النجاح: تأخر تلميذ s1 عن حصة رياضيات يوم 2026-11-15 بـ 12 دقيقة.',
      );
    });

    test('داخل المهلة: دخول عادي', () async {
      await scan(s1, at(10, 4));
      expect((await onlyMessage()).kind, SmsTemplateKeys.attendancePresent);
      expect(await lateOnes(), isEmpty);
    });

    test('أوقف المدير رسالة التأخر: لا شيء ينتظر اختياره', () async {
      await disable(SmsTemplateKeys.attendanceLate);
      await scan(s1, at(10, 12));
      expect(await queue(), hasLength(1));
      expect(await lateOnes(), isEmpty);
    });

    test('أوقف رسالة الدخول وحدها: المتأخر ما زال يُعرض عليه', () async {
      await disable(SmsTemplateKeys.attendancePresent);
      await scan(s1, at(9, 55));
      expect(await queue(), isEmpty);
      await scan(s1, at(14, 30));
      expect((await lateOnes()).single.message, contains('30 دقيقة'));
    });
  });

  group('أقسام المدرسة الخاصة', () {
    test('أول دخول في اليوم وحده: لا رسالة لكل حصة', () async {
      await scan(s2, at(7, 55));
      await scan(s2, at(9, 2));
      final message = await onlyMessage();
      expect(message.kind, SmsTemplateKeys.attendancePresent);
      expect(message.message, contains('07:55'));
    });

    test('متأخر: «دخل» مرة في اليوم، والتأخر ينتظر المدير', () async {
      await scan(s2, at(8, 12));
      await scan(s2, at(9, 1));
      expect((await onlyMessage()).message, contains('08:12'));
      final late = (await lateOnes()).single;
      expect(late.kind, SmsTemplateKeys.classLate);
      expect(late.message, contains('12 دقيقة'));
    });

    test('سجّله أستاذ الحصة الأولى ثم مسح في الثانية: هو في المدرسة', () async {
      at(8, 5);
      final periods = await env.db.select(env.db.classPeriods).get();
      final first = periods.firstWhere((p) => p.startMinutes == 480);
      final session = await classAttendance.sessionFor(first.id, sunday);
      await classAttendance.mark(session, 's2', AttendanceStatus.present);
      await scan(s2, at(9, 1));
      expect(await queue(), isEmpty);
    });
  });

  group('الغياب بجانب الدخول', () {
    test('من دخل لا رسالة غياب له، ومن لم يأتِ تصل وليّه رسالته', () async {
      await env.student(id: 's4');
      await env.enroll(id: 'gs4', studentId: 's4');
      await scan(s1, at(9, 50));
      await attendance.closeDueSessions(at(11, 31));
      final absent = await queue(SmsTemplateKeys.attendanceAbsent);
      expect(absent, hasLength(1));
      expect(absent.single.message, contains('s4'));
      expect(await queue(SmsTemplateKeys.attendancePresent), hasLength(1));
    });

    test('مسح بعد أن أُغلقت الحصة عليه غائباً: تُلغى رسالة غيابه', () async {
      final sessions = CycleService(env.db, env.writer);
      await sessions.addSession(
        groupId: 'g1',
        date: sunday,
        startMinutes: 600,
        endMinutes: 690,
        status: SessionStatus.normal,
      );
      await attendance.closeDueSessions(at(11, 30));
      expect(
        (await queue(SmsTemplateKeys.attendanceAbsent)).single.status,
        SmsStatus.pending.code,
      );
      await scan(s1, at(11, 30, second: 20));
      expect(
        (await queue(SmsTemplateKeys.attendanceAbsent)).single.status,
        SmsStatus.cancelled.code,
      );
      expect(await queue(SmsTemplateKeys.attendancePresent), hasLength(1));
    });
  });

  group('هل بقيت الرسالة صحيحة؟', () {
    Future<String?> obsolete(DateTime now) async =>
        sms.obsolete(await onlyMessage(), now);

    test('حضوره كما هو: نعم، حتى تمضي ساعتان على دخوله', () async {
      await scan(s1, at(9, 50));
      expect(await obsolete(at(9, 51)), isNull);
      expect(await obsolete(at(11, 50)), isNull);
      expect(await obsolete(at(11, 51)), SmsEventService.expiredEntryMessage);
    });

    test('مُسح حضوره أو صُحّح إلى غائب: لا', () async {
      final result = await scan(s1, at(9, 50));
      at(9, 52);
      await attendance.mark(
        sessionId: result.sessionId!,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await obsolete(at(9, 53)), SmsEventService.correctedEntryMessage);
      await attendance.clear(sessionId: result.sessionId!, studentId: 's1');
      expect(await env.db.select(env.db.attendance).get(), isEmpty);
      expect(await obsolete(at(9, 54)), SmsEventService.correctedEntryMessage);
    });

    test('تراجع المدير عن المسح: لا', () async {
      await scan(s1, at(9, 50));
      // المسح يكتب الحضور آخراً، فالتراجع الأخير يردّه.
      final undo = UndoService(env.db, env.writer);
      while ((await env.db.select(env.db.attendance).get()).any(
        (a) => a.deletedAt == null,
      )) {
        expect((await undo.undoLatest()).undone, isTrue);
      }
      expect(await obsolete(at(9, 51)), SmsEventService.correctedEntryMessage);
    });

    test('رسالة وصلت قبل حضورها (المزامنة لم تكتمل): تُرسل', () async {
      await scan(s1, at(9, 50));
      await env.db.delete(env.db.attendance).go();
      expect(await obsolete(at(9, 51)), isNull);
    });

    test('التأخر: لا تنتهي مدته، ويُلغى إن صُحّح', () async {
      await disable(SmsTemplateKeys.attendancePresent);
      final result = await scan(s1, at(10, 12));
      Future<String?> obsolete(DateTime now) async =>
          sms.obsolete((await lateOnes()).single, now);
      expect(await obsolete(at(18, 0)), isNull);
      await attendance.mark(
        sessionId: result.sessionId!,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await obsolete(at(18, 1)), SmsEventService.correctedEntryMessage);
    });

    test('القسم: دخول اليوم يبقى صحيحاً ما دام حاضراً في حصة منه', () async {
      final result = await scan(s2, at(7, 55));
      expect(await obsolete(at(7, 56)), isNull);
      await classAttendance.mark(
        result.sessionId!,
        's2',
        AttendanceStatus.absent,
      );
      expect(await obsolete(at(7, 57)), SmsEventService.correctedEntryMessage);
    });

    test('تأخر القسم يُلغى أيضاً إن صُحّح', () async {
      final result = await scan(s2, at(8, 12));
      Future<String?> obsolete(DateTime now) async =>
          sms.obsolete((await lateOnes()).single, now);
      expect(await obsolete(at(8, 13)), isNull);
      await classAttendance.clear(result.sessionId!, 's2');
      expect(await obsolete(at(8, 14)), SmsEventService.correctedEntryMessage);
    });

    test('بقية الرسائل لا تعنيها هذه القاعدة', () async {
      await attendance.closeDueSessions(at(16, 0));
      final session = CycleService(env.db, env.writer);
      await session.addSession(
        groupId: 'g1',
        date: sunday,
        startMinutes: 600,
        endMinutes: 690,
        status: SessionStatus.normal,
      );
      await attendance.closeDueSessions(at(16, 1));
      final absent = (await queue(SmsTemplateKeys.attendanceAbsent)).single;
      expect(await sms.obsolete(absent, at(23, 0)), isNull);
    });
  });

  test('مُسح خطأً ثم جاء فعلاً: رسالته الملغاة تعود بوقت دخوله', () async {
    final wrong = await scan(s1, at(9, 40));
    at(9, 41);
    await attendance.clear(sessionId: wrong.sessionId!, studentId: 's1');
    final message = await onlyMessage();
    await env.writer.patch(
      env.db.smsQueue,
      key: {'id': message.id},
      values: {
        'status': SmsStatus.cancelled.code,
        'last_error': SmsEventService.correctedEntryMessage,
      },
    );
    await scan(s1, at(9, 58));
    final again = await onlyMessage();
    expect(again.status, SmsStatus.pending.code);
    expect(again.message, contains('09:58'));
    expect(again.lastError, isNull);
    expect(await sms.obsolete(again, at(11, 50)), isNull);
  });

  test('رسالة حذفها المدير لا تعود ولو صُحّح الحضور ومُسح ثانية', () async {
    final wrong = await scan(s1, at(9, 40));
    final key = {'id': (await onlyMessage()).id};
    await env.writer.patch(
      env.db.smsQueue,
      key: key,
      values: {'status': SmsStatus.cancelled.code},
    );
    await env.writer.softDelete(env.db.smsQueue, key: key);
    at(9, 41);
    await attendance.clear(sessionId: wrong.sessionId!, studentId: 's1');
    await scan(s1, at(9, 58));
    expect((await onlyMessage()).status, SmsStatus.cancelled.code);
  });

  test('رسالة أُرسلت لا تعود', () async {
    final first = await scan(s1, at(9, 40));
    final message = await onlyMessage();
    await env.writer.patch(
      env.db.smsQueue,
      key: {'id': message.id},
      values: {'status': SmsStatus.sent.code, 'sent_at': env.time},
    );
    at(9, 45);
    await attendance.clear(sessionId: first.sessionId!, studentId: 's1');
    await scan(s1, at(9, 58));
    expect((await onlyMessage()).status, SmsStatus.sent.code);
  });

  test('جهازان يضعان رسالة الدخول نفسها: معرّف واحد فلا تتكرر', () async {
    final result = await scan(s1, at(9, 50));
    final message = await onlyMessage();
    expect(
      message.id,
      StableId.smsEvent('student_entry:${result.sessionId}:s1'),
    );
  });

  group('مسح سجّله هاتف آخر ووصل بالمزامنة', () {
    /// الأستاذ يمسح من ورقة حصته: يكتب الحضور وحده، فجداول الرسائل ليست له.
    Future<String> teacherScan(String code, DateTime now) async {
      final sessions = CycleService(env.db, env.writer);
      final session = await sessions.addSession(
        groupId: 'g1',
        date: DateKey.of(now),
        startMinutes: 600,
        endMinutes: 690,
        status: SessionStatus.normal,
      );
      env.time = now.millisecondsSinceEpoch;
      final result = await attendance.scanCard(
        sessionId: session.id,
        code: code,
      );
      expect(result.outcome, CardScanOutcome.present);
      return session.id;
    }

    setUp(() async {
      await becomeSender();
    });

    test('المسح من ورقة الحصة لا يكتب رسالة على جهاز صاحبه', () async {
      await teacherScan(s1, at(9, 55));
      expect(await queue(), isEmpty);
    });

    test('هاتف الإرسال يضعها بعد دقيقة، مرة واحدة', () async {
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(9, 55, second: 30)), 0);
      expect(await sms.studentEntriesDue(at(9, 57)), 1);
      expect((await onlyMessage()).message, contains('09:55'));
      expect(await sms.studentEntriesDue(at(9, 58)), 0);
      expect(await queue(), hasLength(1));
    });

    test('مسح الأستاذ بعد بداية الحصة لا يعني أن التلميذ تأخر', () async {
      await teacherScan(s1, at(10, 25));
      expect(await sms.studentEntriesDue(at(10, 27)), 1);
      expect((await onlyMessage()).kind, SmsTemplateKeys.attendancePresent);
    });

    test('جهاز غير معيَّن للإرسال لا يضع شيئاً', () async {
      await teacherScan(s1, at(9, 55));
      await env.writer.save(
        env.db.settings,
        SettingsCompanion.insert(
          key: SettingKeys.smsSenderDevice,
          value: 'جهاز آخر',
          updatedAt: env.writer.now(),
        ),
        key: {'key': SettingKeys.smsSenderDevice},
      );
      expect(await sms.studentEntriesDue(at(9, 57)), 0);
    });

    test('مسح دون إنترنت وصل بعد ساعتين: فات وقته فلا رسالة', () async {
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(11, 56)), 0);
      expect(await queue(), isEmpty);
    });

    test('ما مُسح قبل تفعيل النوع لا رسالة له', () async {
      await policy.setEnabled(
        SmsTemplateKeys.attendancePresent,
        enabled: false,
      );
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(9, 57)), 0);
      at(10, 0);
      await policy.setEnabled(SmsTemplateKeys.attendancePresent, enabled: true);
      expect(await sms.studentEntriesDue(at(10, 2)), 0);
      expect(await queue(), isEmpty);
    });

    test('تسجيل عدة تلاميذ دفعة واحدة ليس مسحاً: لا رسائل', () async {
      final sessions = CycleService(env.db, env.writer);
      final session = await sessions.addSession(
        groupId: 'g1',
        date: sunday,
        startMinutes: 600,
        endMinutes: 690,
        status: SessionStatus.normal,
      );
      at(10, 5);
      await attendance.markMany(
        sessionId: session.id,
        studentIds: ['s1'],
        status: AttendanceStatus.present,
      );
      expect(await sms.studentEntriesDue(at(10, 7)), 0);
      expect(await queue(), isEmpty);
    });

    test('الماسح وضع رسالته من قبل: لا تتكرر', () async {
      await scan(s1, at(10, 12));
      expect(await sms.studentEntriesDue(at(10, 14)), 0);
      await onlyMessage();
      expect(await lateOnes(), hasLength(1));
    });

    test('ما حذفه المدير من الطابور لا يعود مع الجولة التالية', () async {
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(9, 57)), 1);
      final key = {'id': (await onlyMessage()).id};
      await env.writer.patch(
        env.db.smsQueue,
        key: key,
        values: {'status': SmsStatus.cancelled.code},
      );
      await env.writer.softDelete(env.db.smsQueue, key: key);
      expect(await sms.studentEntriesDue(at(9, 58)), 0);
      expect(await scan(s1, at(9, 59)), isNotNull);
      final message = await onlyMessage();
      expect(message.deletedAt, isNotNull);
      expect(message.status, SmsStatus.cancelled.code);
    });

    test('تأخر القسم الذي تركه المدير لا يُعرض عليه كل دقيقة', () async {
      final periods = await env.db.select(env.db.classPeriods).get()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
      // سجّله أستاذ الحصة الأولى يدوياً، فلا رسالة دخول له اليوم؛ ثم تأخر عن الثانية.
      at(8, 5);
      final first = await classAttendance.sessionFor(periods.first.id, sunday);
      await classAttendance.mark(first, 's2', AttendanceStatus.present);
      at(9, 20);
      final second = await classAttendance.sessionFor(periods.last.id, sunday);
      await classAttendance.scanCard(second, s2);
      await env.writer.patch(
        env.db.classAttendance,
        key: {'id': StableId.classAttendance(second, 's2')},
        values: {'late_minutes': 20},
      );
      await sms.studentEntriesDue(at(9, 22));
      final late = (await lateOnes()).single;
      at(9, 23);
      await env.writer.patch(
        env.db.smsQueue,
        key: {'id': late.id},
        values: {'status': SmsStatus.cancelled.code},
      );
      await sms.studentEntriesDue(at(9, 24));
      expect(await lateOnes(), isEmpty);
    });

    test('أستاذ القسم يمسح بطاقات قسمه: رسالة لأول دخول في اليوم', () async {
      final periods = await env.db.select(env.db.classPeriods).get()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
      at(8, 10);
      final first = await classAttendance.sessionFor(periods.first.id, sunday);
      await classAttendance.scanCard(first, s2);
      expect(await queue(), isEmpty);
      expect(await sms.studentEntriesDue(at(8, 12)), 1);
      expect((await onlyMessage()).message, contains('08:10'));
      at(9, 5);
      final second = await classAttendance.sessionFor(periods.last.id, sunday);
      await classAttendance.scanCard(second, s2);
      expect(await sms.studentEntriesDue(at(9, 7)), 0);
      expect(await queue(), hasLength(1));
    });

    test('مسحه الأستاذ خطأً فأُلغيت، ثم مسحه ثانية: تعود', () async {
      final session = await teacherScan(s1, at(9, 40));
      expect(await sms.studentEntriesDue(at(9, 42)), 1);
      at(9, 43);
      await attendance.clear(sessionId: session, studentId: 's1');
      final message = await onlyMessage();
      await env.writer.patch(
        env.db.smsQueue,
        key: {'id': message.id},
        values: {'status': SmsStatus.cancelled.code},
      );
      expect(await sms.studentEntriesDue(at(9, 44)), 0);
      at(9, 59);
      await attendance.scanCard(sessionId: session, code: s1);
      expect(await sms.studentEntriesDue(at(10, 1)), 1);
      final again = await onlyMessage();
      expect(again.status, SmsStatus.pending.code);
      expect(again.message, contains('09:59'));
    });
  });
}
