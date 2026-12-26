import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

void main() {
  appTest('التراجع عن مال يطلب كلمة السر، وعن غيره يكفيه التأكيد', (
    tester,
  ) async {
    final gateway = FakeAuthGateway({
      _owner.email: (id: _owner.id, password: _owner.password),
    });
    final runtime = (await tester.runAsync(() async {
      final runtime = await startTestRuntime(
        app: AppIdentity.admin,
        accounts: const [_owner],
        gateway: gateway,
      );
      await runtime.auth.signIn(email: _owner.email, password: _owner.password);
      return runtime;
    }))!;
    addTearDown(
      () => tester.runAsync(() async {
        await runtime.auth.dispose();
        await runtime.db.close();
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [runtimeProvider.overrideWithValue(runtime)],
        child: const ClayApp(
          app: AppIdentity.admin,
          home: Scaffold(body: Center(child: UndoToolbarAction())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final expenses = ExpenseService(runtime.db, runtime.writer);
    final category = await runDb(tester, () => expenses.addCategory('صيانة'));
    await runDb(
      tester,
      () => expenses.addExpense(
        categoryId: category,
        amount: 900,
        date: DateKey.of(DateTime.now()),
      ),
    );
    await tester.pumpAndSettle();
    Future<int> live() async => (await runDb(
      tester,
      () => runtime.db.select(runtime.db.expenses).get(),
    )).where((e) => e.deletedAt == null).length;

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await confirmPassword(tester, 'خطأ', confirm: 'تراجع');
    expect(find.text('كلمة السر الحالية غير صحيحة'), findsOneWidget);
    expect(await live(), 1);
    gateway.offline = true;
    await confirmPassword(tester, _owner.password, confirm: 'تراجع');
    expect(find.text('يلزم الإنترنت للتحقق من كلمة السر'), findsOneWidget);
    expect(await live(), 1);
    gateway.offline = false;
    await confirmPassword(tester, _owner.password, confirm: 'تراجع');
    expect(await live(), 0);

    // آخر عملية الآن إضافة النوع: لا مال فيها.
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-password')), findsNothing);
    await tester.tap(find.widgetWithText(ClayButton, 'تراجع'));
    await tester.pumpAndSettle();
    final categories = await runDb(
      tester,
      () => runtime.db.select(runtime.db.expenseCategories).get(),
    );
    expect(categories.where((c) => c.deletedAt == null), isEmpty);
  });
}
