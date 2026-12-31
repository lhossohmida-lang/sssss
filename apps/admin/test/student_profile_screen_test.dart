import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/sms_auto_sender.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

const viewer = TestAccount(
  id: 'u-worker',
  email: 'worker@school.local',
  password: 'worker-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل',
  permissions: '{"students":["view"]}',
);

class Opened {
  Opened(this.runtime, this.provisioner, this.student);

  final AppRuntime runtime;
  final FakeAccountProvisioner provisioner;
  final StudentRow student;
}

/// يبذر مادتين ومجموعة وتلميذاً مسجَّلاً فيها، ثم يفتح ملفه من القائمة.
Future<Opened> openProfile(
  WidgetTester tester, {
  TestAccount account = owner,
  FakePdfPresenter? presenter,
  bool withGuardian = true,
}) async {
  final provisioner = FakeAccountProvisioner();
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: [account],
    pages: adminPages,
    provisioner: provisioner,
    pdfPresenter: presenter,
  );
  await loginWith(tester, account.email, account.password);
  final db = runtime.db;
  final result = await runDb(tester, () async {
    await db.batch((b) {
      b.insertAll(db.subjects, [
        SubjectsCompanion.insert(
          id: 'math',
          createdAt: 1,
          updatedAt: 1,
          name: 'رياضيات',
          monthlyPrice: const Value(2000),
        ),
        SubjectsCompanion.insert(
          id: 'phys',
          createdAt: 1,
          updatedAt: 1,
          name: 'فيزياء',
          monthlyPrice: const Value(2500),
        ),
      ]);
    });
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
            qrCode: 'T-1',
          ),
        );
    await db
        .into(db.groups)
        .insert(
          GroupsCompanion.insert(
            id: 'g1',
            createdAt: 1,
            updatedAt: 1,
            number: 1,
            subjectId: 'math',
            teacherId: 't1',
          ),
        );
    final dues = DuesService(db, runtime.writer);
    return RegistrationService(
      db,
      runtime.writer,
      accounts: AccountService(db, runtime.writer, provisioner),
      enrolments: EnrolmentService(
        db,
        runtime.writer,
        dues,
        CycleService(db, runtime.writer),
      ),
      dues: dues,
    ).register(
      RegistrationRequest(
        firstName: 'أحمد',
        lastName: 'بن علي',
        // دون وليّ: يُسجَّل بلا حساب ويدخل ببطاقته.
        parentName: withGuardian ? 'علي بن علي' : '',
        parentPhone: withGuardian ? '0550123456' : '',
        date: '2026-11-10',
        choices: const [
          SubjectChoice(subjectId: 'math', groupId: 'g1', monthlyPrice: 2000),
        ],
      ),
      settings: const SchoolSettings(registrationFee: 1500),
    );
  });
  await tester.tap(find.text('التلاميذ').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('أحمد بن علي'));
  await tester.pumpAndSettle();
  // شاشة طويلة حتى تُبنى كل أقسام الملف.
  tester.view.physicalSize = const Size(420, 3600);
  await tester.pumpAndSettle();
  return Opened(runtime, provisioner, result.student);
}

/// حقل داخل الحوار المفتوح (فالملف نفسه فيه نصوص بنفس التسميات مثل «الاسم»).
Finder fieldOf(String label) => find.descendant(
  of: find
      .descendant(
        of: find.byType(ClayDialog),
        matching: find.ancestor(
          of: find.text(label),
          matching: find.byType(Column),
        ),
      )
      .last,
  matching: find.byType(TextField),
);

void main() {
  appTest('وليّ لا يريد رسائل SMS: يُوقف من ملف ابنه ويُعاد', (tester) async {
    final opened = await openProfile(tester);
    final optOuts = SmsOptOuts(opened.runtime.db, opened.runtime.writer);
    final toggle = find.descendant(
      of: find.byType(ParentSmsToggle),
      matching: find.byType(ClayToggle),
    );
    expect(tester.widget<ClayToggle>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await runDb(tester, optOuts.phones), {
      PhoneNumbers.toInternational(opened.student.parentPhone),
    });
    expect(find.textContaining('لا يصله شيء، ولا الغياب'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await runDb(tester, optOuts.phones), isEmpty);
  });

  appTest('يعرض البيانات والوليّ والفوج والمستحقات ورمز QR', (tester) async {
    final o = await openProfile(tester);
    expect(find.text('ملف التلميذ'), findsOneWidget);
    // الاسم في رأس الملف، ومرة ثانية اسمَ دخول (R28).
    expect(find.text('أحمد بن علي'), findsNWidgets(2));
    expect(find.text('علي بن علي'), findsOneWidget);
    expect(find.text('اسم الدخول'), findsOneWidget);
    expect(find.textContaining('@school.local'), findsNothing);
    expect(find.text('رياضيات · الفوج 1'), findsOneWidget);
    expect(find.text('كمال · ${Money.format(2000)} للدورة'), findsOneWidget);
    expect(find.text('حاضر 0'), findsOneWidget);
    expect(find.text('الباقي ${Money.format(2000)}'), findsOneWidget);
    // دورة 2000 + حقوق تسجيل 1500.
    expect(find.text('عليه ${Money.format(3500)}'), findsOneWidget);
    expect(find.text(Money.format(1500)), findsOneWidget);
    expect(find.byType(ClayQrCode), findsOneWidget);
    expect(find.text(o.student.qrCode), findsOneWidget);
  });

  appTest('تعديل الاسم والنقل', (tester) async {
    final o = await openProfile(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'تعديل البيانات'));
    await tester.pumpAndSettle();
    await tester.enterText(fieldOf('الاسم'), 'محمد');
    await tester.tap(find.byType(ClayToggle).last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('أدخل سعر النقل الشهري'), findsOneWidget);
    await tester.enterText(fieldOf('سعر النقل الشهري (دج)'), '1200');
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('محمد بن علي'), findsNWidgets(2));
    expect(find.text('نقل هذا الشهر'), findsOneWidget);
    final row = await runDb(
      tester,
      () => o.runtime.db.select(o.runtime.db.students).getSingle(),
    );
    expect(row.firstName, 'محمد');
    expect(row.transportPrice, 1200);
  });

  appTest('إضافة مادة إلى قائمة الانتظار ثم إزالتها', (tester) async {
    await openProfile(tester);
    expect(find.text('قوائم الانتظار'), findsNothing);
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة مادة'));
    await tester.pumpAndSettle();
    // دون اختيار مادة.
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة'));
    await tester.pumpAndSettle();
    expect(find.text('اختر المادة'), findsWidgets);
    await tester.tap(find.text('اختر المادة').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('فيزياء').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة'));
    await tester.pumpAndSettle();
    expect(find.text('قوائم الانتظار'), findsOneWidget);
    expect(find.text('فيزياء'), findsOneWidget);

    await tester.tap(find.byTooltip('إزالة من انتظار فيزياء'));
    await tester.pumpAndSettle();
    expect(find.text('قوائم الانتظار'), findsNothing);
  });

  appTest('إضافة مادة هو منتسب إليها: خطأ واضح', (tester) async {
    await openProfile(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة مادة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('اختر المادة').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('رياضيات').last);
    await tester.pumpAndSettle();
    final group = find.descendant(
      of: find
          .ancestor(of: find.text('الفوج'), matching: find.byType(Column))
          .first,
      matching: find.byWidgetPredicate((w) => w is DropdownButton),
    );
    await tester.tap(group);
    await tester.pumpAndSettle();
    await tester.tap(find.text('الفوج 1 · كمال (1 تلميذ)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة'));
    await tester.pumpAndSettle();
    expect(find.text('التلميذ منتسب إلى هذا الفوج'), findsOneWidget);
  });

  appTest(
    'إضافة مادة بفوج له سعره: يظهر كما عُيِّن عند إنشائه مع النقل إن استعمله',
    (tester) async {
      final o = await openProfile(tester);
      final db = o.runtime.db;
      await runDb(tester, () async {
        await db
            .into(db.groups)
            .insert(
              GroupsCompanion.insert(
                id: 'g2',
                createdAt: 1,
                updatedAt: 1,
                number: 1,
                subjectId: 'phys',
                teacherId: 't1',
                monthlyPrice: const Value(3500),
              ),
            );
        await o.runtime.writer.patch(
          db.students,
          key: {'id': o.student.id},
          values: {'uses_transport': true, 'transport_price': 600},
        );
      });
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'إضافة مادة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('اختر المادة').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('فيزياء').last);
      await tester.pumpAndSettle();
      final group = find.descendant(
        of: find
            .ancestor(of: find.text('الفوج'), matching: find.byType(Column))
            .first,
        matching: find.byWidgetPredicate((w) => w is DropdownButton),
      );
      await tester.tap(group);
      await tester.pumpAndSettle();
      await tester.tap(find.text('الفوج 1 · كمال (0 تلميذ)').last);
      await tester.pumpAndSettle();
      // سعر الفوج لا يُدخَل ولا يُعدَّل هنا، ويُضاف إليه نقل التلميذ الشهري.
      expect(find.text('سعر الشهر (دج)'), findsNothing);
      expect(
        find.text('سعر الشهر في هذا الفوج: ${Money.format(3500)}'),
        findsOneWidget,
      );
      expect(
        find.text(
          'النقل الشهري: ${Money.format(600)} · '
          'المجموع مع النقل: ${Money.format(4100)}',
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ClayButton, 'إضافة'));
      await tester.pumpAndSettle();
      final rows = await runDb(tester, () => db.select(db.groupStudents).get());
      expect(rows.where((r) => r.groupId == 'g2').single.monthlyPrice, 3500);
    },
  );

  appTest('مغادرة الفوج بعد التأكيد', (tester) async {
    final o = await openProfile(tester);
    await tester.tap(find.byTooltip('مغادرة فوج رياضيات'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'مغادرة'));
    await tester.pumpAndSettle();
    expect(find.text('غير منتسب إلى أي فوج'), findsOneWidget);
    final enrolment = await runDb(
      tester,
      () => o.runtime.db.select(o.runtime.db.groupStudents).getSingle(),
    );
    expect(enrolment.leftAt, isNotNull);
  });

  appTest('إعادة كلمة سر الوليّ تعرض الجديدة', (tester) async {
    final o = await openProfile(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'إعادة كلمة سر الوليّ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إعادة التوليد'));
    await tester.pumpAndSettle();
    expect(find.text('بيانات دخول علي بن علي'), findsOneWidget);
    expect(find.text(o.provisioner.resets.values.single), findsOneWidget);
  });

  appTest('الحذف يعيد إلى القائمة الفارغة', (tester) async {
    await openProfile(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'حذف التلميذ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف').last);
    await tester.pumpAndSettle();
    expect(find.text('لا يوجد تلاميذ بعد'), findsOneWidget);
  });

  appTest('صلاحية العرض فقط: بلا أزرار تعديل ولا حذف', (tester) async {
    // التلميذ يُبذر باسم العامل، ثم تُفحص شاشته.
    await openProfile(tester, account: viewer);
    expect(find.text('ملف التلميذ'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'تعديل البيانات'), findsNothing);
    expect(find.widgetWithText(ClayButton, 'إضافة مادة'), findsNothing);
    expect(find.widgetWithText(ClayButton, 'حذف التلميذ'), findsNothing);
    expect(find.byTooltip('مغادرة فوج رياضيات'), findsNothing);
  });

  appTest('من لا يملك عرض المدفوعات: لا مبالغ ولا مستحقات ولا زر دفع', (
    tester,
  ) async {
    await openProfile(tester, account: viewer);
    expect(find.text('أحمد بن علي'), findsWidgets);
    expect(find.textContaining('عليه'), findsNothing);
    expect(find.text('المستحقات'), findsNothing);
    expect(find.textContaining('للدورة'), findsNothing);
    expect(find.textContaining('الباقي'), findsNothing);
    expect(find.widgetWithText(ClayButton, 'تسجيل دفعة'), findsNothing);
    // الحضور والمجموعة ظاهران.
    expect(find.textContaining('رياضيات · الفوج 1'), findsOneWidget);
  });

  appTest('عرض المدفوعات بلا استلام المال: المبالغ بلا زر دفع', (tester) async {
    await openProfile(
      tester,
      account: const TestAccount(
        id: 'u-w2',
        email: 'w2@school.local',
        password: 'w2-pass-1',
        role: UserRole.worker,
        entityId: 'w2',
        displayName: 'عامل',
        permissions: '{"students":["view"],"payments":["view"]}',
      ),
    );
    expect(find.text('المستحقات'), findsOneWidget);
    expect(find.textContaining('للدورة'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'تسجيل دفعة'), findsNothing);
  });

  appTest('استلام المال: زر دفع يفتح التسجيل بالتلميذ مختاراً', (tester) async {
    await openProfile(
      tester,
      account: const TestAccount(
        id: 'u-w3',
        email: 'w3@school.local',
        password: 'w3-pass-1',
        role: UserRole.worker,
        entityId: 'w3',
        displayName: 'عامل',
        permissions:
            '{"students":["view"],"payments":["view"],"receive_money":["use"]}',
      ),
    );
    await tester.tap(find.widgetWithText(ClayButton, 'تسجيل دفعة'));
    await tester.pumpAndSettle();
    expect(find.text('تسجيل دفعة'), findsWidgets);
    expect(find.text('رياضيات · الفوج 1 · الدورة 1'), findsOneWidget);
  });

  appTest('المالك: المستحقات وزر الدفع ظاهران', (tester) async {
    await openProfile(tester);
    expect(find.text('المستحقات'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'تسجيل دفعة'), findsOneWidget);
  });

  appTest('تلميذ بلا وليّ: بلا حساب، وإضافة وليّ لاحقاً تنشئ حسابه', (
    tester,
  ) async {
    final o = await openProfile(tester, withGuardian: false);
    expect(find.textContaining('بلا وليّ ولا حساب'), findsOneWidget);
    expect(
      find.widgetWithText(ClayButton, 'إعادة كلمة سر الوليّ'),
      findsNothing,
    );
    expect(o.provisioner.created, isEmpty);

    await tester.tap(find.widgetWithText(ClayButton, 'إضافة وليّ وحساب'));
    await tester.pumpAndSettle();
    // هاتف غير صالح: خطأ عند حقله ولا حساب.
    await tester.enterText(fieldOf('اسم الوليّ'), 'علي بن علي');
    await tester.enterText(fieldOf('هاتف الوليّ'), '12');
    await tester.tap(find.widgetWithText(ClayButton, 'إنشاء الحساب'));
    await tester.pumpAndSettle();
    expect(find.textContaining('يبدأ بـ 05'), findsOneWidget);
    expect(o.provisioner.created, isEmpty);

    await tester.enterText(fieldOf('هاتف الوليّ'), '0550123456');
    await tester.tap(find.widgetWithText(ClayButton, 'إنشاء الحساب'));
    await tester.pumpAndSettle();
    expect(find.text('بيانات دخول أحمد بن علي'), findsOneWidget);
    expect(
      find.text(o.provisioner.created.values.single.password),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ClayButton, 'تم'));
    await tester.pumpAndSettle();

    expect(find.textContaining('بلا وليّ ولا حساب'), findsNothing);
    expect(find.text('علي بن علي'), findsOneWidget);
    expect(find.text('0550123456'), findsOneWidget);
    expect(
      find.widgetWithText(ClayButton, 'إعادة كلمة سر الوليّ'),
      findsOneWidget,
    );
    expect(find.widgetWithText(ClayButton, 'إضافة وليّ وحساب'), findsNothing);
  });

  appTest('بطاقة تلميذ بلا وليّ: PDF دون سطر هاتف', (tester) async {
    final presenter = FakePdfPresenter();
    final o = await openProfile(
      tester,
      presenter: presenter,
      withGuardian: false,
    );
    await tester.tap(find.widgetWithText(ClayButton, 'بطاقة التلميذ PDF'));
    for (var i = 0; i < 40 && presenter.shown.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(presenter.shown, hasLength(1));
    expect(presenter.shown.single.fileName, 'student-card-${o.student.id}.pdf');
    expect(String.fromCharCodes(presenter.shown.single.bytes.take(5)), '%PDF-');
  });

  appTest('بطاقة التلميذ: PDF حقيقي يُعرض بالمعاينة والمشاركة', (tester) async {
    final presenter = FakePdfPresenter();
    final o = await openProfile(tester, presenter: presenter);
    await runDb(
      tester,
      () => SettingsService(
        o.runtime.db,
        o.runtime.writer,
      ).save(const SchoolSettings(schoolName: 'مدرسة النجاح')),
    );
    await tester.tap(find.widgetWithText(ClayButton, 'بطاقة التلميذ PDF'));
    // بناء الملف يعمل في الزمن الحقيقي (قراءة الخط والملفات).
    for (var i = 0; i < 40 && presenter.shown.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(presenter.shown, hasLength(1));
    final shown = presenter.shown.single;
    expect(shown.title, 'بطاقة أحمد بن علي');
    expect(shown.fileName, 'student-card-${o.student.id}.pdf');
    expect(String.fromCharCodes(shown.bytes.take(5)), '%PDF-');
    expect(shown.bytes.length, greaterThan(5000));
  });
}
