import 'package:admin/admin_tabs.dart';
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
}
