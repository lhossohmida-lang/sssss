import 'dart:async';

import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'home_screens_test.dart' show openTeacher;

/// حصة للفوج g1 تمتد اليوم كله (فالتسجيل أثناءها دائماً)، بعدد [students] من التلاميذ فوق الاثنين المبذورين.
/// [days] يبعدها عن اليوم.
Future<void> openSession(
  WidgetTester tester,
  AppRuntime runtime, {
  int students = 4,
  int days = 0,
}) async {
  final db = runtime.db;
  final now = DateTime.now();
  await runDb(tester, () async {
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 'live',
            createdAt: 1,
            updatedAt: 1,
            groupId: 'g1',
            cycleNumber: 1,
            date: DateKey.of(DateTime(now.year, now.month, now.day + days)),
            startMinutes: 0,
            endMinutes: 1439,
          ),
        );
    for (var i = 3; i < 3 + students; i++) {
      await db
          .into(db.students)
          .insert(
            StudentsCompanion.insert(
              id: 's$i',
              createdAt: 1,
              updatedAt: 1,
              firstName: 'تلميذ',
              lastName: 'رقم $i',
              parentPhone: '0550123456',
              qrCode: 'S-s$i',
            ),
          );
      await db
          .into(db.groupStudents)
          .insert(
            GroupStudentsCompanion.insert(
              id: 'gs-s$i',
              createdAt: 1,
              updatedAt: 1,
              groupId: 'g1',
              studentId: 's$i',
              joinedAt: 1,
              monthlyPrice: 2000,
            ),
          );
    }
  });
  await openPage(tester, '/attendance/live');
}

Future<void> openPage(WidgetTester tester, String path) async {
  unawaited(
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push<void>(path),
  );
  await settle(tester);
}

/// استعلامات drift المتدفقة تصل بعد دورات من حلقة الأحداث.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

Future<Map<String, AttendanceRow>> marks(
  WidgetTester tester,
  AppRuntime runtime,
) async => {
  for (final row in await runDb(
    tester,
    () => runtime.db.select(runtime.db.attendance).get(),
  ))
    if (row.sessionId == 'live' && row.deletedAt == null) row.studentId: row,
};

Finder mark(AttendanceStatus status) =>
    find.byKey(Key('batch-mark-${status.code}'));

void main() {
  appTest('الأستاذ يسجّل فوجه بضغطة: حاضرون بوقت الدخول ثم الغائبون', (
    tester,
  ) async {
    final runtime = await openTeacher(tester);
    await openSession(tester, runtime);
    final before = DateTime.now().millisecondsSinceEpoch;
    await tester.tap(find.byKey(const Key('batch-open')));
    await settle(tester);
    expect(find.text('الدخول: الآن'), findsOneWidget);
    // «برخصة» للإدارة وحدها.
    expect(mark(AttendanceStatus.excused), findsNothing);
    await tester.tap(find.text('تحديد الكل (6)'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('batch-s6')));
    await tester.pump();
    await tester.tap(mark(AttendanceStatus.present));
    await settle(tester);
    var rows = await marks(tester, runtime);
    expect(rows, hasLength(5));
    expect(rows.values.map((r) => r.status).toSet(), {'present'});
    expect(rows.values.map((r) => r.method).toSet(), {'manual'});
    // وقت واحد للدفعة كلها.
    final entered = rows.values.map((r) => r.scannedAt).toSet().single!;
    expect(entered, greaterThanOrEqualTo(before));
    expect(find.textContaining('سُجّل 5 حاضراً، وقت الدخول'), findsOneWidget);

    await tester.tap(find.text('تحديد الكل (1)'));
    await tester.pump();
    await tester.tap(mark(AttendanceStatus.absent));
    await settle(tester);
    rows = await marks(tester, runtime);
    expect(rows['s6']!.status, 'absent');
    expect(rows['s6']!.scannedAt, isNull);
    // سُجّل الجميع: عادت الورقة بأعدادها.
    expect(find.text('ورقة الحضور'), findsOneWidget);
    expect(find.textContaining('حاضر 5 · غائب 1'), findsOneWidget);
  });

  appTest('«تراجع» يعيد الدفعة كلها، ثم تُسجَّل من جديد', (tester) async {
    final runtime = await openTeacher(tester);
    await openSession(tester, runtime);
    await tester.tap(find.byKey(const Key('batch-open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    await tester.tap(mark(AttendanceStatus.absent));
    await settle(tester);
    expect(await marks(tester, runtime), hasLength(6));
    await tester.tap(find.text('تراجع'));
    await settle(tester);
    expect(await marks(tester, runtime), isEmpty);
    expect(find.text('عاد الحضور كما كان'), findsOneWidget);
    expect(find.textContaining('بلا تسجيل 6'), findsOneWidget);

    await tester.tap(find.widgetWithText(ClayButton, 'تسجيل الكل حاضراً'));
    await settle(tester);
    final rows = await marks(tester, runtime);
    expect(rows, hasLength(6));
    expect(rows.values.map((r) => r.scannedAt).toSet().single, isNotNull);
  });

  appTest('غياب برخصة من الإدارة: ظاهر ولا يُحدَّد ولا يتغيّر', (tester) async {
    final runtime = await openTeacher(tester);
    await openSession(tester, runtime);
    await runDb(
      tester,
      () => runtime.db
          .into(runtime.db.attendance)
          .insert(
            AttendanceCompanion.insert(
              id: 'x',
              createdAt: 1,
              updatedAt: 1,
              sessionId: 'live',
              studentId: 's3',
              status: 'excused',
              method: 'manual',
            ),
          ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('batch-open')));
    await settle(tester);
    expect(find.text('غائب برخصة من الإدارة'), findsOneWidget);
    await tester.tap(find.text('تحديد الكل (5)'));
    await tester.tap(find.byKey(const Key('batch-s3')));
    await tester.pump();
    expect(find.text('المحدَّد: 5'), findsOneWidget);
    await tester.tap(mark(AttendanceStatus.present));
    await settle(tester);
    final rows = await marks(tester, runtime);
    expect(rows, hasLength(6));
    expect(rows['s3']!.status, 'excused');
  });

  appTest('مسح البطاقات بكاميرا الهاتف: يُسجَّل كل تلميذ بوقته', (
    tester,
  ) async {
    final source = FakeQrSource();
    final feedback = RecordingScanFeedback();
    final runtime = await openTeacher(
      tester,
      qrCamera: () => source,
      scanFeedback: feedback,
    );
    await openSession(tester, runtime);
    // تلميذ من فوج آخر يعرفه الجهاز.
    await runDb(
      tester,
      () => runtime.db
          .into(runtime.db.students)
          .insert(
            StudentsCompanion.insert(
              id: 'far',
              createdAt: 1,
              updatedAt: 1,
              firstName: 'بعيد',
              lastName: 'حداد',
              parentPhone: '0550123456',
              qrCode: 'S-far',
            ),
          ),
    );
    await tester.tap(find.byKey(const Key('scan-open')));
    await settle(tester);
    expect(source.started, isTrue);

    source.emit('S-s1');
    await settle(tester);
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(find.text('دخل بالمسح: 1 · الحاضرون 1 من 6'), findsOneWidget);
    source.emit('S-s2');
    await settle(tester);
    expect(find.text('دخل بالمسح: 2 · الحاضرون 2 من 6'), findsOneWidget);
    source.emit('S-far');
    await settle(tester);
    expect(find.text('بعيد حداد'), findsOneWidget);
    expect(find.text('ليس من تلاميذ هذه الحصة، ولم يُسجَّل'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    source.emit('S-s1');
    await settle(tester);
    expect(find.textContaining('مسجَّل من قبل: دخل'), findsOneWidget);
    expect(feedback.events, ['success', 'success', 'failure', 'warning']);

    final rows = await marks(tester, runtime);
    expect(rows.keys, unorderedEquals(['s1', 's2']));
    expect(rows.values.map((r) => r.method).toSet(), {'qr'});
    expect(rows.values.map((r) => r.scannedAt), everyElement(isNotNull));

    await tester.tap(find.byKey(const Key('scan-close')));
    await settle(tester);
    expect(source.disposed, isTrue);
    expect(find.textContaining('حاضر 2 · غائب 0'), findsOneWidget);
  });

  appTest('لا كاميرا، أو ليست حصة اليوم: لا زر مسح', (tester) async {
    final runtime = await openTeacher(tester);
    await openSession(tester, runtime);
    expect(find.byKey(const Key('batch-open')), findsOneWidget);
    expect(find.byKey(const Key('scan-open')), findsNothing);
  });

  appTest('حصة أمس: الدفعة بلا وقت دخول، ولا مسح', (tester) async {
    final runtime = await openTeacher(tester, qrCamera: FakeQrSource.new);
    await openSession(tester, runtime, days: -1);
    expect(find.byKey(const Key('scan-open')), findsNothing);
    await tester.tap(find.byKey(const Key('batch-open')));
    await settle(tester);
    expect(find.text('بلا وقت دخول'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    await tester.tap(mark(AttendanceStatus.present));
    await settle(tester);
    final rows = await marks(tester, runtime);
    expect(rows, hasLength(6));
    expect(rows.values.map((r) => r.scannedAt), everyElement(isNull));
  });

  appTest('حصة الغد: لا تسجيل دفعة واحدة قبل يومها', (tester) async {
    final runtime = await openTeacher(tester, qrCamera: FakeQrSource.new);
    await openSession(tester, runtime, days: 1);
    expect(find.text('ورقة الحضور'), findsOneWidget);
    expect(find.byKey(const Key('batch-open')), findsNothing);
    expect(find.byKey(const Key('scan-open')), findsNothing);
    expect(find.widgetWithText(ClayButton, 'تسجيل الكل حاضراً'), findsNothing);
  });

  for (final scale in [1.0, 1.3]) {
    appTest('ورقة الحضور على هاتف صغير وخط $scale: بلا فيض', (tester) async {
      final runtime = await openTeacher(tester, qrCamera: FakeQrSource.new);
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openSession(tester, runtime);
      await runDb(
        tester,
        () => AttendanceService(
          runtime.db,
          runtime.writer,
          CycleService(runtime.db, runtime.writer),
          DuesService(runtime.db, runtime.writer),
        ).markAllPresent('live'),
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('تلميذ رقم 6'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
