import 'package:admin/admin_tabs.dart';
import 'package:flutter/material.dart';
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

const _viewer = TestAccount(
  id: 'u-wk',
  email: 'wk@school.local',
  password: 'wk-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل',
  permissions: '{"workers":["view"]}',
);

class Opened {
  Opened(this.runtime, this.provisioner);

  final AppRuntime runtime;
  final FakeAccountProvisioner provisioner;
}

Future<Opened> openWorkers(
  WidgetTester tester, {
  TestAccount account = _owner,
  FakePdfPresenter? presenter,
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
  await openMoreEntry(tester, 'العمال وحضورهم');
  return Opened(runtime, provisioner);
}

/// يضغط زر البطاقة وينتظر بناء الملف (قراءة الخط في الزمن الحقيقي).
Future<void> tapCardButton(
  WidgetTester tester,
  String label,
  FakePdfPresenter presenter,
) async {
  await tester.ensureVisible(find.widgetWithText(ClayButton, label));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ClayButton, label));
  for (var i = 0; i < 40 && presenter.shown.isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
}

Finder fieldOf(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(TextField),
);

/// يملأ نموذج عامل جديد: لا أيام محددة للعامل، فلا برنامج أسبوعي في النموذج.
Future<void> fillWorker(
  WidgetTester tester, {
  String name = 'سمير حداد',
  String phone = '0660123456',
  String full = '1500',
  String half = '800',
}) async {
  tester.view.physicalSize = const Size(420, 3200);
  await tester.pumpAndSettle();
  await tester.enterText(fieldOf('الاسم الكامل'), name);
  await tester.enterText(fieldOf('الهاتف'), phone);
  await tester.enterText(fieldOf('أجر اليوم الكامل (دج)'), full);
  await tester.enterText(fieldOf('أجر نصف اليوم (دج)'), half);
  await tester.pumpAndSettle();
}

Future<void> submit(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ClayButton, 'إضافة العامل'));
  await tester.pumpAndSettle();
}

Future<void> addWorker(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ClayButton, 'إضافة عامل'));
  await tester.pumpAndSettle();
  await fillWorker(tester);
  await submit(tester);
  // بيانات الدخول ثم ملف العامل.
  await tester.tap(find.widgetWithText(ClayButton, 'تم'));
  await tester.pumpAndSettle();
}

void main() {
  appTest('قسم واحد (R17): القائمة والحضور تبويبان، ولا مدخل منفصل للحضور', (
    tester,
  ) async {
    await openWorkers(tester);
    expect(find.text('القائمة'), findsOneWidget);
    await tester.tap(find.text('الحضور'));
    await tester.pumpAndSettle();
    expect(find.text('أضف العمال من تبويب «القائمة»'), findsOneWidget);
    await tester.tap(find.byTooltip('رجوع'));
    await tester.pumpAndSettle();
    expect(find.text('حضور العمال'), findsNothing);
  });

  appTest('قائمة فارغة برسالة وزر إضافة', (tester) async {
    await openWorkers(tester);
    expect(find.text('لا يوجد عمال بعد'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'إضافة عامل'), findsOneWidget);
  });

  appTest('إضافة عامل: بيانات دخوله مرة واحدة ثم ملفه بأجريه', (tester) async {
    final o = await openWorkers(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة عامل'));
    await tester.pumpAndSettle();
    await fillWorker(tester);
    await submit(tester);

    expect(find.text('بيانات دخول سمير حداد'), findsOneWidget);
    expect(find.text('اسم الدخول'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ClayDialog),
        matching: find.text('سمير حداد'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('@school.local'), findsNothing);
    expect(o.provisioner.created.values.single.role, UserRole.worker);
    await tester.tap(find.widgetWithText(ClayButton, 'تم'));
    await tester.pumpAndSettle();

    // ملف العامل.
    expect(find.text('ملف العامل'), findsOneWidget);
    expect(find.text('سمير حداد'), findsNWidgets(2));
    expect(find.text(Money.format(1500)), findsOneWidget);
    expect(find.text(Money.format(800)), findsOneWidget);
    // لا برنامج أسبوعي: يُحسب يومه من وقت دخوله وخروجه حسب إعدادات المدرسة.
    expect(find.text('احتساب اليوم'), findsOneWidget);
    expect(find.textContaining('لا أيام عمل محددة'), findsOneWidget);
    expect(find.textContaining('4 ساعات'), findsOneWidget);
    expect(find.textContaining('8 ساعات'), findsOneWidget);
    expect(
      find.text('بلا صلاحيات؛ لا يرى شيئاً في التطبيق حتى تُفعَّل له'),
      findsOneWidget,
    );
    expect(find.byType(ClayQrCode), findsOneWidget);
  });

  appTest('أخطاء التحقق: اسم ناقص وأجر نصف أكبر من الكامل', (tester) async {
    await openWorkers(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة عامل'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(420, 3200);
    await tester.pumpAndSettle();
    await tester.enterText(fieldOf('الهاتف'), '0660123456');
    await tester.enterText(fieldOf('أجر اليوم الكامل (دج)'), '500');
    await tester.enterText(fieldOf('أجر نصف اليوم (دج)'), '900');
    await submit(tester);
    expect(find.text('أدخل اسم العامل'), findsOneWidget);
    expect(
      find.text('أجر نصف اليوم لا يزيد عن أجر اليوم الكامل'),
      findsOneWidget,
    );
    expect(find.text('اختر يوم عمل واحداً على الأقل'), findsNothing);
    expect(find.text('بيانات دخول'), findsNothing);
  });

  appTest('الاسم المكرر يُرفض بخطئه (R30)', (tester) async {
    await openWorkers(tester);
    await addWorker(tester);
    await tester.tap(find.byTooltip('رجوع'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إضافة عامل'));
    await tester.pumpAndSettle();
    await fillWorker(tester);
    await submit(tester);
    expect(find.textContaining(PersonNames.takenMessage), findsOneWidget);
  });

  appTest('القائمة تعرض العامل بأجرَي يومه ونصفه، والبحث', (tester) async {
    await openWorkers(tester);
    await addWorker(tester);
    await tester.tap(find.byTooltip('رجوع'));
    await tester.pumpAndSettle();
    expect(find.text('سمير حداد'), findsOneWidget);
    expect(
      find.textContaining(
        'يوم ${Money.format(1500)} · نصف يوم ${Money.format(800)}',
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).first, 'لا أحد');
    await tester.pumpAndSettle();
    expect(find.text('لا نتائج مطابقة للبحث'), findsOneWidget);
  });

  appTest('تعديل الأجرين', (tester) async {
    final o = await openWorkers(tester);
    await addWorker(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'تعديل البيانات'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(420, 3200);
    await tester.pumpAndSettle();
    expect(find.text('تعديل العامل'), findsOneWidget);
    await tester.enterText(fieldOf('أجر اليوم الكامل (دج)'), '2000');
    await tester.enterText(fieldOf('أجر نصف اليوم (دج)'), '1000');
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ التعديلات'));
    await tester.pumpAndSettle();
    final row = await runDb(
      tester,
      () => o.runtime.db.select(o.runtime.db.workers).getSingle(),
    );
    expect(row.fullDayWage, 2000);
    expect(row.halfDayWage, 1000);
    expect(find.text(Money.format(2000)), findsOneWidget);
  });

  appTest('ضبط الصلاحيات: وحدات وأفعال، ثم الحفظ بصيغة الخادم', (tester) async {
    final o = await openWorkers(tester);
    await addWorker(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'ضبط الصلاحيات'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(420, 4200);
    await tester.pumpAndSettle();
    expect(find.text('صلاحيات العامل'), findsOneWidget);

    // «التلاميذ»: عرض وإضافة. «الماسح»: الكل.
    Finder chipIn(String module, String label) => find.descendant(
      of: find
          .ancestor(of: find.text(module), matching: find.byType(ClayCard))
          .first,
      matching: find.widgetWithText(ClayChip, label),
    );
    await tester.tap(chipIn('التلاميذ', 'عرض'));
    await tester.pumpAndSettle();
    await tester.tap(chipIn('التلاميذ', 'إضافة'));
    await tester.pumpAndSettle();
    await tester.tap(chipIn('الماسح', 'الكل'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ الصلاحيات'));
    await tester.pumpAndSettle();

    final row = await runDb(
      tester,
      () => o.runtime.db.select(o.runtime.db.workers).getSingle(),
    );
    expect(row.permissions, '{"students":["view","add"],"scanner":["use"]}');
    // الملف يعرض الوحدات المفعَّلة.
    expect(find.widgetWithText(ClayChip, 'التلاميذ'), findsOneWidget);
    expect(find.widgetWithText(ClayChip, 'الماسح'), findsOneWidget);
  });

  appTest('طباعة بطاقة العامل: PDF برمزه يُعرض للطباعة', (tester) async {
    final presenter = FakePdfPresenter();
    final o = await openWorkers(tester, presenter: presenter);
    await addWorker(tester);
    await tapCardButton(tester, 'طباعة بطاقة العامل', presenter);
    expect(presenter.shown, hasLength(1));
    final shown = presenter.shown.single;
    expect(shown.title, 'بطاقة سمير حداد');
    final worker = await runDb(
      tester,
      () => o.runtime.db.select(o.runtime.db.workers).getSingle(),
    );
    expect(shown.fileName, 'staff-card-${worker.id}.pdf');
    expect(worker.qrCode.startsWith('W-'), isTrue);
    expect(String.fromCharCodes(shown.bytes.take(5)), '%PDF-');
  });

  appTest('إعادة توليد كلمة السر والحذف', (tester) async {
    final o = await openWorkers(tester);
    await addWorker(tester);
    await tester.tap(find.widgetWithText(ClayButton, 'إعادة توليد كلمة السر'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إعادة التوليد'));
    await tester.pumpAndSettle();
    expect(find.text('بيانات دخول سمير حداد'), findsOneWidget);
    expect(o.provisioner.resets, isNotEmpty);
    await tester.tap(find.widgetWithText(ClayButton, 'تم'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ClayButton, 'حذف العامل'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف'));
    await tester.pumpAndSettle();
    expect(find.text('لا يوجد عمال بعد'), findsOneWidget);
  });

  appTest('عامل بكل صلاحيات العمال: يقرأ الملف، وتغييره لصاحب المدرسة', (
    tester,
  ) async {
    const full = TestAccount(
      id: 'u-wk',
      email: 'wk@school.local',
      password: 'wk-pass-1',
      role: UserRole.worker,
      entityId: 'w1',
      displayName: 'عامل',
      permissions: '{"workers":["view","add","edit","delete"]}',
    );
    await openWorkers(tester, account: full);
    expect(find.text('إضافة عامل'), findsNothing);
    tester.view.physicalSize = const Size(420, 3200);
    await tester.tap(find.text('عامل').first);
    await tester.pumpAndSettle();
    expect(find.text('ملف العامل'), findsOneWidget);
    for (final label in [
      'تعديل البيانات',
      'ضبط الصلاحيات',
      'إعادة توليد كلمة السر',
      'حذف العامل',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
  });

  appTest('صلاحية العرض فقط: قراءة بلا إضافة ولا تعديل', (tester) async {
    final o = await openWorkers(tester, account: _viewer);
    expect(find.widgetWithText(ClayButton, 'إضافة عامل'), findsNothing);
    final db = o.runtime.db;
    await runDb(tester, () async {
      await WorkerService(
        db,
        o.runtime.writer,
        AccountService(db, o.runtime.writer, o.provisioner),
      ).add(
        name: 'ياسين',
        phone: '0660000009',
        fullDayWage: 1000,
        halfDayWage: 500,
      );
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('ياسين'));
    await tester.pumpAndSettle();
    expect(find.text('ملف العامل'), findsOneWidget);
    expect(find.widgetWithText(ClayButton, 'تعديل البيانات'), findsNothing);
    expect(find.widgetWithText(ClayButton, 'ضبط الصلاحيات'), findsNothing);
    expect(find.widgetWithText(ClayButton, 'حذف العامل'), findsNothing);
  });
}
