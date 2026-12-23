import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'groups_screens_test.dart' hide main;

const payoutsViewer = TestAccount(
  id: 'u-yviewer',
  email: 'yviewer@school.local',
  password: 'yviewer-pass-1',
  role: UserRole.worker,
  entityId: 'w5',
  displayName: 'عامل عرض',
  permissions: '{"payouts":["view"]}',
);

/// يسلّم الخلاصات (تعديل) ولا يضيف دفعة.
const payoutsEditor = TestAccount(
  id: 'u-yeditor',
  email: 'yeditor@school.local',
  password: 'yeditor-pass-1',
  role: UserRole.worker,
  entityId: 'w6',
  displayName: 'عامل تسليم',
  permissions: '{"payouts":["view","edit"]}',
);

/// يفتح «خلاص الأساتذة»؛ [withCycle] يكمل دورة من حصتين حضرها التلميذان
/// ودفع أحدهما فقط (نصيب الأستاذ 1000 للتلميذ الكامل). [paidBefore] ما دُفع له بزر «دفع الأستاذ».
Future<AppRuntime> openPayouts(
  WidgetTester tester, {
  bool withCycle = true,
  int paidBefore = 0,
  TestAccount account = owner,
}) async {
  final runtime = await openGroups(tester, account: account);
  if (withCycle) {
    final db = runtime.db;
    await runDb(tester, () async {
      final cycles = CycleService(db, runtime.writer);
      final dues = DuesService(db, runtime.writer);
      await GroupService(
        db,
        runtime.writer,
        ScheduleService(db),
        cycles,
      ).create(
        subjectId: 'math',
        teacherId: 't1',
        slots: const [
          GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690),
        ],
        startDate: '2026-11-07',
        sessionsPerCycle: 2,
        ratePerStudent: 1000,
      );
      final group = (await db.select(db.groups).get()).single;
      for (final (id, first) in [('s1', 'سمير'), ('s2', 'نور')]) {
        await db
            .into(db.students)
            .insert(
              StudentsCompanion.insert(
                id: id,
                createdAt: 1,
                updatedAt: 1,
                firstName: first,
                lastName: 'بن علي',
                parentPhone: '0550123456',
                qrCode: 'S-$id',
              ),
            );
        await db
            .into(db.groupStudents)
            .insert(
              GroupStudentsCompanion.insert(
                id: 'gs-$id',
                createdAt: 1,
                updatedAt: 1,
                groupId: group.id,
                studentId: id,
                joinedAt: 1,
                monthlyPrice: 2000,
              ),
            );
      }
      final attendance = AttendanceService(db, runtime.writer, cycles, dues);
      for (final s in await cycles.cycleSessions(group.id, 1)) {
        await attendance.markAllPresent(s.id);
      }
      await PaymentService(
        db,
        runtime.writer,
        dues,
        DeviceInfoStore(db),
      ).record(
        studentId: 's1',
        type: PaymentType.month,
        groupId: group.id,
        cycleNumber: 1,
        amount: 2000,
      );
      await attendance.closeDueSessions(DateTime(2026, 12, 1));
      if (paidBefore > 0) {
        await PayoutService(db, runtime.writer, dues).payTeacher(
          groupId: group.id,
          amount: paidBefore,
          receiptPrefix: 'ABC',
        );
      }
    });
  }
  await openMoreEntry(tester, 'خلاص الأساتذة');
  return runtime;
}

void main() {
  appTest('لا خلاصات: رسالة فارغة', (tester) async {
    await openPayouts(tester, withCycle: false);
    expect(find.text('لا خلاص ينتظر التسليم'), findsOneWidget);
  });

  appTest('اكتمال الدورة: خلاص غير مسلَّم بملخصه والمعلّق', (tester) async {
    await openPayouts(tester);
    expect(find.text('يُسلَّم للأساتذة ${Money.format(1000)}'), findsOneWidget);
    expect(
      find.text('سُلِّم ${Money.format(0)} · معلّق ${Money.format(1000)}'),
      findsOneWidget,
    );
    expect(find.text('كمال'), findsWidgets);
    expect(find.textContaining('رياضيات · الفوج 1 · الدورة 1'), findsOneWidget);
    expect(find.textContaining('اكتمال الدورة'), findsOneWidget);
    // الشارة وشريحة التصفية.
    expect(find.text('غير مسلَّم'), findsNWidgets(2));
    expect(find.text(Money.format(1000)), findsWidgets);
  });

  appTest('مرشّح الحالة', (tester) async {
    await openPayouts(tester);
    await tester.tap(find.widgetWithText(ClayChip, 'مسلَّم'));
    await tester.pumpAndSettle();
    expect(find.text('لا خلاصات'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayChip, 'الكل'));
    await tester.pumpAndSettle();
    expect(find.textContaining('اكتمال الدورة'), findsOneWidget);
  });

  appTest('الحصر بأستاذ آخر يُفرغ القائمة', (tester) async {
    await openPayouts(tester);
    await pick(tester, 'الأستاذ', 'ياسين');
    expect(find.text('لا خلاص ينتظر التسليم'), findsOneWidget);
  });

  appTest('التفصيل: نصيب كل تلميذ والمعلّق ثم تسليم المبلغ', (tester) async {
    final runtime = await openPayouts(tester);
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    expect(find.text('تفصيل الخلاص'), findsOneWidget);
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(find.text('نور بن علي'), findsOneWidget);
    expect(find.text('حضر 2 · غطّى دفعه 2 حصة'), findsOneWidget);
    expect(find.text('حضر 2 · غطّى دفعه 0 حصة'), findsOneWidget);
    expect(
      find.text('معلّق حتى يدفع التلاميذ: ${Money.format(1000)}'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم'));
    await tester.pumpAndSettle();

    expect(find.text('مسلَّم'), findsOneWidget);
    expect(
      find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'),
      findsNothing,
    );
    final rows = await runDb(
      tester,
      () => runtime.db.select(runtime.db.teacherPayouts).get(),
    );
    expect(rows.single.paidAt, isNotNull);
    expect(rows.single.paidBy, 'u-owner');
  });

  appTest('دُفع جزء من قبل: تُعرض الشاشة ويُسلَّم الباقي وحده', (tester) async {
    final runtime = await openPayouts(tester, paidBefore: 400);
    expect(find.text('يُسلَّم للأساتذة ${Money.format(600)}'), findsOneWidget);
    final part = 'دُفع منه ${Money.format(400)} من ${Money.format(1000)}';
    expect(find.textContaining(part), findsOneWidget);
    expect(find.text(Money.format(600)), findsOneWidget);

    await tester.tap(find.textContaining(part));
    await tester.pumpAndSettle();
    expect(find.text('الباقي للتسليم. $part'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('تأكيد تسليم ${Money.format(600)} إلى كمال'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم'));
    await tester.pumpAndSettle();
    expect(find.text('مسلَّم'), findsOneWidget);

    final (payments, payout) = await runDb(tester, () async {
      final db = runtime.db;
      return (
        await db.select(db.teacherPayments).get(),
        await db.select(db.teacherPayouts).getSingle(),
      );
    });
    expect([for (final p in payments) p.amount]..sort(), [400, 600]);
    expect(payout.paidAt, isNotNull);
  });

  appTest('دُفع جزء ولا يملك «إضافة»: رسالة بدل زر التسليم', (tester) async {
    await openPayouts(tester, paidBefore: 400, account: payoutsEditor);
    await tester.tap(find.textContaining('دُفع منه'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'),
      findsNothing,
    );
    expect(find.text(PayoutService.partlySettledNeedsAdd), findsOneWidget);
  });

  appTest('يملك «تعديل» وحده وخلاص لم يُدفع منه شيء: يُسلَّم كما كان', (
    tester,
  ) async {
    final runtime = await openPayouts(tester, account: payoutsEditor);
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم'));
    await tester.pumpAndSettle();
    expect(find.text('مسلَّم'), findsOneWidget);
    expect(
      await runDb(
        tester,
        () => runtime.db.select(runtime.db.teacherPayments).get(),
      ),
      isEmpty,
    );
  });

  appTest('تغيّر الباقي بعد فتح التفصيل: رسالة ولا يُسلَّم شيء', (
    tester,
  ) async {
    final runtime = await openPayouts(tester);
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    await runDb(tester, () async {
      final db = runtime.db;
      final group = (await db.select(db.groups).get()).single;
      await PayoutService(
        db,
        runtime.writer,
        DuesService(db, runtime.writer),
      ).payTeacher(groupId: group.id, amount: 400, receiptPrefix: 'ABC');
    });
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تسليم'));
    await tester.pumpAndSettle();
    expect(find.textContaining('تغيّر الباقي للأستاذ'), findsOneWidget);
    expect(find.textContaining('الباقي للتسليم'), findsOneWidget);
    final payout = await runDb(
      tester,
      () => runtime.db.select(runtime.db.teacherPayouts).getSingle(),
    );
    expect(payout.paidAt, isNull);
  });

  appTest('تسديد المتأخر يُظهر إفراجاً جديداً غير مسلَّم', (tester) async {
    final runtime = await openPayouts(tester);
    await runDb(tester, () async {
      final db = runtime.db;
      final group = (await db.select(db.groups).get()).single;
      await PaymentService(
        db,
        runtime.writer,
        DuesService(db, runtime.writer),
        DeviceInfoStore(db),
      ).record(
        studentId: 's2',
        type: PaymentType.month,
        groupId: group.id,
        cycleNumber: 1,
        amount: 2000,
      );
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('إفراج عن نصيب معلّق'), findsOneWidget);
    expect(find.text('يُسلَّم للأساتذة ${Money.format(2000)}'), findsOneWidget);
  });

  appTest('صلاحية العرض فقط: لا زر تسليم', (tester) async {
    await openPayouts(tester, account: payoutsViewer);
    await tester.tap(find.textContaining('اكتمال الدورة'));
    await tester.pumpAndSettle();
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(
      find.widgetWithText(ClayButton, 'تسليم المبلغ للأستاذ'),
      findsNothing,
    );
  });
}
