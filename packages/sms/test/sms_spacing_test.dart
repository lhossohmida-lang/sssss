import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_sms/testing.dart';

/// هاتف وهمي يسجّل متى خرجت كل رسالة وماذا كان فيها.
class _Phone with GrantedSmsPermissions {
  _Phone(this.clock);

  final DateTime Function() clock;
  final List<({DateTime at, String phone, String text, int slot})> out = [];
  final List<DateTime> attempts = [];
  List<int> slots = [0];
  int services = 0;

  /// تُستدعى قبل كل إرسال، وقد ترمي.
  void Function()? onSend;

  @override
  Future<List<SmsSimCard>> availableSimCards() async => [
    for (final slot in slots)
      SmsSimCard(
        slotIndex: slot,
        subscriptionId: slot + 1,
        displayName: 'SIM',
        carrierName: 'Carrier',
      ),
  ];

  @override
  Future<void> startForegroundService() async => services++;

  @override
  Future<void> stopForegroundService() async => services--;

  @override
  Future<void> send(SmsQueueRow message, {required int simSlotIndex}) async {
    attempts.add(clock());
    onSend?.call();
    out.add((
      at: clock(),
      phone: message.phone,
      text: message.message,
      slot: simSlotIndex,
    ));
  }
}

void main() {
  const gap = Duration(minutes: 5);
  late AppDatabase db;
  late SyncWriter writer;
  late DateTime now;
  late _Phone phone;
  late List<Duration> waits;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 31, 8);
    waits = [];
    phone = _Phone(() => now);
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner', userName: 'المدير'),
      clock: () => now.toUtc().millisecondsSinceEpoch,
    );
    // شريحة مستعملة من قبل؛ الجديدة في مجموعتها أسفل الملف.
    await DevicePreferences(db).write(DevicePreferences.smsSimKey, '1');
  });
  tearDown(() => db.close());

  // كما يُبنى في التطبيق: بلا تحديد الفاصل. كل نداء تطبيق أُغلق وفُتح من جديد.
  SmsQueueService queue() => SmsQueueService(db, writer, now: () => now);

  SmsDispatchWorker worker({Future<bool> Function()? isSender}) =>
      SmsDispatchWorker(
        queue: queue(),
        settings: SmsSettingsService(db, writer),
        platform: phone,
        isSender: isSender,
        now: () => now,
        delay: (wait) async {
          expect(phone.services, 1, reason: 'الخدمة تعمل أثناء الانتظار');
          waits.add(wait);
          now = now.add(wait);
        },
        maxScheduledWait: SmsQueueService.minSendGap,
      );

  Future<SmsQueueRow> add(
    int number,
    String text, [
    String kind = SmsTemplateKeys.paymentReminder,
  ]) => queue().enqueue(
    phone: '05501234${'$number'.padLeft(2, '0')}',
    message: text,
    kind: kind,
  );

  Future<SmsQueueRow> row(String id) =>
      (db.select(db.smsQueue)..where((r) => r.id.equals(id))).getSingle();

  void expectSpaced(List<DateTime> times) {
    for (var i = 1; i < times.length; i++) {
      expect(
        times[i].difference(times[i - 1]),
        greaterThanOrEqualTo(gap),
        reason: 'بين ${times[i - 1]} و${times[i]}',
      );
    }
  }

  group('الفاصل بين رسالتين', () {
    test('خمس دقائق على الأقل، والخدمة تعمل طوال الجولة', () async {
      expect(SmsQueueService.minSendGap, gap);
      for (var i = 0; i < 12; i++) {
        await add(i, 'رسالة $i');
      }
      final report = await worker().start();
      expect(report.sent, 12);
      expectSpaced(phone.attempts);
      expect(now, DateTime(2026, 12, 31, 8, 55));
      expect(phone.services, 0);
    });

    test('يبقى بعد إغلاق التطبيق وفتحه، ومع كل ضغطة «أرسل الآن»', () async {
      await add(1, 'أولى');
      await worker().start();
      now = now.add(const Duration(minutes: 1));
      await add(2, 'ثانية');
      final sent = <String>[];
      for (var i = 0; i < 5; i++) {
        final result = await queue().processNext((m) async => sent.add(m.id));
        expect(result.kind, SmsProcessKind.spaced);
        expect(result.scheduledAt, DateTime(2026, 12, 31, 8, 5));
      }
      expect(sent, isEmpty);
      await worker().start();
      expect(phone.attempts, [
        DateTime(2026, 12, 31, 8),
        DateTime(2026, 12, 31, 8, 5),
      ]);
    });

    test('المحاولة الفاشلة وإعادتها تُحسبان', () async {
      await add(1, 'أولى');
      await add(2, 'ثانية');
      var failures = 2;
      phone.onSend = () {
        if (failures-- > 0) throw StateError('لا شبكة');
      };
      final report = await worker().start();
      expect(report.sent, 2);
      expect(phone.attempts, hasLength(4));
      expectSpaced(phone.attempts);
    });

    test('إرسال طال دقائق: يُحسب الفاصل من نهايته', () async {
      await add(1, 'أولى');
      await add(2, 'ثانية');
      phone.onSend = () => now = now.add(const Duration(minutes: 4));
      await worker().start();
      expect(phone.attempts.last, DateTime(2026, 12, 31, 8, 9));
    });

    test('ساعة الهاتف أُرجعت: ينتظر فاصلاً واحداً لا أكثر', () async {
      await add(1, 'أولى');
      await worker().start();
      now = DateTime(2026, 12, 30, 9);
      await add(2, 'ثانية');
      await worker().start();
      expect(phone.attempts.last, DateTime(2026, 12, 30, 9, 5));
    });

    test('هاتف حلّ محل آخر ينتظر، وأول هاتف في المدرسة لا ينتظر', () async {
      final sender = SmsSenderDevice(db, writer);
      await sender.claimIfUnassigned();
      await add(1, 'أولى');
      await worker(isSender: sender.isThisDevice).start();
      expect(waits, isEmpty);

      now = now.add(const Duration(hours: 1));
      await db.customStatement(
        "UPDATE settings SET value = 'old-phone' WHERE key = 'sms_sender_device'",
      );
      await sender.claim();
      await add(2, 'ثانية');
      await worker(isSender: sender.isThisDevice).start();
      expect(waits, [gap]);
    });
  });

  group('إيقاف الإرسال أثناء جولة طويلة', () {
    test('توقيف المطوّر يسري قبل الرسالة التالية', () async {
      final sender = SmsSenderDevice(db, writer);
      await sender.claim();
      for (var i = 0; i < 5; i++) {
        await add(i, 'رسالة $i');
      }
      phone.onSend = () {
        if (phone.attempts.length == 2) {
          db.customStatement(
            "UPDATE settings SET value = 'paused-by-developer' "
            "WHERE key = 'sms_sender_device'",
          );
        }
      };
      final run = worker(isSender: sender.isThisDevice);
      final dispatcher = SmsAutoDispatcher(
        pendingCounts: const Stream.empty(),
        isSender: sender.claimIfUnassigned,
        run: run.start,
        stop: run.stop,
        now: () => now,
      )..start();
      addTearDown(dispatcher.dispose);
      await expectLater(
        dispatcher.statuses,
        emitsThrough(const SmsAutoStatus(SmsAutoState.otherDevice)),
      );
      expect(phone.out, hasLength(2));
      expect(await queue().pendingCount(), 3, reason: 'لا تضيع رسالة');
      expect(phone.services, 0);
    });

    test('الشريحة تُقرأ قبل كل رسالة', () async {
      phone.slots = [0, 1];
      final settings = SmsSettingsService(db, writer);
      await settings.saveSimSlotIndex(0);
      await add(1, 'أولى');
      await add(2, 'ثانية');
      phone.onSend = () => phone.slots = [1];
      await worker().start();
      expect(phone.out.map((m) => m.slot), [0, 1]);
    });

    test('ثلاث رسائل مرفوضة على التوالي توقف الإرسال وتشرح', () async {
      for (var i = 0; i < 6; i++) {
        await add(i, 'رسالة $i');
      }
      phone.onSend = () => throw const SmsTransportException('مرفوضة');
      await expectLater(
        worker().start(),
        throwsA(
          isA<SmsTransportException>().having(
            (e) => e.message,
            'message',
            SmsDispatchWorker.refusedMessage,
          ),
        ),
      );
      expect(phone.attempts, hasLength(SmsDispatchWorker.maxRefusals));
      expect(await queue().pendingCount(), 6);
      expect(phone.services, 0);
    });
  });

  group('من يخرج أولاً', () {
    test('الدخول، ثم الغياب، ثم الوصل، ثم دخول التلميذ، ثم الباقي', () async {
      await add(1, 'جماعية', SmsTemplateKeys.broadcast);
      await add(2, 'تذكير');
      await add(3, 'دخل', SmsTemplateKeys.attendancePresent);
      await add(4, 'وصل', SmsTemplateKeys.paymentReceipt);
      await add(5, 'غاب', SmsTemplateKeys.attendanceAbsent);
      await add(6, 'غاب بعده', SmsTemplateKeys.attendanceAbsent);
      await add(7, 'حساب', SmsTemplateKeys.accountCreated);
      await worker().start();
      expect(phone.out.map((m) => m.text), [
        'حساب',
        'غاب',
        'غاب بعده',
        'وصل',
        'دخل',
        'جماعية',
        'تذكير',
      ]);
    });

    test('قديمة أعاد المدير إرسالها لا تسبق أخبار اليوم', () async {
      await add(1, 'غاب قبل أسبوع', SmsTemplateKeys.attendanceAbsent);
      now = now.add(const Duration(days: 7));
      await queue().sendHeld();
      await add(2, 'تذكير اليوم');
      await add(3, 'غاب اليوم', SmsTemplateKeys.attendanceAbsent);
      await worker().start();
      expect(phone.out.map((m) => m.text), [
        'غاب اليوم',
        'غاب قبل أسبوع',
        'تذكير اليوم',
      ]);
    });

    test(
      'مئة دخول معاً: 24 تخرج في ساعتين والباقي يُلغى، والغياب يخرج',
      () async {
        for (var i = 0; i < 100; i++) {
          await add(i, 'دخل $i', SmsTemplateKeys.attendancePresent);
        }
        await queue().enqueue(
          phone: '0660123456',
          message: 'غاب',
          kind: SmsTemplateKeys.attendanceAbsent,
        );
        // رسائل الدخول تُربط بحدث حتى تنتهي مدتها.
        await db.customStatement(
          "UPDATE sms_queue SET event_key = 'student_entry:se:' || id "
          "WHERE kind = 'attendance_present'",
        );
        await worker().start();
        expectSpaced(phone.attempts);
        expect(phone.out.where((m) => m.text == 'غاب'), hasLength(1));
        expect(phone.out.where((m) => m.text != 'غاب'), hasLength(24));
        expect(
          phone.attempts.last.isAfter(DateTime(2026, 12, 31, 10, 5)),
          isFalse,
        );
        expect(await queue().pendingCount(), 0);
      },
    );
  });

  group('رسائل الرقم الواحد', () {
    test('ما ينتظر منها معاً يخرج في رسالة واحدة باسم المدرسة مرة', () async {
      final entry = await add(
        1,
        'النجاح: دخل أحمد على 08:00.',
        SmsTemplateKeys.attendancePresent,
      );
      final receipt = await add(
        1,
        'النجاح: وصل 12 بقيمة 2000 دج.',
        SmsTemplateKeys.paymentReceipt,
      );
      await add(
        2,
        'النجاح: دخل علي على 08:00.',
        SmsTemplateKeys.attendancePresent,
      );
      final report = await worker().start();
      expect(report.sent, 2);
      expect(
        phone.out.first.text,
        'النجاح: وصل 12 بقيمة 2000 دج.\nدخل أحمد على 08:00.',
      );
      for (final id in [entry.id, receipt.id]) {
        expect((await row(id)).status, SmsStatus.sent.code);
      }
      // تُحسب رسالة واحدة من الحد الشهري.
      await SmsSettingsService(db, writer).saveMonthlyLimit(3);
      await add(3, 'أخرى');
      now = now.add(const Duration(hours: 1));
      expect((await worker().start()).sent, 1);
    });

    test('بيانات الدخول وحدها دائماً، والطويلة لا تُجمع', () async {
      await add(1, 'كلمة السر: 4821', SmsTemplateKeys.accountCreated);
      await add(1, 'غاب', SmsTemplateKeys.attendanceAbsent);
      await add(1, 'ط' * SmsQueueService.maxJoinedLength);
      await worker().start();
      expect(phone.out.map((m) => m.text.length), [
        'كلمة السر: 4821'.length,
        'غاب'.length,
        SmsQueueService.maxJoinedLength,
      ]);
    });

    test(
      'فشل الرسالة المجمّعة يعيدها كلها، وبلا محاولة أخرى تفشل كلها',
      () async {
        final a = await add(1, 'أ: واحد');
        final b = await add(1, 'أ: اثنان');
        phone.onSend = () => throw const SmsTransportException('انقطاع');
        final slot = await queue().processNext(
          (m) => phone.send(m, simSlotIndex: 0),
        );
        expect(slot.kind, SmsProcessKind.retryScheduled);
        for (final id in [a.id, b.id]) {
          final saved = await row(id);
          expect(saved.status, SmsStatus.pending.code);
          expect(saved.attempts, 1);
          expect(saved.message, startsWith('أ: '), reason: 'نصها كما كُتب');
        }
        now = now.add(gap);
        phone.onSend = () =>
            throw const SmsTransportException('رقم غير صالح', retryable: false);
        await queue().processNext((m) => phone.send(m, simSlotIndex: 0));
        expect((await row(a.id)).status, SmsStatus.failed.code);
        expect((await row(b.id)).status, SmsStatus.failed.code);
      },
    );
  });

  test('إلغاء حصة قسم لا يُرسل بعد بداية الحصة', () async {
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db
        .into(db.classSessions)
        .insert(
          ClassSessionsCompanion.insert(
            id: 'cs1',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            subjectId: 'math',
            teacherId: 't1',
            date: '2026-12-31',
            startMinutes: 10 * 60,
            endMinutes: 11 * 60,
            status: const Value('cancelled'),
          ),
        );
    Future<SmsQueueRow> news(int number) async {
      final saved = await add(
        number,
        'أُلغيت الحصة $number',
        SmsTemplateKeys.classCancelled,
      );
      await writer.patch(
        db.smsQueue,
        key: {'id': saved.id},
        values: {'event_key': 'class_schedule:cs1:cancelled:${saved.phone}'},
      );
      return saved;
    }

    await news(1);
    await queue().processNext((m) => phone.send(m, simSlotIndex: 0));
    expect(phone.out, hasLength(1));
    now = DateTime(2026, 12, 31, 10);
    final late = await news(2);
    await worker().start();
    expect(phone.out, hasLength(1));
    expect(
      (await row(late.id)).lastError,
      SmsEventService.startedSessionMessage,
    );
  });

  group('حدود الشريحة', () {
    Future<void> newSim() =>
        DevicePreferences(db).write(DevicePreferences.smsSimKey, null);
    Iterable<String> sentOn(int day) =>
        phone.out.where((m) => m.at.day == day).map((m) => m.text);

    test('شريحة جديدة: 30 في اليوم، وآخر 20 منها للغياب والوصولات', () async {
      now = DateTime(2026, 12, 7, 8);
      await newSim();
      for (var i = 0; i < 40; i++) {
        await add(i, 'تذكير $i');
      }
      for (var i = 40; i < 70; i++) {
        await add(i, 'غياب $i', SmsTemplateKeys.attendanceAbsent);
      }
      final report = await worker().start();
      expect(sentOn(7), hasLength(30));
      expect(sentOn(7), everyElement(startsWith('غياب')));
      expect(report.deferredUntil, DateTime(2026, 12, 8, 7));

      // الغد: لا غياب، فتخرج 10 من غيره وتبقى 20 محجوزة.
      now = report.deferredUntil!;
      final next = await worker().start();
      expect(sentOn(8), hasLength(10));
      expect(sentOn(8), everyElement(startsWith('تذكير')));

      // غياب يصل بعد أن توقف الباقي يخرج في يومه.
      expect(next.deferredUntil, DateTime(2026, 12, 9, 7));
      await add(70, 'غياب متأخر', SmsTemplateKeys.attendanceAbsent);
      await worker().start();
      expect(sentOn(8).last, 'غياب متأخر');
    });

    test('حد اليوم يوقف الغياب أيضاً حتى الغد', () async {
      now = DateTime(2026, 12, 7, 8);
      await SmsSettingsService(db, writer).saveDailyLimit(3);
      for (var i = 0; i < 5; i++) {
        await add(i, 'غياب $i', SmsTemplateKeys.attendanceAbsent);
      }
      final report = await worker().start();
      expect(sentOn(7), hasLength(3));
      expect(report.deferredUntil, DateTime(2026, 12, 8, 7));
    });

    test('تأجيل العادي إلى الغد لا يؤخر غياباً موعده بعد ساعة', () async {
      now = DateTime(2026, 12, 7, 8);
      await SmsSettingsService(db, writer).saveDailyLimit(3);
      await add(1, 'تذكير 1');
      await add(2, 'تذكير 2');
      final absence = await add(3, 'غياب', SmsTemplateKeys.attendanceAbsent);
      final due = now.add(const Duration(hours: 1));
      await writer.patch(
        db.smsQueue,
        key: {'id': absence.id},
        values: {'not_before': due.toUtc().millisecondsSinceEpoch},
      );
      final report = await worker().start();
      expect(phone.out.map((m) => m.text), ['تذكير 1']);
      expect(report.deferredUntil, due);
      now = due;
      await worker().start();
      expect(phone.out.last.text, 'غياب');
    });

    test('الحد يكبر كل أسبوع ثم يزول، وحد المدير يبقى فوقه', () async {
      await newSim();
      final start = now;
      await queue().useSim(7);
      Future<int?> after(int days) =>
          queue().dailyLimit(start.add(Duration(days: days)));
      expect(
        [
          for (final d in [0, 6, 7, 14, 21]) await after(d),
        ],
        [30, 30, 60, 100, null],
      );
      await SmsSettingsService(db, writer).saveDailyLimit(80);
      expect(
        [
          for (final d in [0, 14, 21]) await after(d),
        ],
        [30, 80, 80],
      );

      // نفس الشريحة لا تعيد البداية، وأخرى في الهاتف نفسه تعيدها.
      now = start.add(const Duration(days: 30));
      await queue().useSim(7);
      expect(await queue().newSimLimit(now), isNull);
      await queue().useSim(8);
      expect(await queue().newSimLimit(now), 30);
      await queue().setSimSince(DateTime(2000));
      expect(await queue().newSimLimit(now), isNull);
    });

    test('مدرسة ترسل منذ شهر لا تعود إلى البداية بعد التحديث', () async {
      await newSim();
      final old = await add(1, 'قديمة');
      await writer.patch(
        db.smsQueue,
        key: {'id': old.id},
        values: {
          'status': SmsStatus.sent.code,
          'sent_at': now
              .subtract(const Duration(days: 30))
              .millisecondsSinceEpoch,
        },
      );
      await queue().useSim(7);
      expect(await queue().dailyLimit(now), isNull);
    });
  });

  group('من لا تُرسل إليه', () {
    test('رقم لا يريد صاحبه رسائل: لا يصله إلا بيانات الدخول', () async {
      final optOuts = SmsOptOuts(db, writer);
      await optOuts.set('0550123401', optedOut: true);
      final absence = await add(1, 'غياب', SmsTemplateKeys.attendanceAbsent);
      await add(1, 'كلمة السر', SmsTemplateKeys.passwordReset);
      await add(2, 'غيره');
      await worker().start();
      expect(phone.out.map((m) => m.text), ['كلمة السر', 'غيره']);
      expect(
        (await row(absence.id)).lastError,
        SmsQueueService.optedOutMessage,
      );

      await optOuts.set('+213550123401', optedOut: false);
      await add(1, 'عاد فقبل');
      await worker().start();
      expect(phone.out.last.text, 'عاد فقبل');
    });

    Future<SmsQueueRow> fail(int number) async {
      final saved = await add(number, 'إلى $number');
      now = now.add(gap);
      await queue().processNext(
        (_) async =>
            throw const SmsTransportException('مرفوضة', retryable: false),
      );
      expect((await row(saved.id)).status, SmsStatus.failed.code);
      now = now.add(gap);
      return saved;
    }

    test('رقم فشلت إليه رسالتان وغيره يصل: لا إلحاح عليه', () async {
      final first = await fail(1);
      await add(2, 'تصل');
      await worker().start();
      await fail(1);
      final third = await add(1, 'ثالثة');
      await worker().start();
      expect(phone.out.map((m) => m.text), ['تصل']);
      expect((await row(third.id)).lastError, SmsQueueService.badNumberMessage);

      // صحّح المدير أو أعاد المحاولة: يعود الرقم.
      await queue().retry(first.id);
      now = now.add(gap);
      await worker().start();
      expect(phone.out.last.text, 'إلى 1');
      await add(1, 'رابعة');
      await worker().start();
      expect(phone.out.last.text, 'رابعة');
    });

    test('شريحة لا ترسل لأحد: لا يُتهم أي رقم', () async {
      await fail(1);
      await fail(2);
      await fail(1);
      await add(1, 'بعد إصلاح الشريحة');
      now = now.add(gap);
      await worker().start();
      expect(phone.out.single.text, 'بعد إصلاح الشريحة');
    });
  });
}
