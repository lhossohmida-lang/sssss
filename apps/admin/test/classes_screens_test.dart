import 'package:admin/admin_tabs.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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

/// مدرسة خاصة بلا أفواج دعم.
const classesOnly = SchoolSettings(
  privateClassesEnabled: true,
  supportGroupsEnabled: false,
  featuresChosen: true,
);

/// يفتح تطبيق الإدارة ويبذر سنة ومادة وأستاذاً وقاعة وتلميذين.
Future<AppRuntime> boot(
  WidgetTester tester, {
  SchoolSettings? preset,
  Size size = const Size(420, 900),
  PdfPresenter? pdfPresenter,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [owner],
    pages: adminPages,
    pdfPresenter: pdfPresenter,
    provisioner: FakeAccountProvisioner(),
  );
  await loginWith(tester, owner.email, owner.password);
  final db = runtime.db;
  await runDb(tester, () async {
    await db
        .into(db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'lv1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 201,
          ),
        );
    await db
        .into(db.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'math',
            createdAt: 1,
            updatedAt: 1,
            name: 'رياضيات',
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
    await db
        .into(db.rooms)
        .insert(
          RoomsCompanion.insert(
            id: 'r1',
            createdAt: 1,
            updatedAt: 1,
            name: 'القاعة 1',
          ),
        );
    for (final (id, first) in [('s1', 'أمين'), ('s2', 'سارة')]) {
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
              levelId: const Value('lv1'),
            ),
          );
    }
  });
  if (preset != null) {
    await tester.runAsync(
      () => SettingsService(runtime.db, runtime.writer).save(preset),
    );
    await tester.pumpAndSettle();
  }
  return runtime;
}

/// ينشئ قسماً فيه حصة الأحد وتلميذ برسوم شهر فائت لم تُدفع.
Future<String> seedClass(WidgetTester tester, AppRuntime runtime) async {
  final classes = ClassService(
    runtime.db,
    runtime.writer,
    ScheduleService(runtime.db),
  );
  final fees = ClassFeeService(runtime.db, runtime.writer);
  // كتابة واحدة في كل runAsync ثم إطار: إعادة جلب الاستعلامات المتدفقة تحتاج إطاراً.
  Future<T> step<T>(Future<T> Function() write) async {
    final result = await tester.runAsync(write);
    await tester.pump();
    return result as T;
  }

  final id = await step(
    () => classes.create(
      levelId: 'lv1',
      name: 'أ',
      roomId: 'r1',
      monthlyFee: 3000,
    ),
  );
  await step(
    () => classes.addPeriod(
      classId: id,
      weekday: DateTime.sunday,
      startMinutes: 8 * 60,
      endMinutes: 9 * 60,
      subjectId: 'math',
      teacherId: 't1',
    ),
  );
  await step(() => classes.addStudent(id, 's1'));
  await step(
    () => fees.addFeePeriod(
      classId: id,
      studentId: 's1',
      fromDate: '2026-01-01',
      toDate: '2026-01-31',
      amount: 3000,
    ),
  );
  await tester.pumpAndSettle();
  return id;
}

void main() {
  appTest('مدرسة جديدة: سؤال نوعها، واختيار الأقسام يضعها مكان الأفواج', (
    tester,
  ) async {
    final runtime = await boot(tester);
    expect(find.text('أفواج الدعم'), findsWidgets);
    expect(find.byKey(const Key('kind-classes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('kind-classes')));
    await tester.pumpAndSettle();
    final settings = (await tester.runAsync(
      () => SettingsService(runtime.db, runtime.writer).load(),
    ))!;
    expect(settings.privateClassesEnabled, isTrue);
    expect(settings.supportGroupsEnabled, isFalse);
    expect(settings.featuresChosen, isTrue);
    expect(find.byKey(const Key('kind-classes')), findsNothing);
    expect(find.text('الأقسام'), findsWidgets);
    expect(find.text('أفواج الدعم'), findsNothing);
  });

  appTest('مدرسة قائمة بأفواجها: لا تُسأل ويُسجَّل اختيارها بصمت', (
    tester,
  ) async {
    final runtime = await boot(tester);
    await runDb(
      tester,
      () => runtime.db
          .into(runtime.db.groups)
          .insert(
            GroupsCompanion.insert(
              id: 'g1',
              createdAt: 1,
              updatedAt: 1,
              number: 1,
              subjectId: 'math',
              teacherId: 't1',
            ),
          ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('kind-classes')), findsNothing);
    final settings = (await tester.runAsync(
      () => SettingsService(runtime.db, runtime.writer).load(),
    ))!;
    expect(settings.featuresChosen, isTrue);
    expect(settings.supportGroupsEnabled, isTrue);
    expect(settings.privateClassesEnabled, isFalse);
  });

  appTest('العامل بلا صلاحية الإعدادات لا يُسأل عن نوع المدرسة', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const worker = TestAccount(
      id: 'u-worker',
      email: 'worker@school.local',
      password: 'worker-pass-1',
      role: UserRole.worker,
      entityId: 'w1',
      displayName: 'عامل الاستقبال',
      permissions:
          '{"students":["view","add"],"groups":["view"],"classes":["view"]}',
    );
    await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: const [worker],
      pages: adminPages,
      provisioner: FakeAccountProvisioner(),
    );
    await loginWith(tester, worker.email, worker.password);
    expect(find.byKey(const Key('kind-support')), findsNothing);
    expect(find.byKey(const Key('kind-classes')), findsNothing);
  });

  appTest('المدرسة القديمة كما هي: لا أقسام حتى تُفعَّل', (tester) async {
    await boot(tester, preset: const SchoolSettings(featuresChosen: true));
    expect(find.text('أفواج الدعم'), findsWidgets);
    expect(find.text('الأقسام'), findsNothing);
    expect(find.byKey(const Key('kind-classes')), findsNothing);
  });

  appTest('إنشاء قسم يفتح صفحته بتبويبي البرنامج والتلاميذ', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    expect(find.text('لا توجد أقسام بعد'), findsOneWidget);
    await tester.tap(find.text('إضافة قسم').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('class-name')), 'أ');
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    expect(find.text('1 متوسط - أ'), findsWidgets);
    expect(find.text('برنامج الدراسة'), findsOneWidget);
    expect(find.text('التلاميذ'), findsOneWidget);
    expect(find.textContaining('الجمعة والسبت'), findsOneWidget);
    final rows = await runDb(
      tester,
      () => runtime.db.select(runtime.db.schoolClasses).get(),
    );
    expect(rows.single.name, 'أ');
  });

  appTest('صفحة القسم: الحصة والتلميذ ورسوم متأخرة تظهر في قائمة المتأخرين', (
    tester,
  ) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    expect(find.text('1 متوسط - أ'), findsOneWidget);
    expect(find.textContaining('1 تلميذ'), findsOneWidget);
    await tester.tap(find.text('1 متوسط - أ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('رياضيات'), findsWidgets);
    await tester.tap(find.text('التلاميذ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('أمين'), findsOneWidget);
    expect(find.textContaining('سارة'), findsNothing);
    await tester.tap(find.byTooltip('رجوع').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('المتأخرون في الرسوم (1)'));
    await tester.pumpAndSettle();
    expect(find.text('المتأخرون في رسوم الأقسام'), findsOneWidget);
    expect(find.textContaining('أمين'), findsOneWidget);
    expect(id, isNotEmpty);
  });

  appTest('رزنامة البرنامج: مربع لكل حصة، وعرضه حسب مدتها', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    await runDb(
      tester,
      () =>
          ClassService(
            runtime.db,
            runtime.writer,
            ScheduleService(runtime.db),
          ).addPeriod(
            classId: id,
            weekday: DateTime.monday,
            startMinutes: 10 * 60,
            endMinutes: 12 * 60,
            subjectId: 'math',
            teacherId: 't1',
          ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 متوسط - أ'));
    await tester.pumpAndSettle();
    final squares = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('timetable-period-'),
    );
    expect(squares, findsNWidgets(2));
    final widths = [
      for (final e in squares.evaluate())
        tester.getSize(find.byWidget(e.widget)).width,
    ]..sort();
    // ساعة = 90 وساعتان = 180، ناقص الفراغ بين المربعات.
    expect(widths.last + 6, closeTo((widths.first + 6) * 2, 0.5));
    // الأوقات الفارغة مربعات يُضاف منها حصة.
    expect(
      find.byKey(const Key('timetable-empty-${DateTime.monday}-${8 * 60}')),
      findsOneWidget,
    );
  });

  /// يترك العمل الحقيقي (القاعدة وبناء PDF) يكتمل حتى يتحقق [done].
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> openStudents(WidgetTester tester) async {
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 متوسط - أ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التلاميذ'));
    await tester.pumpAndSettle();
  }

  appTest('دفع رسوم القسم يطبع الوصل، وكشف الحساب يُطبع', (tester) async {
    final presenter = FakePdfPresenter();
    final runtime = await boot(
      tester,
      preset: classesOnly,
      pdfPresenter: presenter,
    );
    await seedClass(tester, runtime);
    await openStudents(tester);
    await tester.tap(find.textContaining('أمين'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('دفع'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('class-fee-amount')), '3000');
    await tester.tap(
      find.widgetWithText(ClayButton, 'تسجيل الدفع وطباعة الوصل'),
    );
    await settle(tester, () => presenter.shown.isNotEmpty);
    expect(presenter.shown, hasLength(1));
    expect(presenter.shown.single.fileName, endsWith('-C000001.pdf'));
    expect(String.fromCharCodes(presenter.shown.single.bytes.take(5)), '%PDF-');
    await tester.pumpAndSettle();
    expect(find.text('خالص'), findsWidgets);
    await tester.tap(find.byKey(const Key('class-fee-statement')));
    await settle(tester, () => presenter.shown.length > 1);
    expect(presenter.shown, hasLength(2));
    expect(presenter.shown.last.title, startsWith('كشف حساب'));
  });

  appTest('دفعة رسوم خاطئة تُحذف بكلمة السر، ثم تُحذف الرسوم نفسها', (
    tester,
  ) async {
    final runtime = await boot(tester, preset: classesOnly);
    await seedClass(tester, runtime);
    await runDb(tester, () async {
      final fee = await runtime.db
          .select(runtime.db.classFeePeriods)
          .getSingle();
      await ClassFeeService(runtime.db, runtime.writer).pay(fee.id, 500);
    });
    await openStudents(tester);
    await tester.tap(find.textContaining('أمين'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('حذف الرسوم'), findsNothing, reason: 'دُفع منها');
    await tester.tap(find.textContaining('دُفع ${Money.format(500)}'));
    await settle(
      tester,
      () => find.byTooltip('حذف الدفعة').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حذف الدفعة'));
    await tester.pumpAndSettle();
    await confirmPassword(tester, owner.password);
    expect(
      (await runDb(
        tester,
        () => runtime.db.select(runtime.db.classFeePayments).getSingle(),
      )).deletedAt,
      isNotNull,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حذف الرسوم'));
    await tester.pumpAndSettle();
    await confirmPassword(tester, owner.password);
    expect(find.text('لا رسوم مسجلة بعد'), findsOneWidget);
  });

  appTest('توليد رسوم القسم: معاينة ثم حفظ الفترات', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    await openStudents(tester);
    await tester.tap(find.byKey(const Key('class-generate-fees')));
    await tester.pumpAndSettle();
    expect(find.text('توليد رسوم 1 متوسط - أ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('class-generate-preview')));
    await settle(
      tester,
      () => find.byKey(const Key('class-fee-preview')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('class-fee-preview')), findsOneWidget);
    expect(find.textContaining('ستُسجَّل'), findsOneWidget);
    await tester.tap(find.byKey(const Key('class-generate-save')));
    await settle(
      tester,
      () => find.byKey(const Key('class-fee-preview')).evaluate().isEmpty,
    );
    await tester.pumpAndSettle();
    final rows = await runDb(
      tester,
      () => (runtime.db.select(
        runtime.db.classFeePeriods,
      )..where((f) => f.classId.equals(id) & f.deletedAt.isNull())).get(),
    );
    expect(rows.length, greaterThan(1));
    expect(rows.every((f) => f.dueAmount == 3000), isTrue);
  });

  appTest('تذكير المتأخرين في رسوم الأقسام يضع رسالة للولي', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    await seedClass(tester, runtime);
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('المتأخرون في الرسوم (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('class-late-remind-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال التذكير'));
    List<SmsQueueRow> queued = const [];
    for (var i = 0; i < 40 && queued.isEmpty; i++) {
      queued =
          await tester.runAsync(
            () => runtime.db.select(runtime.db.smsQueue).get(),
          ) ??
          const [];
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(queued, hasLength(1));
    expect(queued.single.kind, SmsTemplateKeys.paymentReminder);
    expect(queued.single.message, contains('رسوم القسم'));
    await tester.pumpAndSettle();
    expect(find.textContaining('أُضيفت 1 رسالة'), findsOneWidget);
  });

  appTest('حصة تعويضية تظهر في البرنامج، وإلغاؤها من شاشة حضورها', (
    tester,
  ) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    var date = DateKey.of(DateTime.now().add(const Duration(days: 1)));
    while (!ClassService.studyWeekdays.contains(DateKey.weekday(date))) {
      date = DateKey.next(date);
    }
    await tester.runAsync(
      () => ClassAttendanceService(runtime.db, runtime.writer).addMakeup(
        classId: id,
        date: date,
        startMinutes: 15 * 60,
        endMinutes: 16 * 60,
        subjectId: 'math',
        teacherId: 't1',
      ),
    );
    await tester.pump();
    await tester.tap(find.text('الأقسام').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 متوسط - أ'));
    await tester.pumpAndSettle();
    final makeup = find.textContaining('$date · 15:00');
    await tester.scrollUntilVisible(
      makeup,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('تعويضية'), findsOneWidget);
    await tester.tap(makeup);
    await tester.pumpAndSettle();
    expect(find.textContaining('حصة تعويضية $date'), findsOneWidget);
    await tester.tap(find.byKey(const Key('class-session-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إلغاء الحصة').last);
    await tester.pumpAndSettle();
    expect(find.text('الحصة ملغاة'), findsOneWidget);
    expect(find.text('استعادة الحصة'), findsOneWidget);
    final sms = await tester.runAsync(
      () => runtime.db.select(runtime.db.smsQueue).get(),
    );
    expect(
      sms!.map((row) => row.kind),
      containsAll([
        SmsTemplateKeys.scheduleChange,
        SmsTemplateKeys.classCancelled,
      ]),
    );
  });

  appTest('حالة الأستاذ في الحصة: تأخره بالدقائق يُحفظ، والانعقاد بزر', (
    tester,
  ) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    final attendance = ClassAttendanceService(runtime.db, runtime.writer);
    final periodId = (await tester.runAsync(
      () => runtime.db.select(runtime.db.classPeriods).getSingle(),
    ))!.id;
    final sessionId = (await tester.runAsync(
      () => attendance.sessionFor(periodId, '2026-01-04'),
    ))!;
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/classes/$id/session/$sessionId');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('class-session-held')), findsOneWidget);
    await tester.tap(find.byKey(const Key('class-session-held')));
    await tester.pumpAndSettle();
    var session = (await tester.runAsync(
      () => runtime.db.select(runtime.db.classSessions).getSingle(),
    ))!;
    expect(session.heldAt, isNotNull);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('class-session-held')), findsNothing);

    await tester.tap(find.byKey(const Key('class-teacher-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(ClassTeacherStatus.late.label).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('class-teacher-late')), '12');
    await tester.tap(find.widgetWithText(ClayButton, 'حفظ'));
    await tester.pumpAndSettle();
    session = (await tester.runAsync(
      () => runtime.db.select(runtime.db.classSessions).getSingle(),
    ))!;
    expect(session.teacherStatus, ClassTeacherStatus.late.code);
    expect(session.teacherLateMinutes, 12);
    await tester.pumpAndSettle();
    expect(find.text('تأخر 12 دقيقة'), findsOneWidget);
  });

  appTest('أجر أستاذ القسم: كشفه في خلاص الأساتذة والدفع بوصل', (tester) async {
    final presenter = FakePdfPresenter();
    final runtime = await boot(
      tester,
      preset: classesOnly,
      pdfPresenter: presenter,
    );
    await seedClass(tester, runtime);
    final attendance = ClassAttendanceService(runtime.db, runtime.writer);
    final payouts = ClassPayoutService(runtime.db, runtime.writer);
    final periodId = (await tester.runAsync(
      () => runtime.db.select(runtime.db.classPeriods).getSingle(),
    ))!.id;
    await tester.runAsync(
      () => payouts.saveRule(
        teacherId: 't1',
        model: TeacherPayModel.perSession,
        rate: 1500,
        validFrom: '2026-01-01',
      ),
    );
    for (final date in ['2026-01-04', '2026-01-11']) {
      final session = await tester.runAsync(
        () => attendance.sessionFor(periodId, date),
      );
      await tester.runAsync(() => attendance.markHeld(session!));
    }
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/payouts');
    await tester.pumpAndSettle();
    expect(find.text('كمال'), findsOneWidget);
    expect(find.text('له ${Money.format(3000)}'), findsOneWidget);
    await tester.tap(find.text('كمال'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('class-teacher-remaining')), findsOneWidget);
    expect(find.textContaining(Money.format(3000)), findsWidgets);
    await tester.tap(find.byKey(const Key('class-teacher-pay')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('class-teacher-amount')),
      '2000',
    );
    await tester.tap(find.widgetWithText(ClayButton, 'دفع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دفع وطباعة الوصل'));
    for (var i = 0; i < 40 && presenter.shown.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(presenter.shown, hasLength(1));
    expect(presenter.shown.single.title, endsWith('-K00001'));
    final paid = await tester.runAsync(
      () => runtime.db.select(runtime.db.classTeacherPayments).getSingle(),
    );
    expect(paid!.amount, 2000);
    expect(paid.dueBefore, 3000);
    await tester.pumpAndSettle();
    expect(find.text('الباقي له ${Money.format(1000)}'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('حذف الدفعة'));
    await tester.tap(find.byTooltip('حذف الدفعة'));
    await tester.pumpAndSettle();
    await confirmPassword(tester, owner.password);
    expect(find.text('الباقي له ${Money.format(3000)}'), findsOneWidget);
  });

  appTest('قاعدة أجر من ملف الأستاذ: التحقق ثم الحفظ', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    await seedClass(tester, runtime);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/teachers/t1');
    final add = find.byKey(const Key('add-pay-rule'));
    for (var i = 0; i < 40 && find.byType(Scrollable).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      add,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('لا قاعدة أجر'), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pay-rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('اكتب المبلغ'), findsWidgets);
    await tester.enterText(find.byKey(const Key('pay-rule-rate')), '1200');
    await tester.tap(find.byKey(const Key('pay-rule-save')));
    await tester.pumpAndSettle();
    final rules = await tester.runAsync(
      () => runtime.db.select(runtime.db.teacherPayRules).get(),
    );
    expect(rules, hasLength(1));
    expect(rules!.single.rate, 1200);
    expect(rules.single.model, TeacherPayModel.perSession.code);
    await tester.pumpAndSettle();
    expect(find.text('${Money.format(1200)} للحصة'), findsOneWidget);
  });

  appTest('ملاحظات الأساتذة: تظهر للإدارة من «المزيد» وتُخفى', (tester) async {
    final runtime = await boot(tester, preset: classesOnly);
    final id = await seedClass(tester, runtime);
    await tester.runAsync(
      () => StudentNoteService(runtime.db, runtime.writer).add(
        teacherId: 't1',
        studentId: 's1',
        kind: StudentNoteKind.praise,
        body: 'مشاركة ممتازة اليوم',
        classId: id,
      ),
    );
    await openMoreEntry(tester, 'ملاحظات الأساتذة');
    expect(find.text('مشاركة ممتازة اليوم'), findsOneWidget);
    expect(find.text('كمال ← أمين بن علي'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'إخفاء'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إخفاء'));
    await tester.pumpAndSettle();
    final note = await tester.runAsync(
      () => runtime.db.select(runtime.db.studentNotes).getSingle(),
    );
    expect(note!.hiddenAt, isNotNull);
    await tester.pumpAndSettle();
    expect(find.text('مخفية'), findsWidgets);
    expect(find.widgetWithText(TextButton, 'إظهار'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'حذف'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف'));
    await tester.pumpAndSettle();
    expect(find.text('مشاركة ممتازة اليوم'), findsNothing);
  });
}
