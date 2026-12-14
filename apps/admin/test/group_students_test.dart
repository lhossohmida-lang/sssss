import 'package:admin/admin_tabs.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'support/groups_nav.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

typedef GroupPage = ({
  AppRuntime runtime,
  FakeAccountProvisioner provisioner,
  FakePdfPresenter presenter,
});

/// يفتح صفحة فوج رياضيات (السبت 10:00 من 07/11، سعره 2 000 دج) بلا تلاميذ.
Future<GroupPage> openGroupPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1000, 2600);
  final provisioner = FakeAccountProvisioner();
  final presenter = FakePdfPresenter();
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [_owner],
    pages: adminPages,
    provisioner: provisioner,
    pdfPresenter: presenter,
  );
  await loginWith(tester, _owner.email, _owner.password);
  final db = runtime.db;
  await runDb(tester, () async {
    await db
        .into(db.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'math',
            createdAt: 1,
            updatedAt: 1,
            name: 'رياضيات',
            monthlyPrice: const Value(2000),
          ),
        );
    await db
        .into(db.teachers)
        .insert(
          TeachersCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 1,
            name: 'كمال',
            phone: '0660000001',
            email: 't1@school.local',
            qrCode: 'T-t1',
            ratePerStudent: const Value(800),
          ),
        );
    await db
        .into(db.teacherSubjects)
        .insert(
          TeacherSubjectsCompanion.insert(
            teacherId: 't1',
            subjectId: 'math',
            updatedAt: 1,
          ),
        );
    await GroupService(
      db,
      runtime.writer,
      ScheduleService(db),
      CycleService(db, runtime.writer),
    ).create(
      subjectId: 'math',
      teacherId: 't1',
      slots: const [
        GroupSlotInput(weekday: 6, startMinutes: 600, endMinutes: 690),
      ],
      startDate: '2026-11-07',
    );
  });
  await tester.tap(find.text('أفواج الدعم').last);
  await tester.pumpAndSettle();
  await tapGroup(tester);
  return (runtime: runtime, provisioner: provisioner, presenter: presenter);
}

Finder fieldOf(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(TextField),
);

/// يفتح «تلميذ جديد» من صفحة الفوج ويملأ بياناته.
Future<void> openNewStudent(
  WidgetTester tester, {
  String first = 'أحمد',
  String phone = '0550123456',
}) async {
  await tester.ensureVisible(find.widgetWithText(ClayButton, 'تلميذ جديد'));
  await tester.tap(find.widgetWithText(ClayButton, 'تلميذ جديد'));
  await tester.pumpAndSettle();
  expect(find.text('تلميذ جديد في الفوج'), findsOneWidget);
  await tester.enterText(fieldOf('الاسم'), first);
  await tester.enterText(fieldOf('اللقب'), 'بن علي');
  await tester.enterText(fieldOf('اسم الوليّ'), 'علي بن علي');
  await tester.enterText(fieldOf('هاتف الوليّ'), phone);
}

Future<void> tapChip(WidgetTester tester, String label) async {
  final chip = find.widgetWithText(ClayChip, label);
  await tester.ensureVisible(chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester) async {
  final button = find.widgetWithText(ClayButton, 'حفظ');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<String> studentId(WidgetTester tester, AppRuntime runtime) async {
  final db = runtime.db;
  final row = await runDb(tester, () => db.select(db.students).getSingle());
  return row.id;
}

Future<List<PaymentRow>> payments(WidgetTester tester, AppRuntime runtime) {
  final db = runtime.db;
  return runDb(
    tester,
    () => (db.select(db.payments)..where((p) => p.deletedAt.isNull())).get(),
  );
}

/// يضغط اسم التلميذ في الشبكة فتُفتح بطاقته.
Future<void> openCard(WidgetTester tester, String id) async {
  final name = find.byKey(ValueKey('grid-student-$id'));
  await tester.ensureVisible(name);
  await tester.tap(name);
  await tester.pumpAndSettle();
}

void main() {
  appTest('R6/R9: تلميذ جديد من صفحة الفوج، مجاني على الأستاذ: سطره بنفسجي', (
    tester,
  ) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await tapChip(tester, 'مجاني على الأستاذ');
    await save(tester);
    expect(find.text('أحمد بن علي'), findsOneWidget);
    expect(find.text('سطر بنفسجي: مجاني على الأستاذ'), findsOneWidget);
    expect(page.provisioner.created, hasLength(1));
    expect(await payments(tester, page.runtime), isEmpty);
  });

  appTest('تلميذ جديد بلا وليّ ولا هاتف: بلا حساب، وزر «طباعة البطاقة»', (
    tester,
  ) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await tester.enterText(fieldOf('اسم الوليّ'), '');
    await tester.enterText(fieldOf('هاتف الوليّ'), '');
    await save(tester);
    expect(find.textContaining('دون وليّ ولا حساب'), findsOneWidget);
    expect(page.provisioner.created, isEmpty);
    final db = page.runtime.db;
    final student = await runDb(
      tester,
      () => db.select(db.students).getSingle(),
    );
    expect(student.parentPhone, '');
    expect(student.parentAccountId, isNull);

    await tester.tap(find.text('طباعة البطاقة'));
    for (var i = 0; i < 40 && page.presenter.shown.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(page.presenter.shown.single.title, 'بطاقة أحمد بن علي');
  });

  appTest('R6/R11/R13: يسدّد الشهر عند تسجيله: «طباعة الوصل» يفتح المعاينة', (
    tester,
  ) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await tapChip(tester, 'مسدّدة كاملة (${Money.format(2000)})');
    await save(tester);
    final paid = await payments(tester, page.runtime);
    expect(paid.single.amount, 2000);
    expect(find.text('طباعة الوصل'), findsOneWidget);
    await tester.tap(find.text('طباعة الوصل'));
    await tester.pumpAndSettle();
    expect(
      page.presenter.shown.single.title,
      'وصل ${paid.single.receiptNumber}',
    );
  });

  appTest('R6: بتخفيض بنسبة: يدفع ما بعد التخفيض', (tester) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await tapChip(tester, 'تخفيض بنسبة');
    await tester.enterText(fieldOf('نسبة التخفيض (%)'), '50');
    await tester.pumpAndSettle();
    await tapChip(tester, 'مسدّدة كاملة (${Money.format(2000)})');
    await save(tester);
    expect((await payments(tester, page.runtime)).single.amount, 1000);
  });

  appTest(
    'R8/R11: اسم التلميذ يفتح بطاقته: مستحقه، ودفع حصتين، وسجل دفعاته بوصولها',
    (tester) async {
      final page = await openGroupPage(tester);
      await openNewStudent(tester);
      await save(tester);
      final id = await studentId(tester, page.runtime);
      await openCard(tester, id);
      expect(
        find.text(
          'المستحق ${Money.format(2000)} · المدفوع ${Money.format(0)} · '
          'الباقي ${Money.format(2000)}',
        ),
        findsOneWidget,
      );
      expect(find.text('لا دفعات بعد'), findsOneWidget);
      await tapChip(tester, 'حصتان');
      final pay = find.widgetWithText(ClayButton, 'تسديد');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await tester.pumpAndSettle();
      final paid = await payments(tester, page.runtime);
      expect(paid.single.amount, 500);
      // البطاقة تعرض الدفعة الجديدة بوصلها، وزر الطباعة يفتح المعاينة.
      expect(
        find.byKey(ValueKey('student-payment-${paid.single.id}')),
        findsOneWidget,
      );
      expect(find.text('طباعة الوصل'), findsOneWidget, reason: 'رسالة الدفع');
      await tester.tap(find.byTooltip('طباعة الوصل'));
      await tester.pumpAndSettle();
      expect(page.presenter.shown, hasLength(1));
    },
  );

  appTest('R7/R9: من البطاقة: مجاني على الإدارة فيصير سطره برتقالياً', (
    tester,
  ) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await save(tester);
    final id = await studentId(tester, page.runtime);
    await openCard(tester, id);
    expect(find.text('يدفع'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('student-terms')));
    await tester.pumpAndSettle();
    await tapChip(tester, 'مجاني على الإدارة');
    await save(tester);
    expect(find.text('مجاني على الإدارة'), findsWidgets);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('سطر برتقالي: مجاني على الإدارة'), findsOneWidget);
  });

  appTest('R5/R8: دفع مسبق لشهر لم يبدأ من بطاقة التلميذ', (tester) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await save(tester);
    final id = await studentId(tester, page.runtime);
    await tester.tap(find.byTooltip('الدورة التالية'));
    await tester.pumpAndSettle();
    await openCard(tester, id);
    expect(find.text('الدورة 2 (لم تبدأ: دفع مسبق)'), findsOneWidget);
    final all = find.widgetWithText(
      ClayButton,
      'تسديد الباقي (${Money.format(2000)})',
    );
    await tester.ensureVisible(all);
    await tester.tap(all);
    await tester.pumpAndSettle();
    final paid = await payments(tester, page.runtime);
    expect(paid.single.cycleNumber, 2);
    expect(paid.single.amount, 2000);
  });

  appTest(
    'R12/R13: «دفع الأستاذ»: المستحق، دفع جزء بوصل يُعايَن، والباقي يبقى مستحقاً',
    (tester) async {
      final page = await openGroupPage(tester);
      await openNewStudent(tester);
      await tapChip(tester, 'مسدّدة كاملة (${Money.format(2000)})');
      await save(tester);
      final id = await studentId(tester, page.runtime);
      final db = page.runtime.db;
      // حضر أول حصة: 800 × 1 / 8 = 100 للأستاذ.
      await runDb(tester, () async {
        final first =
            await (db.select(db.sessions)
                  ..orderBy([(s) => OrderingTerm(expression: s.date)])
                  ..limit(1))
                .getSingle();
        await AttendanceService(
          db,
          page.runtime.writer,
          CycleService(db, page.runtime.writer),
          DuesService(db, page.runtime.writer),
        ).mark(
          sessionId: first.id,
          studentId: id,
          status: AttendanceStatus.present,
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('طباعة ورقة الفوج'), findsNothing);
      final button = find.widgetWithText(ClayButton, 'دفع الأستاذ');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('الباقي له: ${Money.format(100)}'), findsOneWidget);
      // حق الأستاذ عن كل تلميذ ومجموعه، ولا شيء مما دفعه التلاميذ أو أخذه المدير (10.68).
      expect(find.text('حق الأستاذ عن كل تلميذ · الدورة 1'), findsOneWidget);
      expect(find.text('أحمد بن علي: ${Money.format(100)}'), findsOneWidget);
      expect(find.text('يأخذ الأستاذ: ${Money.format(100)}'), findsOneWidget);
      Finder inDialog(Finder finder) =>
          find.descendant(of: find.byType(AlertDialog), matching: finder);
      expect(inDialog(find.textContaining('دفع التلاميذ')), findsNothing);
      expect(inDialog(find.textContaining('المدير')), findsNothing);
      expect(inDialog(find.textContaining(Money.format(2000))), findsNothing);
      expect(inDialog(find.textContaining(Money.format(1900))), findsNothing);
      expect(find.text('ورقة الفوج (طباعة)'), findsOneWidget);
      await tester.enterText(fieldOf('المبلغ المدفوع الآن (دج)'), '60');
      await tester.tap(
        find.widgetWithText(ClayButton, 'تأكيد الدفع للأستاذ وطباعة الوصل'),
      );
      await tester.pumpAndSettle();
      // سؤال التأكيد يذكر الأستاذ والمبلغ والباقي بعد الدفع (البند 1)، ولا يُدفع شيء قبله.
      expect(
        find.text(
          'سيُدفع للأستاذ كمال مبلغ ${Money.format(60)}، '
          'ويصير الباقي له ${Money.format(40)}. تأكيد؟',
        ),
        findsOneWidget,
      );
      expect(
        await runDb(tester, () => db.select(db.teacherPayments).get()),
        isEmpty,
      );
      await tester.tap(find.widgetWithText(ClayButton, 'تأكيد الدفع'));
      await tester.pumpAndSettle();
      final paid = await runDb(
        tester,
        () => db.select(db.teacherPayments).getSingle(),
      );
      expect(paid.amount, 60);
      expect(paid.dueBefore, 100);
      // الوصل يُعرض في صفحة المعاينة (R13).
      expect(page.presenter.shown.single.title, 'وصل ${paid.receiptNumber}');
      expect(paid.receiptNumber, contains('-T00001'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('دُفع له: ${Money.format(60)}'), findsOneWidget);
      expect(find.text('الباقي له: ${Money.format(40)}'), findsOneWidget);
      expect(
        find.byKey(ValueKey('teacher-payment-${paid.id}')),
        findsOneWidget,
      );
    },
  );
  appTest('البند 1: «تأكيد دفع الأستاذ» من بطاقة مال الفوج ينقص الباقي له', (
    tester,
  ) async {
    final page = await openGroupPage(tester);
    await openNewStudent(tester);
    await tapChip(tester, 'مسدّدة كاملة (${Money.format(2000)})');
    await save(tester);
    final id = await studentId(tester, page.runtime);
    final db = page.runtime.db;
    await runDb(tester, () async {
      final first =
          await (db.select(db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle();
      await AttendanceService(
        db,
        page.runtime.writer,
        CycleService(db, page.runtime.writer),
        DuesService(db, page.runtime.writer),
      ).mark(
        sessionId: first.id,
        studentId: id,
        status: AttendanceStatus.present,
      );
    });
    await tester.pumpAndSettle();
    final balance = find.byKey(const ValueKey('group-money-teacher-balance'));
    await tester.ensureVisible(balance);
    Finder inBalance(String text) =>
        find.descendant(of: balance, matching: find.text(text));
    expect(inBalance('الباقي للأستاذ'), findsOneWidget);
    expect(inBalance(Money.format(100)), findsOneWidget);
    final pay = find.byKey(const ValueKey('group-money-pay-teacher'));
    await tester.ensureVisible(pay);
    await tester.tap(pay);
    await tester.pumpAndSettle();
    // المبلغ الافتراضي هو الباقي كله.
    await tester.tap(find.byKey(const ValueKey('teacher-pay-confirm')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'سيُدفع للأستاذ كمال مبلغ ${Money.format(100)}، '
        'ويصير الباقي له ${Money.format(0)}. تأكيد؟',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ClayButton, 'تأكيد الدفع'));
    await tester.pumpAndSettle();
    final paid = await runDb(
      tester,
      () => db.select(db.teacherPayments).getSingle(),
    );
    expect(paid.amount, 100);
    expect(page.presenter.shown.single.title, 'وصل ${paid.receiptNumber}');
    await tester.ensureVisible(balance);
    expect(inBalance('دُفع للأستاذ'), findsOneWidget);
    expect(inBalance(Money.format(0)), findsOneWidget);
    expect(find.text('دُفع للأستاذ كل ما يستحقه حتى الآن'), findsOneWidget);
    expect(pay, findsNothing);
  });
}
