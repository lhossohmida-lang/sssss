import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// حين يدخل التلميذ ببطاقته: خبر في تطبيق وليّه بلا SMS، والتأخر رسالة تنتظر المدير، والغياب رسالة. للأفواج والأقسام.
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

  /// أخبار الدخول التي وصلت الحساب [account] (حساب s1 إن لم يُذكر).
  Future<List<String>> entries([String account = 'acc-s1']) async => [
    for (final row
        in await (env.db.select(env.db.notifications)
              ..where(
                (n) =>
                    n.kind.equals(EntryNotices.kind) & n.userId.equals(account),
              )
              ..orderBy([(n) => OrderingTerm.asc(n.createdAt)]))
            .get())
      row.body,
  ];

  /// حساب في تطبيق الوليّ يرى التلميذ [studentId]: حسابه، أو حساب وليّ مربوط به.
  Future<void> account(
    String id,
    String studentId, {
    bool guardian = false,
  }) async {
    await env.db
        .into(env.db.parents)
        .insert(
          ParentsCompanion.insert(
            id: 'p-$id',
            createdAt: 1,
            updatedAt: 1,
            phone: '0550123456',
            email: '$id@school.local',
            isGuardian: Value(guardian ? true : null),
          ),
        );
    await env.db
        .into(env.db.userAccounts)
        .insert(
          UserAccountsCompanion.insert(
            id: 'acc-$id',
            createdAt: 1,
            updatedAt: 1,
            email: '$id@school.local',
            role: UserRole.parent.code,
            entityId: Value('p-$id'),
          ),
        );
    if (guardian) {
      await env.db
          .into(env.db.guardianStudents)
          .insert(
            GuardianStudentsCompanion.insert(
              id: 'link-$id',
              createdAt: 1,
              updatedAt: 1,
              guardianId: 'p-$id',
              studentId: studentId,
            ),
          );
    } else {
      await env.db.customUpdate(
        'UPDATE students SET parent_account_id = ? WHERE id = ?',
        variables: [Variable<String>('p-$id'), Variable<String>(studentId)],
      );
    }
  }

  /// يبدّل دور حساب هذا الجهاز (`u1`) وصلاحياته.
  Future<void> signInAs(UserRole role, {String permissions = '{}'}) async {
    await env.db.customStatement(
      'INSERT OR REPLACE INTO workers (id, created_at, updated_at, name, phone, '
      'email, qr_code, permissions) '
      "VALUES ('w1', 1, 1, 'عامل', '0550', 'w1@school.local', 'W-1', ?)",
      [permissions],
    );
    await env.db.customStatement(
      "UPDATE user_accounts SET role = ?, entity_id = 'w1' WHERE id = 'u1'",
      [role.code],
    );
  }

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
    await env.db
        .into(env.db.userAccounts)
        .insert(
          UserAccountsCompanion.insert(
            id: 'u1',
            createdAt: 1,
            updatedAt: 1,
            email: 'owner@school.local',
            role: UserRole.owner.code,
          ),
        );
    await account('s1', 's1');
    await account('father', 's1', guardian: true);
    await account('s2', 's2');
    await scanner.loadIndex();
  });

  tearDown(() => env.close());

  group('الدخول إلى حصة فوج', () {
    test('أوقفه المدير: المسح لا يكتب شيئاً', () async {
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
      expect(await entries(), isEmpty);
      expect(await sms.studentEntriesDue(at(9, 52)), 0);
    });

    test('خبر في تطبيق التلميذ ووليّه بالمادة والساعة، ولا SMS', () async {
      await scan(s1, at(9, 50));
      const text = 'مدرسة النجاح: دخل تلميذ s1 إلى حصة رياضيات على 09:50.';
      expect(await entries(), [text]);
      expect(await entries('acc-father'), [text]);
      expect(await entries('acc-s2'), isEmpty);
      expect(await queue(), isEmpty);
    });

    test('تلميذ بلا حساب في التطبيق: لا خبر ولا SMS', () async {
      await env.student(id: 's5');
      await setQr('s5', 'S-EEEEEEEEEE');
      await env.enroll(id: 'gs5', studentId: 's5');
      await scanner.loadIndex();
      await scan('S-EEEEEEEEEE', at(9, 50));
      expect(await env.db.select(env.db.attendance).get(), hasLength(1));
      expect(await env.db.select(env.db.notifications).get(), isEmpty);
      expect(await queue(), isEmpty);
    });

    test('يكتبه المدير، وعامل له تعديل الطلبات، لا غيرهما', () async {
      await signInAs(UserRole.worker, permissions: '{"scanner":["use"]}');
      await scan(s1, at(9, 50));
      expect(await sms.studentEntriesDue(at(9, 52)), 0);
      expect(await entries(), isEmpty);
      await signInAs(UserRole.worker, permissions: '{"requests":["edit"]}');
      expect(await sms.studentEntriesDue(at(9, 53)), 1);
      expect((await entries()).single, contains('09:50'));
    });

    test('بطاقة تُمسح مرتين: خبر واحد', () async {
      await scan(s1, at(9, 50));
      await scan(s1, at(9, 50, second: 5));
      await scan(s1, at(10, 20));
      expect(await entries(), hasLength(1));
    });

    test('خبر قرأه الوليّ لا يعود جديداً بمسح ثانٍ', () async {
      final result = await scan(s1, at(9, 50));
      await env.db.customUpdate('UPDATE notifications SET read_at = 5');
      final again = await sms.studentEntered(
        sessionId: result.sessionId!,
        studentId: 's1',
        at: at(9, 52),
      );
      expect(again, isFalse);
      final notices = await env.db.select(env.db.notifications).get();
      expect(notices, hasLength(2));
      expect(notices.map((n) => n.readAt), everyElement(5));
    });

    test('حصتان في اليوم نفسه: خبر لكل دخول', () async {
      await scan(s1, at(9, 50));
      await scan(s1, at(13, 55));
      final messages = await entries();
      expect(messages, hasLength(2));
      expect(messages.first, contains('09:50'));
      expect(messages.last, contains('13:55'));
    });

    test('سُجّل حاضراً قبل مجيئه ثم مسح بطاقته: الخبر عند المسح', () async {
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
      expect(await entries(), isEmpty, reason: 'التسجيل اليدوي ليس دخولاً');
      await scan(s1, at(9, 55));
      expect((await entries()).single, contains('09:55'));
    });

    test('وليّ بلا رقم صالح: الخبر في التطبيق لا يحتاجه', () async {
      await setPhone('s1', '');
      final result = await scan(s1, at(9, 50));
      expect(result.outcome, ScanOutcome.studentOk);
      expect(await entries(), hasLength(1));
    });

    test('من يحضر مع فوج آخر لمادته: وليّه يُخبَر بدخوله اليوم', () async {
      // s3 في فوج الثلاثاء، ودخل الأحد مع g1.
      await env.group(id: 'g3', number: 3, teacherId: 't1');
      await env.slot(id: 'sl3', groupId: 'g3', weekday: DateTime.tuesday);
      await env.student(id: 's3');
      await setQr('s3', 'S-CCCCCCCCCC');
      await env.enroll(id: 'gs3', groupId: 'g3', studentId: 's3');
      await account('s3', 's3');
      await scanner.loadIndex();
      final result = await scan('S-CCCCCCCCCC', at(10, 20));
      expect(result.attendedGroupNumber, 1);
      expect((await entries('acc-s3')).single, contains('10:20'));
    });
  });

  group('التأخر عن حصة فوج', () {
    test('بعد مهلة السماح: «دخل» في التطبيق، و«تأخر» تنتظر المدير', () async {
      await scan(s1, at(10, 12));
      expect((await entries()).single, contains('10:12'));
      expect(await queue(), hasLength(1));
      final late = (await lateOnes()).single;
      expect(late.kind, SmsTemplateKeys.attendanceLate);
      expect(
        late.message,
        'مدرسة النجاح: تأخر تلميذ s1 عن حصة رياضيات يوم 2026-11-15 بـ 12 دقيقة.',
      );
    });

    test('داخل المهلة: دخول عادي', () async {
      await scan(s1, at(10, 4));
      expect(await entries(), hasLength(1));
      expect(await queue(), isEmpty);
    });

    test('أوقف المدير رسالة التأخر: لا شيء ينتظر اختياره', () async {
      await disable(SmsTemplateKeys.attendanceLate);
      await scan(s1, at(10, 12));
      expect(await queue(), isEmpty);
    });

    test('أوقف خبر الدخول وحده: المتأخر ما زال يُعرض عليه', () async {
      await disable(SmsTemplateKeys.attendancePresent);
      await scan(s1, at(9, 55));
      expect(await queue(), isEmpty);
      await scan(s1, at(14, 30));
      expect((await lateOnes()).single.message, contains('30 دقيقة'));
    });
  });

  group('أقسام المدرسة الخاصة', () {
    test('أول دخول في اليوم وحده: لا خبر لكل حصة', () async {
      await scan(s2, at(7, 55));
      await scan(s2, at(9, 2));
      expect((await entries('acc-s2')).single, contains('07:55'));
      expect(await queue(), isEmpty);
    });

    test('متأخر: «دخل» مرة في اليوم، والتأخر ينتظر المدير', () async {
      await scan(s2, at(8, 12));
      await scan(s2, at(9, 1));
      expect((await entries('acc-s2')).single, contains('08:12'));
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
      expect(await entries('acc-s2'), isEmpty);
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
      expect(await entries(), hasLength(1));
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
      expect(await entries(), hasLength(1));
    });
  });

  group('هل بقيت الرسالة صحيحة؟', () {
    Future<String?> obsolete(DateTime now) async =>
        sms.obsolete((await lateOnes()).single, now);

    test('مُسح حضوره أو صُحّح إلى غائب: لا', () async {
      final result = await scan(s1, at(10, 12));
      expect(await obsolete(at(10, 13)), isNull);
      at(10, 14);
      await attendance.mark(
        sessionId: result.sessionId!,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await obsolete(at(10, 15)), SmsEventService.correctedEntryMessage);
      await attendance.clear(sessionId: result.sessionId!, studentId: 's1');
      expect(await env.db.select(env.db.attendance).get(), isEmpty);
      expect(await obsolete(at(10, 16)), SmsEventService.correctedEntryMessage);
    });

    test('تراجع المدير عن المسح: لا', () async {
      await scan(s1, at(10, 12));
      // المسح يكتب الحضور آخراً، فالتراجع الأخير يردّه.
      final undo = UndoService(env.db, env.writer);
      while ((await env.db.select(env.db.attendance).get()).any(
        (a) => a.deletedAt == null,
      )) {
        expect((await undo.undoLatest()).undone, isTrue);
      }
      expect(await obsolete(at(10, 13)), SmsEventService.correctedEntryMessage);
    });

    test('رسالة وصلت قبل حضورها (المزامنة لم تكتمل): تُرسل', () async {
      await scan(s1, at(10, 12));
      await env.db.delete(env.db.attendance).go();
      expect(await obsolete(at(10, 13)), isNull);
    });

    test('التأخر: لا تنتهي مدته، ويُلغى إن صُحّح', () async {
      final result = await scan(s1, at(10, 12));
      expect(await obsolete(at(18, 0)), isNull);
      await attendance.mark(
        sessionId: result.sessionId!,
        studentId: 's1',
        status: AttendanceStatus.absent,
      );
      expect(await obsolete(at(18, 1)), SmsEventService.correctedEntryMessage);
    });

    test('تأخر القسم يُلغى أيضاً إن صُحّح', () async {
      final result = await scan(s2, at(8, 12));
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

  test('مُسح خطأً ثم جاء متأخراً فعلاً: رسالته الملغاة تعود بوقته', () async {
    final wrong = await scan(s1, at(10, 10));
    at(10, 11);
    await attendance.clear(sessionId: wrong.sessionId!, studentId: 's1');
    final message = (await lateOnes()).single;
    await env.writer.patch(
      env.db.smsQueue,
      key: {'id': message.id},
      values: {
        'status': SmsStatus.cancelled.code,
        'last_error': SmsEventService.correctedEntryMessage,
      },
    );
    await scan(s1, at(10, 20));
    final again = (await lateOnes()).single;
    expect(again.id, message.id);
    expect(again.message, contains('20 دقيقة'));
    expect(again.lastError, isNull);
  });

  for (final (name, status, deleted) in [
    ('حذفها المدير', SmsStatus.cancelled, true),
    ('أُرسلت', SmsStatus.sent, false),
  ]) {
    test('رسالة تأخر $name لا تعود ولو مُسح ثانية', () async {
      final first = await scan(s1, at(10, 10));
      final key = {'id': (await lateOnes()).single.id};
      await env.writer.patch(
        env.db.smsQueue,
        key: key,
        values: {'status': status.code},
      );
      if (deleted) await env.writer.softDelete(env.db.smsQueue, key: key);
      at(10, 15);
      await attendance.clear(sessionId: first.sessionId!, studentId: 's1');
      await scan(s1, at(10, 20));
      expect((await queue()).single.status, status.code);
    });
  }

  test('جهازان يكتبان الخبر نفسه: معرّف واحد فلا يتكرر', () async {
    final result = await scan(s1, at(9, 50));
    final ids = {
      for (final n in await env.db.select(env.db.notifications).get()) n.id,
    };
    expect(ids, {
      for (final account in ['acc-s1', 'acc-father'])
        StableId.entryNotice('student_entry:${result.sessionId}:s1', account),
    });
  });

  group('مسح سجّله هاتف آخر ووصل بالمزامنة', () {
    /// الأستاذ يمسح من ورقة حصته: يكتب الحضور وحده.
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

    test('المسح من ورقة الحصة لا يكتب خبراً على جهاز صاحبه', () async {
      await teacherScan(s1, at(9, 55));
      expect(await entries(), isEmpty);
    });

    test(
      'جهاز المدير يكتبه بعد دقيقة، مرة واحدة، ولو كان SMS متوقفاً',
      () async {
        await teacherScan(s1, at(9, 55));
        expect(await sms.studentEntriesDue(at(9, 55, second: 30)), 0);
        expect(await sms.studentEntriesDue(at(9, 57)), 1);
        expect((await entries()).single, contains('09:55'));
        expect(await sms.studentEntriesDue(at(9, 58)), 0);
        expect(await entries(), hasLength(1));
        expect(await queue(), isEmpty);
      },
    );

    test('مسح الأستاذ بعد بداية الحصة لا يعني أن التلميذ تأخر', () async {
      await teacherScan(s1, at(10, 25));
      expect(await sms.studentEntriesDue(at(10, 27)), 1);
      expect(await queue(), isEmpty);
    });

    test('مسح دون إنترنت وصل بعد ساعتين: فات وقته فلا خبر', () async {
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(11, 56)), 0);
      expect(await entries(), isEmpty);
    });

    test('ما مُسح قبل تفعيل النوع لا خبر له', () async {
      await policy.setEnabled(
        SmsTemplateKeys.attendancePresent,
        enabled: false,
      );
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(9, 57)), 0);
      at(10, 0);
      await policy.setEnabled(SmsTemplateKeys.attendancePresent, enabled: true);
      expect(await sms.studentEntriesDue(at(10, 2)), 0);
      expect(await entries(), isEmpty);
    });

    test('تسجيل عدة تلاميذ دفعة واحدة ليس مسحاً: لا أخبار', () async {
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
      expect(await entries(), isEmpty);
    });

    test('الماسح كتب خبره من قبل: لا يتكرر', () async {
      await scan(s1, at(10, 12));
      expect(await sms.studentEntriesDue(at(10, 14)), 0);
      expect(await entries(), hasLength(1));
      expect(await lateOnes(), hasLength(1));
    });

    test('خبر حذفه الوليّ من تطبيقه لا يعود مع الجولة التالية', () async {
      await teacherScan(s1, at(9, 55));
      expect(await sms.studentEntriesDue(at(9, 57)), 1);
      for (final n in await env.db.select(env.db.notifications).get()) {
        await env.writer.softDelete(env.db.notifications, key: {'id': n.id});
      }
      expect(await sms.studentEntriesDue(at(9, 58)), 0);
      expect(await entries(), hasLength(1));
    });

    test('هاتف الإرسال بحساب عامل: يعرض تأخر القسم، ولا يكتب خبراً', () async {
      final periods = await env.db.select(env.db.classPeriods).get()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
      at(8, 20);
      final first = await classAttendance.sessionFor(periods.first.id, sunday);
      await classAttendance.scanCard(first, s2);
      await env.writer.patch(
        env.db.classAttendance,
        key: {'id': StableId.classAttendance(first, 's2')},
        values: {'late_minutes': 20},
      );
      await signInAs(UserRole.worker);
      expect(await sms.studentEntriesDue(at(8, 22)), 0);
      expect(await lateOnes(), isEmpty, reason: 'ليس هاتف الإرسال');
      await becomeSender();
      expect(await sms.studentEntriesDue(at(8, 23)), 0);
      expect((await lateOnes()).single.message, contains('20 دقيقة'));
      expect(await entries('acc-s2'), isEmpty);
    });

    test('تأخر القسم الذي تركه المدير لا يُعرض عليه كل دقيقة', () async {
      final periods = await env.db.select(env.db.classPeriods).get()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
      // سجّله أستاذ الحصة الأولى يدوياً، فلا خبر دخول له اليوم؛ ثم تأخر عن الثانية.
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

    test('أستاذ القسم يمسح بطاقات قسمه: خبر لأول دخول في اليوم', () async {
      final periods = await env.db.select(env.db.classPeriods).get()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
      at(8, 10);
      final first = await classAttendance.sessionFor(periods.first.id, sunday);
      await classAttendance.scanCard(first, s2);
      expect(await entries('acc-s2'), isEmpty);
      expect(await sms.studentEntriesDue(at(8, 12)), 1);
      expect((await entries('acc-s2')).single, contains('08:10'));
      at(9, 5);
      final second = await classAttendance.sessionFor(periods.last.id, sunday);
      await classAttendance.scanCard(second, s2);
      expect(await sms.studentEntriesDue(at(9, 7)), 0);
      expect(await entries('acc-s2'), hasLength(1));
    });
  });
}
