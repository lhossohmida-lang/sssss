import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'groups_screens_test.dart' hide main;

/// دورة أستاذها بـ800 دج للساعة، من حصتين السبت 14:00–15:30 (7 و14 نوفمبر)، فيها تلميذ، انتهت فأُرشفت.
/// [active] فوج آخر ما زال قائماً.
Future<(AppRuntime, GroupRow)> openWithEndedCourse(
  WidgetTester tester, {
  TestAccount account = owner,
  bool active = false,
  bool ended = true,
}) async {
  final runtime = await openGroups(tester, account: account);
  final db = runtime.db;
  final group = await runDb(tester, () async {
    final cycles = CycleService(db, runtime.writer);
    final groups = GroupService(
      db,
      runtime.writer,
      ScheduleService(db),
      cycles,
    );
    final course = await groups.create(
      subjectId: 'math',
      teacherId: 't1',
      slots: const [
        GroupSlotInput(weekday: 6, startMinutes: 840, endMinutes: 930),
      ],
      startDate: '2026-11-07',
      sessionsPerCycle: 2,
      monthlyPrice: 9000,
      payModel: GroupPayModel.perHour,
      hourlyRate: 800,
    );
    if (active) {
      await groups.create(
        subjectId: 'math',
        teacherId: 't1',
        slots: const [
          GroupSlotInput(weekday: 2, startMinutes: 600, endMinutes: 690),
        ],
        startDate: '2026-11-10',
        sessionsPerCycle: 8,
        ratePerStudent: 500,
      );
    }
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
            id: 'gs-s1',
            createdAt: 1,
            updatedAt: 1,
            groupId: course.id,
            studentId: 's1',
            joinedAt: 1,
            monthlyPrice: 9000,
          ),
        );
    if (ended) {
      final now = DateTime(2026, 11, 14, 15, 31);
      await AttendanceService(
        db,
        runtime.writer,
        cycles,
        DuesService(db, runtime.writer),
      ).closeDueSessions(now);
    }
    return (db.select(
      db.groups,
    )..where((g) => g.id.equals(course.id))).getSingle();
  });
  await tester.pumpAndSettle();
  return (runtime, group);
}

final _entry = find.byKey(const ValueKey('ended-courses'));

void main() {
  appTest('لا دورة انتهت: لا قائمة «دورات انتهت»', (tester) async {
    await openWithEndedCourse(tester, ended: false);
    expect(find.text('رياضيات'), findsOneWidget);
    expect(_entry, findsNothing);
  });

  appTest('فوج شهري مؤرشف ليس دورة انتهت', (tester) async {
    final (runtime, group) = await openWithEndedCourse(tester, ended: false);
    await runDb(tester, () async {
      final db = runtime.db;
      await (db.update(db.groups)..where((g) => g.id.equals(group.id))).write(
        GroupsCompanion(
          payModel: Value(GroupPayModel.perStudent.code),
          archivedAt: const Value(5),
        ),
      );
    });
    await tester.pumpAndSettle();
    expect(find.text('لا توجد أفواج بعد'), findsOneWidget);
    expect(_entry, findsNothing);
  });

  appTest('دورة انتهت: من القائمة إلى صفحتها، ويُسجَّل وقت آخر حصة', (
    tester,
  ) async {
    final (runtime, group) = await openWithEndedCourse(tester, active: true);
    expect(group.archivedAt, isNotNull);
    expect(_entry, findsOneWidget);
    expect(find.text('رياضيات'), findsOneWidget);
    await tester.tap(_entry);
    await tester.pumpAndSettle();
    expect(find.text('رياضيات · فوج 1'), findsOneWidget);
    expect(find.textContaining('كمال · 1 تلميذ'), findsOneWidget);
    // قائمة للرجوع إلى السجل لا لإنشاء فوج.
    expect(find.widgetWithText(ClayButton, 'إنشاء فوج'), findsNothing);

    tester.view.physicalSize = const Size(420, 2600);
    await tester.tap(find.text('رياضيات · فوج 1'));
    await tester.pumpAndSettle();
    expect(find.text('الفوج 1'), findsOneWidget);
    expect(find.textContaining('كمال'), findsWidgets);
    expect(find.byKey(const ValueKey('course-hours')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-archived')), findsOneWidget);
    // ما لم يعد ممكناً: تلاميذ جدد، وضيوف، وتغيير الجدول أو التواريخ، وحذف حضور الفوج كله.
    for (final label in [
      'تلميذ جديد',
      'إضافة تلاميذ مسجَّلين',
      'إضافة تلميذ لحصة واحدة',
      'تاريخ أول حصة',
      'تسجيل الحصص الماضية',
      'حذف حضور الفوج',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
    expect(find.byTooltip('تعديل الفوج'), findsNothing);
    expect(find.textContaining('وتاريخها لتغييره'), findsNothing);
    expect(find.textContaining('اضغط خانة تلميذ'), findsOneWidget);
    // وما بقي: دفع الأستاذ وطباعة الحضور.
    expect(find.text('دفع الأستاذ'), findsOneWidget);
    expect(find.text('طباعة الحضور'), findsOneWidget);

    final last = await runDb(
      tester,
      () async => (await (runtime.db.select(
        runtime.db.sessions,
      )..where((s) => s.date.equals('2026-11-14'))).getSingle()).id,
    );
    await tester.tap(find.byKey(ValueKey('course-hours-$last')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('session-end')));
    await tester.pumpAndSettle();
    await pick(tester, 'الساعة', '16');
    await tester.tap(find.widgetWithText(ClayButton, 'تأكيد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('session-time-save')));
    await tester.pumpAndSettle();
    final payout = await runDb(
      tester,
      () => runtime.db.select(runtime.db.teacherPayouts).getSingle(),
    );
    expect(payout.amount, 3200, reason: '1200 + 14:00–16:30 بـ2000');

    // الرجوع: القائمة ثم المواد.
    await tester.tap(find.byTooltip('رجوع').last);
    await tester.pumpAndSettle();
    expect(find.text('رياضيات · فوج 1'), findsOneWidget);
    await tester.tap(find.text('أفواج الدعم').first);
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
  });

  appTest('كل الأفواج انتهت: القائمة تبقى تحت رسالة «لا أفواج»', (
    tester,
  ) async {
    await openWithEndedCourse(tester);
    expect(find.text('لا توجد أفواج بعد'), findsOneWidget);
    await tester.tap(_entry);
    await tester.pumpAndSettle();
    expect(find.text('رياضيات · فوج 1'), findsOneWidget);
  });

  appTest('من تفصيل الخلاص يُفتح الفوج المنتهي، ويعود بمبلغه الجديد', (
    tester,
  ) async {
    final (runtime, group) = await openWithEndedCourse(tester);
    await openMoreEntry(tester, 'خلاص الأساتذة');
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    expect(find.text(Money.format(2400)), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'فتح الفوج'));
    await tester.pumpAndSettle();
    expect(find.text('الفوج 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('course-hours')), findsOneWidget);

    await runDb(tester, () async {
      final db = runtime.db;
      await PayoutService(
        db,
        runtime.writer,
        DuesService(db, runtime.writer),
      ).payTeacher(groupId: group.id, amount: 1000, receiptPrefix: 'ABC');
    });
    await tester.tap(find.byTooltip('رجوع').last);
    await tester.pumpAndSettle();
    expect(find.text('تفصيل الخلاص'), findsOneWidget);
    expect(find.text(Money.format(1400)), findsOneWidget);
  });

  appTest('من لا يرى الأفواج لا يُعرض له زر فتح الفوج', (tester) async {
    await openWithEndedCourse(
      tester,
      account: const TestAccount(
        id: 'u-payer',
        email: 'payer@school.local',
        password: 'payer-pass-1',
        role: UserRole.worker,
        entityId: 'w7',
        displayName: 'عامل الخلاص',
        permissions: '{"payouts":["view","add","edit"]}',
      ),
    );
    await openMoreEntry(tester, 'خلاص الأساتذة');
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'),
      findsOneWidget,
    );
    expect(find.widgetWithText(ClayButton, 'فتح الفوج'), findsNothing);
  });
}
