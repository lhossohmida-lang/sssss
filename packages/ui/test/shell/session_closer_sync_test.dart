import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';

/// خادم في الذاكرة كالحقيقي: تتغير الأعمدة المرسلة وحدها، والأحدث يفوز. وقد يكون بلا إنترنت أو بطيئاً.
class _Server implements RemoteStore {
  final tables = <String, Map<String, Map<String, Object?>>>{};
  int _sequence = 0;
  bool offline = false;
  Duration delay = Duration.zero;

  /// طلب لا يعود (اتصال معلّق).
  bool hanging = false;

  Map<String, Object?>? row(String table, String id) => tables[table]?[id];

  static String _key(Map<String, Object?> row) =>
      (row['id'] ?? row['key'] ?? '${row['teacher_id']}|${row['subject_id']}')
          as String;

  Future<void> _answer() async {
    if (hanging) await Completer<void>().future;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (offline) {
      throw const RemoteException('لا يوجد اتصال', permanent: false);
    }
  }

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    bool insertOnly = false,
  }) async {
    await _answer();
    final store = tables.putIfAbsent(table, () => {});
    for (final row in rows) {
      final old = store[_key(row)];
      if (old != null &&
          (insertOnly ||
              (row['updated_at']! as int) < (old['updated_at']! as int))) {
        continue;
      }
      store[_key(row)] = {...?old, ...row, 'synced_at': ++_sequence};
    }
  }

  @override
  Future<List<Map<String, Object?>>> pull(
    String table, {
    required int afterSyncedAt,
    required int limit,
  }) async {
    await _answer();
    final rows =
        [
          for (final row
              in tables[table]?.values ?? const <Map<String, Object?>>[])
            if ((row['synced_at']! as int) > afterSyncedAt) {...row},
        ]..sort(
          (a, b) => (a['synced_at']! as int).compareTo(b['synced_at']! as int),
        );
    return rows.take(limit).toList();
  }
}

/// جهاز إدارة بقاعدته وساعته: فوج دورة بحصة واحدة أو أكثر، وتلميذ مسجَّل فيه.
class _Device {
  _Device(this.name, this.now, this.server);

  final String name;
  DateTime now;
  final _Server server;
  int _ids = 0;
  final db = AppDatabase(NativeDatabase.memory());

  late final writer = SyncWriter(
    db,
    actor: () => const Actor(userId: 'u1', userName: 'المدير'),
    clock: () => now.millisecondsSinceEpoch,
    idGenerator: () => '$name-${++_ids}',
  );
  late final cycles = CycleService(db, writer);
  late final dues = DuesService(db, writer);
  late final attendance = AttendanceService(db, writer, cycles, dues);
  late final classes = ClassAttendanceService(db, writer);
  late final payouts = PayoutService(db, writer, dues);
  late final engine = SyncEngine(
    db,
    server,
    tables: SyncProfile.forRole(UserRole.owner),
    clock: () => now.millisecondsSinceEpoch,
  );
  late final coordinator = SyncCoordinator(
    db,
    engine,
    debounce: const Duration(milliseconds: 40),
    interval: const Duration(hours: 1),
    clock: () => now.millisecondsSinceEpoch,
  );

  /// المغلِق كما يبنيه التطبيق مع منسّق المزامنة.
  SessionCloser closer({
    Duration timeout = const Duration(seconds: 30),
    Duration retryEvery = const Duration(seconds: 5),
    Duration period = const Duration(minutes: 1),
  }) => SessionCloser(
    attendance,
    classes: classes,
    period: period,
    studentEntries: SmsEventService(db, writer).studentEntriesDue,
    beforeClosing: () =>
        coordinator.waitForFullRound(timeout: timeout, retryEvery: retryEvery),
    clock: () => now,
  );

  Future<void> seed({int sessionsPerCycle = 4}) async {
    await db
        .into(db.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'sub',
            createdAt: 1,
            updatedAt: 1,
            name: 'رياضيات',
            monthlyPrice: const Value(9000),
          ),
        );
    await db
        .into(db.teachers)
        .insert(
          TeachersCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 1,
            name: 'كمال',
            phone: '0770000000',
            email: 't1@school.local',
            qrCode: 'T-t1',
          ),
        );
    await db
        .into(db.groups)
        .insert(
          GroupsCompanion.insert(
            id: 'g1',
            createdAt: 1,
            updatedAt: 1,
            number: 1,
            subjectId: 'sub',
            teacherId: 't1',
            sessionsPerCycle: Value(sessionsPerCycle),
            monthlyPrice: const Value(9000),
            payModel: Value(GroupPayModel.perHour.code),
            hourlyRate: const Value(800),
          ),
        );
    await db
        .into(db.students)
        .insert(
          StudentsCompanion.insert(
            id: 's1',
            createdAt: 1,
            updatedAt: 1,
            firstName: 'سمير',
            lastName: 'بن علي',
            parentPhone: '0550123456',
            qrCode: 'S-s1',
          ),
        );
    await db
        .into(db.groupStudents)
        .insert(
          GroupStudentsCompanion.insert(
            id: 'gs1',
            createdAt: 1,
            updatedAt: 1,
            groupId: 'g1',
            studentId: 's1',
            joinedAt: 1,
            monthlyPrice: 9000,
          ),
        );
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 'se1',
            createdAt: 1,
            updatedAt: 1,
            groupId: 'g1',
            cycleNumber: 1,
            date: '2026-11-14',
            startMinutes: 840,
            endMinutes: 930,
            sessionNumber: const Value(1),
          ),
        );
  }

  Future<SessionRow> session() =>
      (db.select(db.sessions)..where((s) => s.id.equals('se1'))).getSingle();

  Future<int> messages() async => (await db.select(db.smsQueue).get()).length;

  Future<void> close() async {
    await coordinator.stop();
    await db.close();
  }
}

Future<void> _until(FutureOr<bool> Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('لم يتحقق الشرط في الوقت المحدد');
}

void main() {
  late _Server server;
  late _Device first;
  late _Device second;

  setUp(() async {
    server = _Server();
    first = _Device('a', DateTime(2026, 11, 14, 14, 20), server);
    second = _Device('b', DateTime(2026, 11, 15, 9), server);
  });

  tearDown(() async {
    server
      ..offline = false
      ..hanging = false;
    await first.close();
    await second.close();
  });

  Map<String, Object?> mark() => server.tables['attendance']!.values.single;

  test(
    'جهاز يُفتح في الغد: المغلِق ينتظر أول جولة فيبقى الحضور والوقت كما سُجّلا',
    () async {
      await first.seed();
      await second.seed();
      await first.attendance.mark(
        sessionId: 'se1',
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      first.now = DateTime(2026, 11, 14, 16, 15);
      await first.attendance.closeDueSessions(first.now);
      await SessionTimeService(
        first.db,
        first.writer,
        first.payouts,
        clock: () => first.now,
      ).setActual('se1', start: 850, end: 970);
      await first.engine.syncOnce();
      final scannedAt = mark()['scanned_at'];
      expect(scannedAt, isNotNull);

      second.coordinator.start();
      final closer = second.closer()..start();
      addTearDown(closer.dispose);
      await _until(() async => (await second.session()).closedAt != null);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await second.coordinator.syncNow();

      final session = server.row('sessions', 'se1')!;
      expect(session['actual_start_minutes'], 850);
      expect(session['actual_end_minutes'], 970);
      expect(mark()['status'], AttendanceStatus.present.code);
      expect(mark()['scanned_at'], scannedAt);
      expect(await second.messages(), 0, reason: 'لا رسالة غياب لمن حضر');
      expect((await second.payouts.teacherAccount('g1')).earned, 1600);
    },
  );

  test(
    'أستاذ سجّل الحضور من تطبيقه: جهاز الإدارة يغلق الحصة ولا يغيّبه',
    () async {
      await first.seed();
      await second.seed();
      await first.attendance.mark(
        sessionId: 'se1',
        studentId: 's1',
        status: AttendanceStatus.present,
      );
      await first.engine.syncOnce();

      second.coordinator.start();
      final closer = second.closer()..start();
      addTearDown(closer.dispose);
      await _until(() => server.row('sessions', 'se1')?['closed_at'] != null);

      expect(mark()['status'], AttendanceStatus.present.code);
      expect(mark()['scanned_at'], isNotNull);
      expect(await second.messages(), 0);
    },
  );

  test('بطاقة مسحها هاتف آخر: هاتف الإرسال يخبر الوليّ مرة واحدة', () async {
    await first.seed();
    await second.seed();
    // هاتف الإرسال فعّل رسالة الدخول.
    second.now = DateTime(2026, 11, 14, 13);
    final sender = await DevicePreferences(second.db).deviceId();
    await second.writer.save(
      second.db.settings,
      SettingsCompanion.insert(
        key: SettingKeys.smsSenderDevice,
        value: sender,
        updatedAt: second.writer.now(),
      ),
      key: {'key': SettingKeys.smsSenderDevice},
    );
    await SmsKindPolicy(
      second.db,
      second.writer,
    ).setEnabled(SmsTemplateKeys.attendancePresent, enabled: true);
    await second.engine.syncOnce();

    await first.db.customUpdate(
      "UPDATE students SET qr_code = 'S-AAAAAAAAAA' WHERE id = 's1'",
    );
    final scanned = await first.attendance.scanCard(
      sessionId: 'se1',
      code: 'S-AAAAAAAAAA',
    );
    expect(scanned.outcome, CardScanOutcome.present);
    await first.engine.syncOnce();
    expect(await first.messages(), 0);

    second.now = DateTime(2026, 11, 14, 14, 22);
    final closer = second.closer();
    addTearDown(closer.dispose);
    second.coordinator.start();
    await closer.runOnce();
    await closer.runOnce();
    final message = await second.db.select(second.db.smsQueue).getSingle();
    expect(message.kind, SmsTemplateKeys.attendancePresent);
    expect(message.message, contains('سمير بن علي'));
    expect(message.message, contains('14:20'));
  });

  test('خلاص سُلِّم على جهاز يبقى مسلَّماً حين يُفتح جهاز آخر', () async {
    await first.seed(sessionsPerCycle: 1);
    await second.seed(sessionsPerCycle: 1);
    first.now = DateTime(2026, 11, 14, 15, 31);
    await first.attendance.closeDueSessions(first.now);
    final payout = await first.db.select(first.db.teacherPayouts).getSingle();
    await first.payouts.markPaid(payout.id, paidBy: 'u1');
    await first.engine.syncOnce();
    final handedAt = server.row('teacher_payouts', payout.id)!['paid_at'];
    expect(handedAt, isNotNull);

    second.coordinator.start();
    final closer = second.closer()..start();
    addTearDown(closer.dispose);
    await _until(() async => (await second.session()).closedAt != null);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await second.coordinator.syncNow();
    first.now = DateTime(2026, 11, 15, 9, 5);
    await first.engine.syncOnce();

    expect(server.row('teacher_payouts', payout.id)!['paid_at'], handedAt);
    final after = await first.db.select(first.db.teacherPayouts).getSingle();
    expect(after.paidAt, handedAt);
    expect((await first.payouts.teacherAccount('g1')).paid, 1200);
  });

  test('حصة القسم: من سُجّل حاضراً على جهاز آخر لا يغيّبه المغلِق', () async {
    for (final device in [first, second]) {
      final db = device.db;
      await device.seed();
      await db
          .into(db.levels)
          .insert(
            LevelsCompanion.insert(
              id: 'l1',
              createdAt: 1,
              updatedAt: 1,
              name: 'الأولى',
              stage: 'primary',
              sortOrder: 1,
            ),
          );
      await db
          .into(db.schoolClasses)
          .insert(
            SchoolClassesCompanion.insert(
              id: 'c1',
              createdAt: 1,
              updatedAt: 1,
              levelId: 'l1',
              name: 'الأول أ',
            ),
          );
      await db
          .into(db.classStudents)
          .insert(
            ClassStudentsCompanion.insert(
              id: 'cs-s1',
              createdAt: 1,
              updatedAt: 1,
              classId: 'c1',
              studentId: 's1',
              joinedAt: 1,
            ),
          );
      await db
          .into(db.classSessions)
          .insert(
            ClassSessionsCompanion.insert(
              id: 'cs1',
              createdAt: 1,
              updatedAt: 1,
              classId: 'c1',
              subjectId: 'sub',
              teacherId: 't1',
              date: '2026-11-14',
              startMinutes: 840,
              endMinutes: 900,
            ),
          );
    }
    await first.classes.mark('cs1', 's1', AttendanceStatus.present);
    await first.engine.syncOnce();

    second.coordinator.start();
    final closer = second.closer()..start();
    addTearDown(closer.dispose);
    await _until(
      () => server.row('class_sessions', 'cs1')?['closed_at'] != null,
    );
    expect(
      server.tables['class_attendance']!.values.single['status'],
      AttendanceStatus.present.code,
    );
  });

  test('بعد توقف أطول من خمس دقائق ينتظر المغلِق جولة جديدة', () async {
    await first.seed();
    await second.seed();
    second.now = DateTime(2026, 11, 14, 14);
    second.coordinator.start();
    final closer = second.closer();
    addTearDown(closer.dispose);
    expect(await closer.runOnce(), 0);

    await first.attendance.mark(
      sessionId: 'se1',
      studentId: 's1',
      status: AttendanceStatus.present,
    );
    await first.engine.syncOnce();

    // نام الجهاز ثم استيقظ في الغد: الحصة انتهت، والحضور على الخادم وحده.
    second.now = DateTime(2026, 11, 15, 9);
    expect(await closer.runOnce(), 1);
    expect(
      (await second.db.select(second.db.attendance).getSingle()).status,
      AttendanceStatus.present.code,
    );
    expect(await second.messages(), 0);
  });

  test('جولات متقاربة لا تنتظر المزامنة من جديد', () async {
    await second.seed();
    var waits = 0;
    final closer = SessionCloser(
      second.attendance,
      beforeClosing: () async => waits++,
      clock: () => second.now,
    );
    addTearDown(closer.dispose);
    await closer.runOnce();
    second.now = second.now.add(const Duration(minutes: 1));
    await closer.runOnce();
    second.now = second.now.add(const Duration(minutes: 5));
    await closer.runOnce();
    expect(waits, 1);
    second.now = second.now.add(const Duration(minutes: 6));
    await closer.runOnce();
    expect(waits, 2);
  });

  test('الخروج أثناء الانتظار: لا يُغلق شيء', () async {
    await second.seed();
    final gate = Completer<void>();
    final closer = SessionCloser(
      second.attendance,
      beforeClosing: () => gate.future,
      clock: () => second.now,
    );
    final run = closer.runOnce();
    closer.dispose();
    gate.complete();
    expect(await run, 0);
    expect((await second.session()).closedAt, isNull);
  });

  test('تعذّر الانتظار بخطأ لا يمنع الإغلاق', () async {
    await second.seed();
    final closer = SessionCloser(
      second.attendance,
      beforeClosing: () => Future<void>.error(StateError('خطأ مقصود')),
      clock: () => second.now,
    );
    addTearDown(closer.dispose);
    expect(await closer.runOnce(), 1);
  });

  test('دون إنترنت: يُغلق بعد المهلة، ويصل ما كُتب حين يعود الاتصال', () async {
    await second.seed();
    server.offline = true;
    second.coordinator.start();
    final closer = second.closer(
      timeout: const Duration(milliseconds: 400),
      retryEvery: const Duration(milliseconds: 100),
    );
    addTearDown(closer.dispose);
    final watch = Stopwatch()..start();
    expect(await closer.runOnce(), 1);
    expect(watch.elapsed, greaterThan(const Duration(milliseconds: 200)));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect((await second.session()).closedAt, isNotNull);

    server.offline = false;
    second.now = second.now.add(const Duration(minutes: 20));
    await second.coordinator.syncNow();
    expect(server.row('sessions', 'se1')!['closed_at'], isNotNull);
    expect(mark()['status'], AttendanceStatus.absent.code);
  });

  test('عاد الاتصال قبل المهلة: يُنتظر سحبه ثم يُغلق', () async {
    await first.seed();
    await second.seed();
    await first.attendance.mark(
      sessionId: 'se1',
      studentId: 's1',
      status: AttendanceStatus.present,
    );
    await first.engine.syncOnce();

    server.offline = true;
    second.coordinator.start();
    final closer = second.closer(
      timeout: const Duration(seconds: 3),
      retryEvery: const Duration(milliseconds: 100),
    );
    addTearDown(closer.dispose);
    final run = closer.runOnce();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect((await second.session()).closedAt, isNull);
    server.offline = false;
    expect(await run, 1);
    expect(
      (await second.db.select(second.db.attendance).getSingle()).status,
      AttendanceStatus.present.code,
    );
  });

  test('خادم لا يجيب: لا ينتظر المغلِق أكثر من المهلة', () async {
    await second.seed();
    server.hanging = true;
    final closer = second.closer(
      timeout: const Duration(milliseconds: 300),
      retryEvery: const Duration(milliseconds: 100),
    );
    second.coordinator.start();
    addTearDown(closer.dispose);
    expect(await closer.runOnce().timeout(const Duration(seconds: 5)), 1);
    // الطلب المعلّق لا يعود، فلا تُنتظر جولته عند الإنهاء.
    second = _Device('c', second.now, server);
  });

  test('خادم بطيء يجيب: يُنتظر تمام السحب ولو طال عن المهلة', () async {
    await first.seed();
    await second.seed();
    await first.attendance.mark(
      sessionId: 'se1',
      studentId: 's1',
      status: AttendanceStatus.present,
    );
    await first.engine.syncOnce();

    server.delay = const Duration(milliseconds: 90);
    second.coordinator.start();
    final closer = second.closer(
      timeout: const Duration(milliseconds: 300),
      retryEvery: const Duration(milliseconds: 100),
    );
    addTearDown(closer.dispose);
    final watch = Stopwatch()..start();
    expect(await closer.runOnce(), 1);
    expect(watch.elapsed, greaterThan(const Duration(milliseconds: 300)));
    server.delay = Duration.zero;
    expect(
      (await second.db.select(second.db.attendance).getSingle()).status,
      AttendanceStatus.present.code,
    );
  });

  test('المزوّد يربط المغلِق بمزامنة التطبيق', () async {
    await first.seed();
    await second.seed();
    await first.attendance.mark(
      sessionId: 'se1',
      studentId: 's1',
      status: AttendanceStatus.present,
    );
    await first.engine.syncOnce();

    final runtime = await startTestRuntime(
      database: second.db,
      accounts: const [
        TestAccount(
          id: 'u-owner',
          email: 'owner@school.local',
          password: 'owner-pass-1',
          role: UserRole.owner,
          displayName: 'المدير',
        ),
      ],
      syncFactory: (_) => second.coordinator,
    );
    await runtime.auth.signIn(
      email: 'owner@school.local',
      password: 'owner-pass-1',
    );
    final container = ProviderContainer(
      overrides: [runtimeProvider.overrideWithValue(runtime)],
    );
    final sub = container.listen(sessionCloserProvider, (_, _) {});
    await _until(() async => (await second.session()).closedAt != null);
    expect(
      (await second.db.select(second.db.attendance).getSingle()).status,
      AttendanceStatus.present.code,
    );
    sub.close();
    container.dispose();
    await runtime.auth.dispose();
  });
}
