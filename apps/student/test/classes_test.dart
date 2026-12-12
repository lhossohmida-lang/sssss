import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/testing.dart';

import 'home_test.dart' show openParent;

/// يفعّل الأقسام (ومعها الأفواج إن [groups]) ويضع الابن نور (s1) في قسم: حصة اليوم حضرها،
/// ورسوم متأخرة دُفع جزء منها، وملاحظتان من أستاذه لم تُقرآ.
Future<AppRuntime> openWithClass(
  WidgetTester tester, {
  bool groups = true,
}) async {
  final runtime = await openParent(tester, secondChild: false);
  final db = runtime.db;
  final now = DateTime.now();
  final today = DateKey.of(now);
  final from = DateKey.of(now.subtract(const Duration(days: 40)));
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
    await db
        .into(db.classPeriods)
        .insert(
          ClassPeriodsCompanion.insert(
            id: 'p1',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            weekday: now.weekday,
            startMinutes: 600,
            endMinutes: 660,
            subjectId: 'phys',
            teacherId: 't1',
          ),
        );
    await db
        .into(db.classStudents)
        .insert(
          ClassStudentsCompanion.insert(
            id: 'cs1',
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
            id: 'cls1',
            createdAt: 1,
            updatedAt: 1,
            periodId: const Value('p1'),
            classId: 'c1',
            date: today,
            startMinutes: 600,
            endMinutes: 660,
            subjectId: 'phys',
            teacherId: 't1',
          ),
        );
    await db
        .into(db.classAttendance)
        .insert(
          ClassAttendanceCompanion.insert(
            id: 'ca1',
            createdAt: 1,
            updatedAt: 1,
            sessionId: 'cls1',
            studentId: 's1',
            status: 'present',
          ),
        );
    await db
        .into(db.classFeePeriods)
        .insert(
          ClassFeePeriodsCompanion.insert(
            id: 'f1',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            studentId: 's1',
            fromDate: from,
            toDate: today,
            amount: 3000,
            dueAmount: const Value(3000),
          ),
        );
    await db
        .into(db.classFeePayments)
        .insert(
          ClassFeePaymentsCompanion.insert(
            id: 'fp1',
            createdAt: 1,
            updatedAt: 1,
            feeId: 'f1',
            studentId: 's1',
            amount: 1000,
            receiptNumber: 'R-00007',
            paidAt: 1,
            paidBy: 'admin',
          ),
        );
    for (final (id, body) in [
      ('n1', 'أحسن في الاختبار'),
      ('n2', 'واجب ناقص'),
    ]) {
      await db
          .into(db.studentNotes)
          .insert(
            StudentNotesCompanion.insert(
              id: id,
              createdAt: now.millisecondsSinceEpoch,
              updatedAt: now.millisecondsSinceEpoch,
              studentId: 's1',
              teacherId: 't1',
              classId: const Value('c1'),
              body: body,
            ),
          );
    }
  });
  await settle(tester);
  return runtime;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

void main() {
  appTest('الرئيسية: حصص القسم اليوم وتنبيه الرسوم والملاحظات تُقرأ', (
    tester,
  ) async {
    final runtime = await openWithClass(tester);
    expect(find.text('حصص القسم اليوم'), findsOneWidget);
    expect(find.textContaining('10:00 - 11:00 · فيزياء'), findsOneWidget);
    expect(find.byKey(const Key('class-fee-late')), findsOneWidget);
    expect(find.text('2 ملاحظة جديدة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notes-entry')));
    await settle(tester);
    expect(find.text('أحسن في الاختبار'), findsOneWidget);
    expect(find.text('واجب ناقص'), findsOneWidget);
    final unread = await tester.runAsync(
      () => runtime.db
          .customSelect(
            'SELECT COUNT(*) AS c FROM student_notes WHERE read_at IS NULL',
          )
          .getSingle(),
    );
    expect(unread!.read<int>('c'), 0);
  });

  appTest('الحضور والمدفوعات: القسم والأفواج بشريحتين', (tester) async {
    await openWithClass(tester);
    await tester.tap(find.text('الحضور').last);
    await settle(tester);
    expect(find.byKey(const Key('view-groups')), findsOneWidget);
    expect(find.text('حضر 1 · غاب 0 · بعذر 0'), findsOneWidget);
    await tester.tap(find.byKey(const Key('view-groups')));
    await settle(tester);
    expect(find.text('حضر 1 · غاب 0 · بعذر 0'), findsNothing);

    await tester.tap(find.text('المدفوعات').last);
    await settle(tester);
    expect(find.text('متأخر'), findsWidgets);
    expect(find.textContaining('وصل R-00007'), findsOneWidget);
    expect(find.byKey(const Key('class-fees-owed')), findsOneWidget);
  });

  appTest('الجدول: برنامج القسم الأسبوعي', (tester) async {
    await openWithClass(tester);
    await tester.tap(find.text('الجدول').last);
    await settle(tester);
    expect(find.text('برنامج القسم الرابعة متوسط - أ'), findsOneWidget);
  });

  appTest('مدرسة خاصة فقط: الحضور للقسم مباشرة بلا شرائح', (tester) async {
    await openWithClass(tester, groups: false);
    await tester.tap(find.text('الحضور').last);
    await settle(tester);
    expect(find.byKey(const Key('view-groups')), findsNothing);
    expect(find.text('حضر 1 · غاب 0 · بعذر 0'), findsOneWidget);
  });
}
