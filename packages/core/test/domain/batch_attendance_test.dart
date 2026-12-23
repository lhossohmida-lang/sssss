import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// تسجيل عدة تلاميذ دفعة واحدة ومسح بطاقاتهم من ورقة الحصة (هاتف الأستاذ).
void main() {
  late TestEnv env;
  late AttendanceService attendance;
  late CycleService cycles;
  late SessionRow session;

  // حصة السبت 2026-11-14 من 10:00 إلى 11:30، وهامش المسح 30 دقيقة.
  int at(int hour, int minute, {int day = 14}) =>
      DateTime(2026, 11, day, hour, minute).millisecondsSinceEpoch;

  /// فوج بـ[students] تلميذاً (s1، s2…) وحصتين في الدورة.
  Future<void> build(TestEnv target, int students) async {
    env = target;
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
    await env.slot(id: 'sat', weekday: 6);
    await env.slot(id: 'tue', weekday: 2);
    await env.db.transaction(() async {
      for (var i = 1; i <= students; i++) {
        await env.student(id: 's$i');
        await env.enroll(id: 'e$i', studentId: 's$i');
      }
    });
    await cycles.topUp('g1', fromDate: '2026-11-14');
    session = (await cycles.cycleSessions(
      'g1',
      1,
    )).firstWhere((s) => s.date == '2026-11-14');
    env.time = at(10, 7);
  }

  setUp(() => build(TestEnv(), 6));
  tearDown(() => env.close());

  Future<Map<String, AttendanceRow>> rows() async => {
    for (final row in await env.db.select(env.db.attendance).get())
      if (row.sessionId == session.id && row.deletedAt == null)
        row.studentId: row,
  };

  Future<BatchMarkResult> markMany(
    Iterable<String> students,
    AttendanceStatus status, {
    bool canExcuse = false,
    DateTime? enteredAt,
  }) => attendance.markMany(
    sessionId: session.id,
    studentIds: students,
    status: status,
    canExcuse: canExcuse,
    enteredAt: enteredAt,
  );

  Future<int> outbox() async =>
      (await env.db.select(env.db.outbox).get()).length;

  group('وقت الدخول', () {
    test('أثناء الحصة: الآن للجميع، والغائب بلا وقت', () async {
      final present = await markMany(['s1', 's2'], AttendanceStatus.present);
      expect(present.recorded, 2);
      expect(present.enteredAt, at(10, 7));
      final absent = await markMany(['s3'], AttendanceStatus.absent);
      expect(absent.recorded, 1);
      expect(absent.enteredAt, isNull);
      final all = await rows();
      expect(all.keys, unorderedEquals(['s1', 's2', 's3']));
      expect(all['s1']!.scannedAt, at(10, 7));
      expect(all['s2']!.scannedAt, at(10, 7));
      expect(all['s2']!.method, AttendanceMethod.manual.code);
      expect(all['s3']!.status, 'absent');
      expect(all['s3']!.scannedAt, isNull);
    });

    test('خارج وقت الحصة: بلا وقت، إلا أن يُختار', () async {
      for (final time in [at(9, 29), at(11, 31), at(10, 7, day: 17)]) {
        env.time = time;
        final result = await markMany(['s1'], AttendanceStatus.present);
        expect(result.enteredAt, isNull);
        expect((await rows())['s1']!.scannedAt, isNull);
        await attendance.clearSession(session.id);
      }
      final chosen = await markMany(
        ['s1', 's2'],
        AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 14, 10, 15),
      );
      expect(chosen.enteredAt, at(10, 15));
      expect((await rows())['s2']!.scannedAt, at(10, 15));
    });

    test('الحاضر من قبل يبقى وقته الأول، ويتغيّر بوقت مختار', () async {
      await markMany(['s1'], AttendanceStatus.present);
      env.time = at(10, 30);
      final again = await markMany(['s1', 's2'], AttendanceStatus.present);
      expect(again.recorded, 1);
      expect(again.unchanged, 1);
      expect((await rows())['s1']!.scannedAt, at(10, 7));
      expect((await rows())['s2']!.scannedAt, at(10, 30));

      await markMany(
        ['s1', 's2'],
        AttendanceStatus.present,
        enteredAt: DateTime(2026, 11, 14, 10, 1),
      );
      expect((await rows())['s1']!.scannedAt, at(10, 1));
      expect((await rows())['s2']!.scannedAt, at(10, 1));
    });

    test('حاضر بلا وقت سُجّل قبل الهامش ثم في دفعة أثناء الحصة', () async {
      env.time = at(9, 0);
      await markMany(['s1'], AttendanceStatus.present);
      expect((await rows())['s1']!.scannedAt, isNull);
      env.time = at(10, 5);
      final result = await markMany(['s1'], AttendanceStatus.present);
      expect(result.recorded, 1);
      expect((await rows())['s1']!.scannedAt, at(10, 5));
      // وبعد الحصة لا يتغيّر شيء.
      env.time = at(12, 0);
      final before = await outbox();
      final late = await markMany(['s1'], AttendanceStatus.present);
      expect(late.unchanged, 1);
      expect(await outbox(), before);
    });

    test('وقت من يوم آخر مرفوض، ولا يُكتب شيء', () async {
      await expectLater(
        markMany(
          ['s1'],
          AttendanceStatus.present,
          enteredAt: DateTime(2026, 11, 15, 10),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(await rows(), isEmpty);
    });
  });

  group('ما لا يُلمس', () {
    test('غياب برخصة من الإدارة: الأستاذ لا يغيّره', () async {
      await markMany(['s1', 's2'], AttendanceStatus.excused, canExcuse: true);
      expect(await env.db.select(env.db.studentCredits).get(), hasLength(2));
      final before = (await rows())['s1'];
      final result = await markMany([
        's1',
        's2',
        's3',
      ], AttendanceStatus.present);
      expect(result.recorded, 1);
      expect(result.excused, 2);
      expect((await rows())['s1'], before);
      final absent = await markMany(['s1'], AttendanceStatus.absent);
      expect(absent.excused, 1);
      expect((await rows())['s1'], before);
    });

    test('«غائب برخصة» دفعة واحدة للإدارة وحدها، بأرصدتها', () async {
      await expectLater(
        markMany(['s1'], AttendanceStatus.excused),
        throwsA(isA<ValidationException>()),
      );
      expect(await rows(), isEmpty);
      await markMany(['s1', 's2'], AttendanceStatus.excused, canExcuse: true);
      Future<int> credits() async =>
          (await env.db.select(env.db.studentCredits).get())
              .where((c) => c.deletedAt == null)
              .length;
      expect(await credits(), 2);
      // الإدارة تصحّحه إلى حاضر: يُلغى رصيده وحده.
      final fixed = await markMany(
        ['s1', 's3'],
        AttendanceStatus.present,
        canExcuse: true,
      );
      expect(fixed.recorded, 2);
      expect(await credits(), 1);
    });

    test('قبل يوم الحصة: الأستاذ لا يسجّل، والإدارة تسجّل', () async {
      env.time = at(18, 0, day: 13);
      await expectLater(
        markMany(['s1'], AttendanceStatus.present),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        attendance.scanCard(sessionId: session.id, code: 'S-s1'),
        throwsA(isA<ValidationException>()),
      );
      expect(await rows(), isEmpty);
      await markMany(['s1'], AttendanceStatus.present, canExcuse: true);
      expect((await rows())['s1']!.scannedAt, isNull);
    });

    test('من خرج من الفوج أو ليس منه يُتجاوز ويُسجَّل الباقون', () async {
      await env.student(id: 'other');
      await env.db.customStatement(
        "UPDATE group_students SET left_at = 5 WHERE id = 'e2'",
      );
      final result = await markMany([
        's1',
        's2',
        'other',
      ], AttendanceStatus.present);
      expect(result.recorded, 1);
      expect(result.missing, 2);
      expect((await rows()).keys, ['s1']);
    });

    test('حصة ملغاة أو مجهولة: مرفوض', () async {
      await cycles.cancelSession(session.id);
      await expectLater(
        markMany(['s1'], AttendanceStatus.present),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        attendance.markMany(
          sessionId: 'nope',
          studentIds: ['s1'],
          status: AttendanceStatus.present,
        ),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  test('ضيف الحصة يُسجَّل مع الدفعة', () async {
    await env.student(id: 'guest');
    await env.db
        .into(env.db.sessionGuests)
        .insert(
          SessionGuestsCompanion.insert(
            id: 'g-1',
            createdAt: 1,
            updatedAt: 1,
            sessionId: session.id,
            studentId: 'guest',
            price: const Value(500),
            teacherAmount: const Value(300),
            ticketCode: const Value('G-ABCDEFGHJK'),
          ),
        );
    final result = await markMany(['s1', 'guest'], AttendanceStatus.present);
    expect(result.recorded, 2);
    expect((await rows())['guest']!.scannedAt, at(10, 7));
  });

  test(
    'حصة مغلقة: الغائب تلقائياً يصير حاضراً بلا وقت، وتُلغى رسالته',
    () async {
      await SettingsService(env.db, env.writer).load();
      env.time = at(11, 30);
      await attendance.closeDueSessions(DateTime(2026, 11, 14, 11, 30));
      expect((await rows()).values.map((r) => r.status).toSet(), {'absent'});
      Future<Map<String, String>> messages() async => {
        for (final m in await env.db.select(env.db.smsQueue).get())
          if (m.kind == SmsTemplateKeys.attendanceAbsent)
            m.eventKey!.split(':').last: m.status,
      };
      expect((await messages()).values.toSet(), {'pending'});

      env.time = at(11, 40);
      final result = await markMany(['s1', 's2'], AttendanceStatus.present);
      expect(result.recorded, 2);
      expect((await rows())['s1']!.status, 'present');
      expect((await rows())['s1']!.scannedAt, isNull);
      expect((await rows())['s3']!.status, 'absent');
      final sent = await messages();
      expect(sent['s1'], 'cancelled');
      expect(sent['s2'], 'cancelled');
      expect(sent['s3'], 'pending');
    },
  );

  test('تراجع واحد عن الدفعة كلها يعيد ما كان', () async {
    await markMany(['s1'], AttendanceStatus.absent);
    final before = (await rows())['s1']!;
    await markMany(['s1', 's2', 's3', 's4'], AttendanceStatus.present);
    expect(await rows(), hasLength(4));
    final undo = UndoService(env.db, env.writer);
    final latest = (await undo.watchLatest().first)!;
    expect(latest.changeCount, 4);
    expect((await undo.undoLatest()).undone, isTrue);
    final after = await rows();
    expect(after.keys, ['s1']);
    expect(after['s1']!.status, before.status);
    expect(after['s1']!.scannedAt, isNull);

    // و«تسجيل الكل حاضراً» كذلك، ولو بعد تراجع (السجل المحذوف يعود).
    expect(await attendance.markAllPresent(session.id), 5);
    expect((await undo.watchLatest().first)!.changeCount, 5);
    expect((await undo.undoLatest()).undone, isTrue);
    expect((await rows()).keys, ['s1']);
  });

  test('فشل في وسط الدفعة: لا يُسجَّل أحد', () async {
    await env.db.customStatement(
      'CREATE TRIGGER stop_s3 BEFORE INSERT ON attendance '
      "WHEN NEW.student_id = 's3' BEGIN SELECT RAISE(ABORT, 'stop'); END",
    );
    await expectLater(
      markMany(['s1', 's2', 's3'], AttendanceStatus.present),
      throwsA(anything),
    );
    expect(await rows(), isEmpty);
    final undo = await env.db.select(env.db.undoEntries).get();
    expect(undo.where((u) => u.entity == 'attendance'), isEmpty);
  });

  test('الورقة تحمل وقت دخول الحاضر وحده', () async {
    await markMany(['s1'], AttendanceStatus.present);
    await markMany(['s2'], AttendanceStatus.absent);
    final roster = (await attendance.roster(session.id))!;
    final times = {for (final s in roster.students) s.studentId: s.enteredAt};
    expect(times['s1'], at(10, 7));
    expect(times['s2'], isNull);
    expect(times['s3'], isNull);
  });

  group('مسح البطاقات من ورقة الحصة', () {
    Future<CardScanResult> scan(String code, {bool canExcuse = false}) =>
        attendance.scanCard(
          sessionId: session.id,
          code: code,
          canExcuse: canExcuse,
        );

    test('تلميذ الحصة: حاضر بوقت الآن وبطريقة المسح', () async {
      final result = await scan(' S-s1 ');
      expect(result.outcome, CardScanOutcome.present);
      expect(result.name, 'تلميذ s1');
      expect(result.enteredAt, at(10, 7));
      final row = (await rows())['s1']!;
      expect(row.scannedAt, at(10, 7));
      expect(row.method, AttendanceMethod.qr.code);
    });

    test('مرة ثانية: مسجَّل من قبل، بوقته الأول ودون كتابة', () async {
      await scan('S-s1');
      env.time = at(10, 30);
      final before = await outbox();
      final result = await scan('S-s1');
      expect(result.outcome, CardScanOutcome.alreadyPresent);
      expect(result.enteredAt, at(10, 7));
      expect(result.timeAdded, isFalse);
      expect(await outbox(), before);
    });

    test('حاضر بلا وقت: يُكتب وقته وتبقى طريقة تسجيله', () async {
      env.time = at(9, 0);
      await markMany(['s1'], AttendanceStatus.present);
      env.time = at(10, 5);
      final result = await scan('S-s1');
      expect(result.outcome, CardScanOutcome.alreadyPresent);
      expect(result.timeAdded, isTrue);
      expect(result.enteredAt, at(10, 5));
      expect((await rows())['s1']!.method, AttendanceMethod.manual.code);
    });

    test('خارج وقت الحصة: حاضر بلا وقت', () async {
      env.time = at(12, 0);
      final result = await scan('S-s1');
      expect(result.outcome, CardScanOutcome.present);
      expect(result.enteredAt, isNull);
      expect((await rows())['s1']!.scannedAt, isNull);
    });

    test('غائب ثم مُسحت بطاقته: حاضر', () async {
      await markMany(['s1'], AttendanceStatus.absent);
      expect((await scan('S-s1')).outcome, CardScanOutcome.present);
      expect((await rows())['s1']!.status, 'present');
    });

    test('برخصة من الإدارة: لا يغيّرها الأستاذ، وتغيّرها الإدارة', () async {
      await markMany(['s1'], AttendanceStatus.excused, canExcuse: true);
      final result = await scan('S-s1');
      expect(result.outcome, CardScanOutcome.excused);
      expect(result.name, 'تلميذ s1');
      expect((await rows())['s1']!.status, 'excused');
      final admin = await scan('S-s1', canExcuse: true);
      expect(admin.outcome, CardScanOutcome.present);
      expect(
        (await env.db.select(env.db.studentCredits).get()).where(
          (c) => c.deletedAt == null,
        ),
        isEmpty,
      );
    });

    test('ليس من الحصة، أو ليست بطاقة تلميذ، أو رمز مجهول', () async {
      await env.student(id: 'other');
      final other = await scan('S-other');
      expect(other.outcome, CardScanOutcome.notInSession);
      expect(other.name, 'تلميذ other');
      expect((await scan('T-ABCDEFGHJK')).outcome, CardScanOutcome.notStudent);
      expect((await scan('W-ABCDEFGHJK')).outcome, CardScanOutcome.notStudent);
      expect((await scan('https://x.dz')).outcome, CardScanOutcome.unknown);
      expect((await scan('S-ABCDEFGHJK')).outcome, CardScanOutcome.unknown);
      expect(await rows(), isEmpty);
    });

    test('تذكرة ضيف الحصة كبطاقته، وتذكرة حصة أخرى لا', () async {
      final other = (await cycles.cycleSessions(
        'g1',
        1,
      )).firstWhere((s) => s.id != session.id);
      for (final (id, target, code) in [
        ('ga', session.id, 'G-ABCDEFGHJK'),
        ('gb', other.id, 'G-MNPQRSTUVW'),
      ]) {
        await env.student(id: 'st-$id');
        await env.db
            .into(env.db.sessionGuests)
            .insert(
              SessionGuestsCompanion.insert(
                id: id,
                createdAt: 1,
                updatedAt: 1,
                sessionId: target,
                studentId: 'st-$id',
                price: const Value(500),
                teacherAmount: const Value(300),
                ticketCode: Value(code),
              ),
            );
      }
      expect((await scan('G-ABCDEFGHJK')).outcome, CardScanOutcome.present);
      expect((await rows()).keys, ['st-ga']);
      expect(
        (await scan('G-MNPQRSTUVW')).outcome,
        CardScanOutcome.notInSession,
      );
    });
  });

  test('الورقة تتحدّث ولو سبقتها مراقبة أخرى لجداول غيرها', () async {
    // drift يتشارك البث بين مراقبتين بالنص نفسه.
    final other = env.db
        .customSelect('SELECT 1', readsFrom: {env.db.smsQueue})
        .watch()
        .listen((_) {});
    addTearDown(other.cancel);
    await pumpEventQueue();
    final counts = <int>[];
    final sub = attendance
        .watchRoster(session.id)
        .listen((r) => counts.add(r!.count(AttendanceStatus.present)));
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await markMany(['s1', 's2'], AttendanceStatus.present);
    await pumpEventQueue();
    expect(counts.last, 2);
  });

  test('500 تلميذ في أقل من ثانيتين، وما يُقرأ يُقرأ مرة للكل', () async {
    await env.close();
    final counter = _Counter();
    final big = TestEnv(
      executor: NativeDatabase.memory().interceptWith(counter),
    );
    await build(big, 500);
    final ids = [for (var i = 1; i <= 500; i++) 's$i'];

    counter.selects = 0;
    await markMany(ids.take(100), AttendanceStatus.present);
    final hundred = counter.selects;
    counter.selects = 0;
    final watch = Stopwatch()..start();
    final result = await markMany(ids.skip(100), AttendanceStatus.present);
    watch.stop();
    final rest = counter.selects;
    printOnFailure('$hundred ثم $rest قراءة، ${watch.elapsedMilliseconds} م.ث');
    expect(result.recorded, 400);
    // كتابة كل سجل تقرؤه قبلها وبعدها؛ ولا شيء غير ذلك لكل تلميذ.
    expect((rest - hundred) / 300, closeTo(2, 0.01));

    // كل الفوج مرة واحدة: تغيير 500 سجل.
    watch
      ..reset()
      ..start();
    final changed = await markMany(ids, AttendanceStatus.absent);
    watch.stop();
    // ignore: avoid_print
    print('500 تلميذ: ${watch.elapsedMilliseconds} م.ث');
    expect(changed.recorded, 500);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect((await rows()).values.map((r) => r.status).toSet(), {'absent'});
  });
}

/// يعدّ القراءات من القاعدة.
class _Counter extends QueryInterceptor {
  int selects = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return super.runSelect(executor, statement, args);
  }
}
