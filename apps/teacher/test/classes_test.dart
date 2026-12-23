import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'home_screens_test.dart' show openTeacher;

/// يفعّل الأقسام (ومعها الأفواج إن [groups]) ويبذر قسماً للأستاذ t1 فيه حصة اليوم
/// (10:00–11:00) وحصة لأستاذ آخر، وتلميذين.
Future<AppRuntime> openWithClass(
  WidgetTester tester, {
  bool groups = true,
  QrCodeSource Function()? qrCamera,
}) async {
  final runtime = await openTeacher(tester, qrCamera: qrCamera);
  final db = runtime.db;
  await runDb(tester, () async {
    final settings = SettingsService(db, runtime.writer);
    await settings.save(
      (await settings.load()).copyWith(
        privateClassesEnabled: true,
        supportGroupsEnabled: groups,
        featuresChosen: true,
      ),
    );
    await db
        .into(db.levels)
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
    await db
        .into(db.schoolClasses)
        .insert(
          SchoolClassesCompanion.insert(
            id: 'c1',
            createdAt: 1,
            updatedAt: 1,
            levelId: 'l1',
            name: 'أ',
          ),
        );
    final weekday = DateTime.now().weekday;
    for (final (id, teacher, start) in [('p1', 't1', 600), ('p2', 't2', 480)]) {
      await db
          .into(db.classPeriods)
          .insert(
            ClassPeriodsCompanion.insert(
              id: id,
              createdAt: 1,
              updatedAt: 1,
              classId: 'c1',
              weekday: weekday,
              startMinutes: start,
              endMinutes: start + 60,
              subjectId: 'math',
              teacherId: teacher,
            ),
          );
    }
    for (final id in ['s1', 's2']) {
      await db
          .into(db.classStudents)
          .insert(
            ClassStudentsCompanion.insert(
              id: 'cs-$id',
              createdAt: 1,
              updatedAt: 1,
              classId: 'c1',
              studentId: id,
              joinedAt: 1,
            ),
          );
    }
  });
  await tester.pumpAndSettle();
  return runtime;
}

void main() {
  appTest('النوعان معاً: «أفواج الدعم» في الشريط وحصة القسم في حصص اليوم', (
    tester,
  ) async {
    await openWithClass(tester);
    expect(find.text('أفواج الدعم'), findsWidgets);
    expect(find.text('أفواجي'), findsNothing);
    expect(find.text('القسم 1 متوسط - أ · رياضيات'), findsOneWidget);
    // حصة الأستاذ الآخر في القسم لا تظهر.
    expect(find.textContaining('09:00'), findsNothing);
    expect(find.textContaining('10:00 - 11:00'), findsOneWidget);
    // «أقسامي» مدخل في الرئيسية.
    await tester.tap(find.byKey(const Key('my-classes')));
    await tester.pumpAndSettle();
    expect(find.text('1 متوسط - أ'), findsOneWidget);
    await tester.tap(find.text('1 متوسط - أ'));
    await tester.pumpAndSettle();
    expect(find.text('حصصي في القسم'), findsOneWidget);
    expect(find.text('سمير بن علي'), findsOneWidget);
  });

  appTest('ورقة حضور القسم: التسجيل وملاحظة لولي الأمر', (tester) async {
    final runtime = await openWithClass(tester);
    await tester.tap(find.text('القسم 1 متوسط - أ · رياضيات'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    expect(find.text('سمير بن علي'), findsOneWidget);
    await tester.tap(find.byKey(const Key('class-mark-s1-present')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('class-mark-rest')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    final marks = await tester.runAsync(
      () => runtime.db.select(runtime.db.classAttendance).get(),
    );
    expect(marks!.map((m) => (m.studentId, m.status)), {
      ('s1', 'present'),
      ('s2', 'present'),
    });

    await tester.tap(find.byKey(const Key('note-s2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-kind-behavior')));
    await tester.enterText(
      find.byKey(const Key('note-body')),
      'كان مشاركاً اليوم',
    );
    await tester.tap(find.byKey(const Key('note-send')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    final notes = await tester.runAsync(
      () => runtime.db.select(runtime.db.studentNotes).get(),
    );
    expect(notes!.single.studentId, 's2');
    expect(notes.single.kind, 'behavior');
    expect(notes.single.classId, 'c1');
  });

  appTest('القسم: تسجيل عدة تلاميذ دفعة واحدة، ومسح بطاقاتهم', (tester) async {
    final source = FakeQrSource();
    final runtime = await openWithClass(tester, qrCamera: () => source);
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      }
    }

    Future<Map<String, (String, String)>> marks() async => {
      for (final m in (await tester.runAsync(
        () => runtime.db.select(runtime.db.classAttendance).get(),
      ))!)
        if (m.deletedAt == null) m.studentId: (m.status, m.method),
    };

    await tester.tap(find.text('القسم 1 متوسط - أ · رياضيات'));
    await settle();
    await tester.tap(find.byKey(const Key('batch-open')));
    await settle();
    // حضور الأقسام بلا وقت دخول.
    expect(find.byKey(const Key('batch-time')), findsNothing);
    await tester.tap(find.text('تحديد الكل (2)'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('batch-mark-absent')));
    await settle();
    expect(await marks(), {
      's1': ('absent', 'manual'),
      's2': ('absent', 'manual'),
    });
    expect(find.byKey(const Key('class-mark-s1-present')), findsOneWidget);

    await tester.tap(find.byKey(const Key('scan-open')));
    await settle();
    source.emit('S-s1');
    await settle();
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(find.text('دخل بالمسح: 1 · الحاضرون 1 من 2'), findsOneWidget);
    expect((await marks())['s1'], ('present', 'qr'));
    await tester.tap(find.byKey(const Key('scan-close')));
    await settle();
    expect(source.disposed, isTrue);

    // أسبوع مضى: لا مسح بالكاميرا.
    await tester.tap(find.byTooltip('الأسبوع السابق'));
    await settle();
    expect(find.byKey(const Key('batch-open')), findsOneWidget);
    expect(find.byKey(const Key('scan-open')), findsNothing);
  });

  appTest('ملاحظة من ورقة حضور الفوج', (tester) async {
    final runtime = await openTeacher(tester);
    unawaited(
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .push<void>('/attendance/se1'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-s1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('note-body')), 'واجب ناقص');
    await tester.tap(find.byKey(const Key('note-send')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    final notes = await tester.runAsync(
      () => runtime.db.select(runtime.db.studentNotes).get(),
    );
    expect(notes!.single.groupId, 'g1');
  });

  appTest('مدرسة خاصة فقط: «أقسامي» في الشريط وخلاصي للأقسام', (tester) async {
    await openWithClass(tester, groups: false);
    expect(find.text('أقسامي'), findsWidgets);
    expect(find.text('أفواجي'), findsNothing);
    expect(find.text('أفواج الدعم'), findsNothing);
    expect(find.text('طلباتي'), findsNothing);
    await tester.tap(find.text('خلاصي').last);
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    expect(find.text('الباقي لي من الأقسام'), findsOneWidget);
    expect(find.byKey(const Key('payout-groups')), findsNothing);
  });

  appTest('النوعان معاً: خلاصي بين الأفواج والأقسام', (tester) async {
    await openWithClass(tester);
    await tester.tap(find.text('خلاصي').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('payout-classes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('payout-classes')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    expect(find.text('الباقي لي من الأقسام'), findsOneWidget);
  });
}
