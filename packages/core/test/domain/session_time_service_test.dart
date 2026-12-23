import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// وقت الحصة الفعلي: تسجّله الإدارة لحصة بدأت، أو تعيدها إلى ما بُرمج.
void main() {
  late TestEnv env;
  late PayoutService payouts;
  late SessionTimeService times;

  /// السبت 2026-11-14 الساعة 16:00.
  final now = DateTime(2026, 11, 14, 16);

  Future<void> session(
    String id,
    String date, {
    int start = 840,
    int end = 930,
    String status = 'normal',
    bool closed = false,
    bool deleted = false,
  }) => env.db
      .into(env.db.sessions)
      .insert(
        SessionsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          groupId: 'g1',
          cycleNumber: 1,
          date: date,
          startMinutes: start,
          endMinutes: end,
          status: Value(status),
          closedAt: Value(closed ? 5 : null),
          deletedAt: Value(deleted ? 5 : null),
        ),
      );

  Future<SessionRow> read(String id) => (env.db.select(
    env.db.sessions,
  )..where((s) => s.id.equals(id))).getSingle();

  Matcher failsWith(String message) => throwsA(
    isA<ValidationException>().having(
      (e) => e.errors[SessionTimeService.fieldTime],
      'message',
      contains(message),
    ),
  );

  setUp(() async {
    env = TestEnv();
    payouts = PayoutService(
      env.db,
      env.writer,
      DuesService(env.db, env.writer),
    );
    times = SessionTimeService(env.db, env.writer, payouts, clock: () => now);
    await env.subject();
    await env.teacher();
    await env.group();
    await env.student();
    await session('se1', '2026-11-14', closed: true);
  });
  tearDown(() => env.close());

  test('يسجّل البداية والنهاية ولا يغيّر الموعد المبرمج', () async {
    await times.setActual('se1', start: 850, end: 970);
    final row = await read('se1');
    expect(row.actualStartMinutes, 850);
    expect(row.actualEndMinutes, 970);
    expect(row.startMinutes, 840);
    expect(row.endMinutes, 930);
    expect(row.closedAt, 5);

    // يصل إلى الخادم وبقية الأجهزة، ويُكتب في سجل العمليات.
    final sent = await (env.db.select(
      env.db.outbox,
    )..where((o) => o.targetTable.equals('sessions'))).getSingle();
    final payload = jsonDecode(sent.payload) as Map<String, Object?>;
    expect(payload['actual_start_minutes'], 850);
    expect(payload['actual_end_minutes'], 970);
    final log = await env.db.select(env.db.auditLog).get();
    expect(log.single.entity, 'sessions');
  });

  test('فارغان معاً: ترجع الحصة كما بُرمجت', () async {
    await times.setActual('se1', start: 850, end: 970);
    await times.setActual('se1', start: null, end: null);
    final row = await read('se1');
    expect(row.actualStartMinutes, isNull);
    expect(row.actualEndMinutes, isNull);
  });

  test('الوقت نفسه لا يُكتب مرتين', () async {
    await times.setActual('se1', start: 850, end: 970);
    final before = (await read('se1')).updatedAt;
    env.time += 1000;
    await times.setActual('se1', start: 850, end: 970);
    expect((await read('se1')).updatedAt, before);
  });

  test('الوقتان معاً، والنهاية بعد البداية، وفي يوم واحد', () async {
    await expectLater(
      times.setActual('se1', start: 850, end: null),
      failsWith('وقت البداية ووقت النهاية معاً'),
    );
    await expectLater(
      times.setActual('se1', start: null, end: 970),
      failsWith('وقت البداية ووقت النهاية معاً'),
    );
    await expectLater(
      times.setActual('se1', start: 970, end: 970),
      failsWith('بعد وقت البداية'),
    );
    await expectLater(
      times.setActual('se1', start: 970, end: 850),
      failsWith('بعد وقت البداية'),
    );
    await expectLater(
      times.setActual('se1', start: -1, end: 850),
      failsWith('وقت غير صالح'),
    );
    await expectLater(
      times.setActual('se1', start: 850, end: 1441),
      failsWith('وقت غير صالح'),
    );
    expect((await read('se1')).actualStartMinutes, isNull);

    // حدّا اليوم مقبولان.
    await times.setActual('se1', start: 0, end: 1440);
    expect((await read('se1')).actualEndMinutes, 1440);
  });

  test('لا وقت لحصة ملغاة أو محذوفة أو غير موجودة', () async {
    await session('se2', '2026-11-07', status: 'cancelled');
    await session('se3', '2026-11-08', deleted: true);
    await expectLater(
      times.setActual('se2', start: 850, end: 970),
      failsWith('الحصة ملغاة'),
    );
    await expectLater(
      times.setActual('se3', start: 850, end: 970),
      failsWith('الحصة غير موجودة'),
    );
    await expectLater(
      times.setActual('لا', start: 850, end: 970),
      failsWith('الحصة غير موجودة'),
    );
  });

  test('حصة لم تبدأ بعد لا وقت لها، والجارية تُسجَّل', () async {
    await session('later', '2026-11-14', start: 1000, end: 1090);
    await session('tomorrow', '2026-11-15', start: 600, end: 690);
    await session('running', '2026-11-14', start: 930, end: 1020);
    await expectLater(
      times.setActual('later', start: 1000, end: 1090),
      failsWith('لم تبدأ'),
    );
    await expectLater(
      times.setActual('tomorrow', start: 600, end: 690),
      failsWith('لم تبدأ'),
    );
    await times.setActual('running', start: 940, end: 1020);
    expect((await read('running')).actualStartMinutes, 940);
  });

  test('حصة بُكِّر بها وسُجّل حضورها تُعدّ منعقدة', () async {
    await session('early', '2026-11-15', start: 600, end: 690);
    await env.db
        .into(env.db.attendance)
        .insert(
          AttendanceCompanion.insert(
            id: 'a1',
            createdAt: 1,
            updatedAt: 1,
            sessionId: 'early',
            studentId: 's1',
            status: 'present',
            method: 'manual',
          ),
        );
    await times.setActual('early', start: 540, end: 630);
    expect((await read('early')).actualStartMinutes, 540);
  });

  test('التراجع يعيد الوقت السابق', () async {
    await times.setActual('se1', start: 850, end: 970);
    await times.setActual('se1', start: 840, end: 900);
    final last =
        await (env.db.select(env.db.undoEntries)
              ..orderBy([(u) => OrderingTerm.desc(u.seq)])
              ..limit(1))
            .getSingle();
    expect(last.label, 'وقت حصة');
    final result = await env.writer.undoOperation(last.operationId);
    expect(result.status, UndoWriteStatus.undone);
    final row = await read('se1');
    expect(row.actualStartMinutes, 850);
    expect(row.actualEndMinutes, 970);
  });

  group('ساعات فوج الدورة', () {
    setUp(() async {
      await (env.db.update(
        env.db.groups,
      )..where((g) => g.id.equals('g1'))).write(
        const GroupsCompanion(
          payModel: Value('perHour'),
          hourlyRate: Value(800),
        ),
      );
    });

    test('كل حصة بدأت بوقتها ومبلغها، والمجموع هو حق الأستاذ نفسه', () async {
      await session('se0', '2026-11-07', closed: true);
      await session('off', '2026-11-08', status: 'cancelled');
      await session('running', '2026-11-14', start: 935, end: 1020);
      await session('next', '2026-11-21');
      await times.setActual('se1', start: 850, end: 970);

      final hours = await times.courseHours('g1');
      expect(hours.hourlyRate, 800);
      expect(
        [for (final s in hours.sessions) s.sessionId],
        ['se0', 'se1', 'running'],
      );
      final [first, second, running] = hours.sessions;
      expect((first.start, first.end, first.minutes), (840, 930, 90));
      expect(first.recorded, isFalse);
      expect(first.amount, 1200);
      expect((second.start, second.end, second.minutes), (850, 970, 120));
      expect((second.programmedStart, second.programmedEnd), (840, 930));
      expect(second.recorded, isTrue);
      expect(second.amount, 1600);
      // جارية بلا حضور ولا وقت: تظهر ليُسجَّل وقتها، ولا تُحسب بعد.
      expect(running.counted, isFalse);
      expect(running.amount, 0);

      expect(hours.minutes, 210);
      expect(hours.amount, 2800);
      expect(hours.roundedPerSession, isFalse);
      expect((await payouts.compute('g1', 1)).earned, hours.amount);
      expect((await payouts.teacherAccount('g1')).earned, hours.amount);

      await times.setActual('running', start: 935, end: 1020);
      expect((await times.courseHours('g1')).sessions.last.counted, isTrue);
    });

    test('يقول إن المجموع يختلف عن الساعات × السعر بسبب التقريب', () async {
      await session('se0', '2026-11-07', closed: true);
      await times.setActual('se0', start: 600, end: 700); // 1333.3 ← 1330
      await times.setActual('se1', start: 600, end: 700);
      final hours = await times.courseHours('g1');
      expect(hours.amount, 2660);
      expect(hours.roundedPerSession, isTrue);
    });

    test('فوج بالساعة له أكثر من دورة: تُجمع حصصه كلها', () async {
      await (env.db.update(env.db.groups)..where((g) => g.id.equals('g1')))
          .write(const GroupsCompanion(currentCycleNumber: Value(2)));
      await session('c2', '2026-11-13', closed: true);
      await (env.db.update(env.db.sessions)..where((s) => s.id.equals('c2')))
          .write(const SessionsCompanion(cycleNumber: Value(2)));
      final hours = await times.courseHours('g1');
      expect([for (final s in hours.sessions) s.sessionId], ['c2', 'se1']);
      expect(hours.amount, 2400);
      expect((await payouts.teacherAccount('g1')).earned, 2400);
    });
  });
}
