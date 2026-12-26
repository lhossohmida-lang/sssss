import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'catalog_screens_test.dart' show openSection, owner;

const expenseCreator = TestAccount(
  id: 'u-expense-creator',
  email: 'expense@school.local',
  password: 'expense-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل مصاريف',
  permissions: '{"expenses":["add"]}',
);

void main() {
  appTest('قائمة المصاريف فارغة والمجاميع صفر', (tester) async {
    await openSection(tester, owner, 'المصاريف');

    expect(find.text('لا مصاريف في هذا الشهر'), findsOneWidget);
    expect(find.textContaining('مجموع سنة'), findsOneWidget);
    expect(find.textContaining(Money.format(0)), findsNWidgets(2));
    expect(find.widgetWithText(FilledButton, 'إضافة مصروف'), findsOneWidget);
  });

  appTest('إضافة النوع والمصروف يحدّث القائمة والمجاميع', (tester) async {
    final runtime = await openSection(tester, owner, 'المصاريف');
    await tester.tap(find.widgetWithText(FilledButton, 'إضافة مصروف'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('إضافة نوع جديد'));
    await tester.pumpAndSettle();
    final nameDialog = find.byType(AlertDialog).last;
    await tester.enterText(
      find.descendant(of: nameDialog, matching: find.byType(TextField)),
      'صيانة',
    );
    await tester.tap(
      find.descendant(
        of: nameDialog,
        matching: find.widgetWithText(FilledButton, 'حفظ'),
      ),
    );
    await tester.pumpAndSettle();

    final expenseDialog = find.byType(AlertDialog).last;
    await tester.enterText(
      find
          .descendant(of: expenseDialog, matching: find.byType(TextField))
          .at(0),
      '1650',
    );
    await tester.enterText(
      find
          .descendant(of: expenseDialog, matching: find.byType(TextField))
          .at(1),
      'إصلاح المصباح',
    );
    await tester.tap(
      find.descendant(
        of: expenseDialog,
        matching: find.widgetWithText(FilledButton, 'حفظ'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('صيانة'), findsOneWidget);
    expect(find.textContaining('إصلاح المصباح'), findsOneWidget);
    expect(find.text(Money.format(1650)), findsOneWidget);
    expect(find.text('سُجّل المصروف'), findsOneWidget);

    final rows = await runDb(
      tester,
      () => runtime.db.select(runtime.db.expenses).get(),
    );
    expect(rows, hasLength(1));
    expect(rows.single.amount, 1650);
    expect(rows.single.note, 'إصلاح المصباح');
    expect(rows.single.createdBy, 'u-owner');
  });

  appTest('حذف مصروف: لا يُحذف إلا بكلمة السر', (tester) async {
    final runtime = await openSection(tester, owner, 'المصاريف');
    Future<int> live() async => (await runDb(
      tester,
      () => runtime.db.select(runtime.db.expenses).get(),
    )).where((e) => e.deletedAt == null).length;
    await runDb(tester, () async {
      final service = ExpenseService(runtime.db, runtime.writer);
      await service.addExpense(
        categoryId: await service.addCategory('صيانة'),
        amount: 4200,
        date: DateKey.of(DateTime.now()),
      );
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إجراءات المصروف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف'));
    await tester.pumpAndSettle();
    expect(find.text('حذف المصروف؟'), findsOneWidget);
    await confirmPassword(tester, '');
    expect(find.text('أدخل كلمة السر الحالية'), findsOneWidget);
    await confirmPassword(tester, 'خطأ');
    expect(find.text('كلمة السر الحالية غير صحيحة'), findsOneWidget);
    expect(await live(), 1);
    await confirmPassword(tester, owner.password);
    expect(find.text('حُذف المصروف'), findsOneWidget);
    expect(await live(), 0);
  });

  appTest('صلاحية الإضافة وحدها لا تكشف السجل أو مجموع المصاريف', (
    tester,
  ) async {
    final runtime = await openSection(tester, expenseCreator, 'المصاريف');
    await runDb(tester, () async {
      final service = ExpenseService(runtime.db, runtime.writer);
      final category = await service.addCategory('صيانة');
      await service.addExpense(
        categoryId: category,
        amount: 4200,
        date: DateKey.of(DateTime.now()),
      );
    });
    await tester.pumpAndSettle();

    expect(find.text('سجل المصاريف مخفي'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'إضافة مصروف'), findsOneWidget);
    expect(find.textContaining('مجموع سنة'), findsNothing);
    expect(find.text(Money.format(4200)), findsNothing);
    expect(find.text('صيانة'), findsNothing);
  });

  appTest('نوع أجور العمال يظهر في السجل ولا يظهر كنوع عام', (tester) async {
    final runtime = await openSection(tester, owner, 'المصاريف');
    final today = DateTime.now();
    final date = DateKey.of(today);
    await runDb(tester, () async {
      await runtime.db
          .into(runtime.db.workers)
          .insert(
            WorkersCompanion.insert(
              id: 'w1',
              createdAt: 1,
              updatedAt: 1,
              name: 'سمير',
              phone: '0660000000',
              email: '0660000000@school.local',
              qrCode: 'W-AAAAAAAAAA',
              fullDayWage: const Value(1000),
            ),
          );
      await runtime.db
          .into(runtime.db.workerAttendance)
          .insert(
            WorkerAttendanceCompanion.insert(
              id: StableId.workerAttendance('w1', date),
              createdAt: 1,
              updatedAt: 1,
              workerId: 'w1',
              date: date,
              // دخل الساعة 8 وخرج الساعة 17: أكثر من ثماني ساعات فيُحسب يوماً كاملاً.
              checkIn: Value(
                DateTime(
                  today.year,
                  today.month,
                  today.day,
                  8,
                ).toUtc().millisecondsSinceEpoch,
              ),
              checkOut: Value(
                DateTime(
                  today.year,
                  today.month,
                  today.day,
                  17,
                ).toUtc().millisecondsSinceEpoch,
              ),
              lateMinutes: const Value(0),
            ),
          );
      await WageService(
        runtime.db,
        runtime.writer,
      ).recordAsExpense(workerId: 'w1', month: currentMonthKey());
    });
    await tester.pumpAndSettle();
    expect(find.text('أجور العمال'), findsOneWidget);

    await tester.tap(find.text('أنواع المصاريف'));
    await tester.pumpAndSettle();
    final categoryDialog = find.byType(AlertDialog).last;
    expect(
      find.descendant(of: categoryDialog, matching: find.text('أجور العمال')),
      findsNothing,
    );
    await tester.tap(find.widgetWithText(TextButton, 'إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'إضافة مصروف'));
    await tester.pumpAndSettle();
    final expenseDialog = find.byType(AlertDialog).last;
    expect(
      find.descendant(of: expenseDialog, matching: find.text('أجور العمال')),
      findsNothing,
    );
  });
}
