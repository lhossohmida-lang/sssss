import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';

/// «يمكن في الأفواج والأقسام أن أضيف عدد غير محدود من تلاميذ» (طلب صاحب المشروع): ألف تلميذ في فوج
/// وألف في قسم بالخدمات التي تستعملها الشاشات، ثم الحضور، ثم المزامنة إلى جهاز ثانٍ، والأعداد مطابقة.
void main() {
  const count = 1000;
  final ids = [for (var i = 0; i < count; i++) 's$i'];

  late FakeRemote remote;
  late TestEnv a;
  late TestEnv b;

  setUp(() {
    remote = FakeRemote();
    a = TestEnv(idPrefix: 'a')
      ..time = DateTime(2026, 11, 14, 10).millisecondsSinceEpoch;
    b = TestEnv(idPrefix: 'b')..time = a.time;
  });
  tearDown(() async {
    await a.close();
    await b.close();
  });

  SyncEngine engine(TestEnv env) => SyncEngine(
    env.db,
    remote,
    tables: SyncProfile.forRole(UserRole.owner),
    clock: () => env.time,
  );

  GroupSetupService setupOf(TestEnv env) {
    final dues = DuesService(env.db, env.writer);
    final cycles = CycleService(env.db, env.writer);
    return GroupSetupService(
      env.db,
      () => throw UnimplementedError(),
      PaymentService(
        env.db,
        env.writer,
        dues,
        DeviceInfoStore(env.db, random: Random(7)),
      ),
      dues,
      cycles,
      enrolments: () => EnrolmentService(env.db, env.writer, dues, cycles),
      clock: () => DateTime.fromMillisecondsSinceEpoch(env.time),
    );
  }

  AttendanceService attendanceOf(TestEnv env) => AttendanceService(
    env.db,
    env.writer,
    CycleService(env.db, env.writer),
    DuesService(env.db, env.writer),
  );

  Future<int> rows(TestEnv env, String table, [String where = '1']) async =>
      (await env.db
              .customSelect(
                'SELECT COUNT(*) AS c FROM $table '
                'WHERE deleted_at IS NULL AND $where',
              )
              .getSingle())
          .read<int>('c');

  /// المدرسة كما تُنشأ من الشاشات (كل كتابة بالكاتب كي تُزامَن): مادة وأستاذ وسنة وقاعة صغيرة وفوج فيها.
  Future<void> school() async {
    final db = a.db;
    Future<void> save<T extends Table, R>(
      TableInfo<T, R> table,
      Insertable<R> row,
      String id,
    ) => a.writer.save(table, row, key: {'id': id});
    await save(
      db.levels,
      LevelsCompanion.insert(
        id: 'l1',
        createdAt: 1,
        updatedAt: 1,
        name: '1 متوسط',
        stage: 'middle',
        sortOrder: 1,
      ),
      'l1',
    );
    await save(
      db.subjects,
      SubjectsCompanion.insert(
        id: 'sub',
        createdAt: 1,
        updatedAt: 1,
        name: 'رياضيات',
        monthlyPrice: const Value(2000),
      ),
      'sub',
    );
    await save(
      db.teachers,
      TeachersCompanion.insert(
        id: 't1',
        createdAt: 1,
        updatedAt: 1,
        name: 'الأستاذ',
        phone: '0770000000',
        email: 't1@school.local',
        qrCode: 'T-t1',
        ratePerStudent: const Value(1000),
      ),
      't1',
    );
    // قاعة تسع ثلاثة: سعة القاعة معلومة للمدير، ولا تمنع إضافة أحد إلى فوجها.
    await save(
      db.rooms,
      RoomsCompanion.insert(
        id: 'r1',
        createdAt: 1,
        updatedAt: 1,
        name: 'القاعة الصغيرة',
        capacity: const Value(3),
      ),
      'r1',
    );
    await save(
      db.groups,
      GroupsCompanion.insert(
        id: 'g1',
        createdAt: 1,
        updatedAt: 1,
        number: 1,
        subjectId: 'sub',
        teacherId: 't1',
        roomId: const Value('r1'),
        sessionsPerCycle: const Value(8),
        monthlyPrice: const Value(2000),
      ),
      'g1',
    );
    await save(
      db.groupSlots,
      GroupSlotsCompanion.insert(
        id: 'sl1',
        createdAt: 1,
        updatedAt: 1,
        groupId: 'g1',
        weekday: 6,
        startMinutes: 600,
        endMinutes: 690,
        roomId: const Value('r1'),
      ),
      'sl1',
    );
    await a.writer.runUndoGroup(
      'تلاميذ',
      () => db.transaction(() async {
        for (var i = 0; i < count; i++) {
          await save(
            db.students,
            StudentsCompanion.insert(
              id: ids[i],
              createdAt: 1,
              updatedAt: 1,
              firstName: 'تلميذ',
              lastName: '$i'.padLeft(4, '0'),
              parentPhone: '0550123456',
              qrCode: 'S-$i',
            ),
            ids[i],
          );
        }
      }),
    );
  }

  test(
    'ألف تلميذ في فوج وألف في قسم: إضافة وحضور ومزامنة إلى جهاز ثانٍ',
    () async {
      await school();
      final db = a.db;
      final watch = Stopwatch()..start();
      void quick(String what, {int seconds = 10}) {
        // حدّ واسع يكشف التربيعي وحده، لا بطء الجهاز الذي يجري عليه الاختبار.
        expect(watch.elapsed.inSeconds, lessThan(seconds), reason: what);
        watch.reset();
      }

      // الإضافة إلى الفوج، مرة واحدة.
      await CycleService(db, a.writer).topUp('g1', fromDate: '2026-11-14');
      final setup = setupOf(a);
      final added = await setup.addExisting('g1', ids);
      expect(added.added, hasLength(count));
      expect(added.skipped, isEmpty);
      quick('إضافة ألف إلى الفوج');

      // ثم القسم بتلاميذه أنفسهم وحقوق تسجيلهم.
      final classes = ClassService(
        db,
        a.writer,
        ScheduleService(db),
        clock: () => DateTime(2026, 11, 14),
      );
      final classId = await classes.create(
        levelId: 'l1',
        name: 'أ',
        registrationFee: 500,
        monthlyFee: 3000,
      );
      final inClass = await classes.addStudents(classId, ids);
      expect(inClass.added, hasLength(count));
      expect(inClass.skipped, isEmpty);
      expect(await rows(a, 'registration_fees'), count);
      quick('إضافة ألف إلى القسم');

      // القراءة كما تقرأ الشاشات.
      expect(await setup.students('g1'), hasLength(count));
      final grids = GroupGridQueries(
        db,
        dues: DuesService(db, a.writer),
        cycles: CycleService(db, a.writer),
      );
      final grid = (await grids.load('g1'))!;
      expect(grid.students, hasLength(count));
      final attendance = attendanceOf(a);
      final sessionId = grid.sessions.first.id;
      expect(
        (await attendance.watchRoster(sessionId).first)!.students,
        hasLength(count),
      );
      expect(await classes.watchStudents(classId).first, hasLength(count));
      expect((await classes.watchOne(classId).first)!.studentCount, count);
      final report = await DuesReports(
        db,
        DuesService(db, a.writer),
      ).load(groupId: 'g1');
      expect(report.students, hasLength(count));
      quick('القراءة', seconds: 5);

      // الحضور: واحد غائب، والباقون حضروا.
      await attendance.mark(
        sessionId: sessionId,
        studentId: ids.last,
        status: AttendanceStatus.absent,
        canExcuse: true,
      );
      await attendance.markAllPresent(sessionId);
      final period = await classes.addPeriod(
        classId: classId,
        weekday: 7,
        startMinutes: 480,
        endMinutes: 540,
        subjectId: 'sub',
        teacherId: 't1',
      );
      a.time = DateTime(2026, 11, 22, 9).millisecondsSinceEpoch;
      final classAttendance = ClassAttendanceService(db, a.writer);
      final classSession = await classAttendance.sessionFor(
        period,
        '2026-11-22',
      );
      await classAttendance.markRest(classSession, AttendanceStatus.present);
      expect(await rows(a, 'attendance', "session_id = '$sessionId'"), count);
      expect(await rows(a, 'class_attendance'), count);
      quick('الحضور', seconds: 20);

      // المزامنة: كل صف يصل إلى الخادم، والطلبات بالدفعات لا طلب لكل صف.
      final waiting = await db
          .customSelect('SELECT COUNT(*) AS c FROM outbox')
          .getSingle()
          .then((row) => row.read<int>('c'));
      final push = await engine(a).pushOutbox();
      expect(push.error, isNull);
      expect(push.pushed, waiting);
      expect(await db.select(db.outbox).get(), isEmpty);
      // دفعة من مئة صف: طلب لكل جدول فيها على الأكثر تقريباً، لا مئة طلب.
      expect(remote.calls.length, lessThan(waiting ~/ 10));

      b.time = a.time;
      final pull = await engine(b).pullAll();
      expect(pull.error, isNull);
      quick('المزامنة', seconds: 60);

      // الجهاز الثاني: الأعداد نفسها في كل جدول، والشاشات نفسها.
      for (final table in [
        'students',
        'group_students',
        'class_students',
        'registration_fees',
        'attendance',
        'class_attendance',
        'student_credits',
      ]) {
        expect(await rows(b, table), await rows(a, table), reason: table);
      }
      expect(await rows(b, 'group_students', "group_id = 'g1'"), count);
      expect(await rows(b, 'class_students', "class_id = '$classId'"), count);
      final other = (await GroupGridQueries(
        b.db,
        dues: DuesService(b.db, b.writer),
        cycles: CycleService(b.db, b.writer),
      ).load('g1'))!;
      expect(
        [for (final s in other.students) s.studentId],
        [for (final s in (await grids.load('g1'))!.students) s.studentId],
      );
      final roster = (await attendanceOf(b).roster(sessionId))!;
      expect(roster.students, hasLength(count));
      expect(
        roster.students.where((s) => s.status == AttendanceStatus.present),
        hasLength(count - 1),
      );
      expect(
        roster.students
            .singleWhere((s) => s.status == AttendanceStatus.absent)
            .studentId,
        ids.last,
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('السحب بصفحات: أكثر من ألف صف لا ينقص منها صف ولا يتكرر', () async {
    for (final total in [499, 500, 501, 1000, 1001, 2350]) {
      final server = FakeRemote();
      await server.upsert('rooms', [
        for (var i = 0; i < total; i++)
          {
            'id': 'room-$i',
            'created_at': 1,
            'updated_at': 1,
            'name': 'القاعة $i',
            'capacity': 20,
          },
      ]);
      final device = TestEnv(idPrefix: 'c$total');
      final result = await SyncEngine(
        device.db,
        server,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => device.time,
      ).pullAll();
      expect(result.error, isNull);
      expect(await rows(device, 'rooms'), total);
      await device.close();
    }
  });
}
