import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/sheet_import_screen.dart';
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

final Uint8List _photo = Uint8List.fromList([1, 2, 3]);

class _FakePhotos implements PhotoSource {
  @override
  Future<Uint8List?> capture(BuildContext context) async => _photo;
}

class _FakeReader implements SheetReader {
  _FakeReader(this.reading, {this.next = const []});

  final SheetReading reading;

  /// ما تعيده الصور التالية بالترتيب (ورقات الفوج الأخرى).
  final List<SheetReading> next;
  int calls = 0;
  int sessions = -1;

  @override
  Future<SheetReading> read(
    Uint8List jpeg, {
    required String today,
    int sessions = 0,
  }) async {
    calls++;
    this.sessions = sessions;
    return calls == 1 ? reading : next[calls - 2];
  }
}

/// يفتح «إدخال من صورة ورقة الحضور» لفوج رياضيات فارغ بقارئ [reader].
Future<AppRuntime> _openImport(WidgetTester tester, SheetReader reader) async {
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [_owner],
    pages: adminPages,
    provisioner: FakeAccountProvisioner(),
    overrides: [
      sheetReaderProvider.overrideWithValue(reader),
      photoSourceProvider.overrideWithValue(_FakePhotos()),
      sheetImageCompressorProvider.overrideWithValue((raw) async => raw),
    ],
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
      startDate: DateKey.of(DateTime.now()),
    );
  });
  await tester.tap(find.text('أفواج الدعم').last);
  await tester.pumpAndSettle();
  await tapGroup(tester);
  final open = find.widgetWithText(ClayButton, 'إدخال من صورة ورقة الحضور');
  await tester.ensureVisible(open);
  await tester.tap(open);
  await tester.pumpAndSettle();
  return runtime;
}

void main() {
  appTest('فوج فارغ: صورة الورقة ← مراجعة وتصحيح ← إدخال التلاميذ والحضور', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2600);
    // الحصص الماضية قبل اليوم (أي يوم يجري فيه الاختبار): سبتان مضتا.
    final today = DateTime.now();
    final lastSaturday = today.subtract(
      Duration(days: (today.weekday - DateTime.saturday) % 7 + 7),
    );
    final first = DateKey.of(lastSaturday.subtract(const Duration(days: 7)));
    final second = DateKey.of(lastSaturday);
    final reader = _FakeReader(
      SheetReading(
        subject: 'رياضيات',
        dates: [first, second],
        students: const [
          SheetStudent(
            firstName: 'أحمد',
            lastName: 'بلقاسم',
            phone: '0550123456',
            marks: [SheetMark.present, SheetMark.absent],
            registrationPaid: true,
            // أزرق وبرتقالي في الصف نفسه: يُنبَّه المراجع.
            paidSessions: 3,
            freeSessions: 1,
          ),
          SheetStudent(
            firstName: 'سارة',
            lastName: '',
            phone: '0661234567',
            marks: [SheetMark.none, SheetMark.present],
            freeSessions: 2,
            paymentDate: '05/11',
            free: true,
          ),
        ],
      ),
    );
    final runtime = await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: const [_owner],
      pages: adminPages,
      provisioner: FakeAccountProvisioner(),
      overrides: [
        sheetReaderProvider.overrideWithValue(reader),
        photoSourceProvider.overrideWithValue(_FakePhotos()),
        sheetImageCompressorProvider.overrideWithValue((raw) async => raw),
      ],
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
        startDate: first,
      );
    });
    await tester.tap(find.text('أفواج الدعم').last);
    await tester.pumpAndSettle();
    await tapGroup(tester);

    final open = find.widgetWithText(ClayButton, 'إدخال من صورة ورقة الحضور');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'تصوير الورقة'));
    await tester.pumpAndSettle();

    expect(reader.calls, 1);
    // عدد حصص الورقة أكبر الخانات الزرقاء في سطر واحد (3 عند أحمد) لا عدد حصص الفوج المبرمجة، ولو
    // كانت التواريخ المقروءة أقل (آخر عمود مظلل دون تاريخ لأنه لم يحن).
    expect(reader.sessions, 0, reason: 'لا يُرسل عدد حصص الفوج');
    final more = find.byKey(const ValueKey('sheet-paid-more'));
    expect(tester.widget<IconButton>(more).onPressed, isNull);
    expect(find.text('الحصة 3 · لم تحن'), findsNWidgets(2));
    expect(find.text('الحصة 4 · لم تحن'), findsNothing);
    expect(find.textContaining('و3 حصة'), findsOneWidget);
    expect(find.textContaining('قُرئ 2 تلميذاً'), findsOneWidget);
    expect(find.textContaining('حصص مجانية: 2'), findsOneWidget);
    expect(find.textContaining('تاريخ الدفع: 05/11'), findsOneWidget);
    expect(find.byKey(const ValueKey('sheet-mixed-shading')), findsOneWidget);
    expect(find.text('مجاني'), findsNWidgets(2));
    expect(
      find.text('حصص مدفوعة (المظللة بالأزرق)'),
      findsOneWidget,
      reason: 'المجانية لا حصص مدفوعة لها',
    );

    // لقب سارة ناقص: لا إدخال قبل تصحيحه.
    await tester.tap(find.widgetWithText(ClayButton, 'إدخال 2 تلميذ'));
    await tester.pumpAndSettle();
    expect(find.text('أدخل الاسم واللقب'), findsOneWidget);
    // سبب عدم الإدخال ظاهر قرب الزر لا على البطاقة وحدها.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sheet-save-error')),
        matching: find.textContaining('صحّح 1 من التلاميذ'),
      ),
      findsOneWidget,
    );
    final saraLast = find.descendant(
      of: find.widgetWithText(ClayTextField, 'اللقب').at(1),
      matching: find.byType(TextField),
    );
    await tester.enterText(saraLast, 'مراد');
    await tester.tap(find.widgetWithText(ClayButton, 'إدخال 2 تلميذ'));
    await tester.pumpAndSettle();

    expect(find.textContaining('أُضيف 2 تلميذاً'), findsOneWidget);
    expect(find.textContaining('سُجِّلت 2 حصة'), findsOneWidget);
    final students = await runDb(tester, () => db.select(db.students).get());
    expect(
      students.map((s) => s.lastName),
      unorderedEquals(['بلقاسم', 'مراد']),
    );
    final marks = await runDb(tester, () => db.select(db.attendance).get());
    expect(marks, hasLength(3), reason: 'سارة لم تكن منتسبة في الأولى');
    final links = await runDb(tester, () => db.select(db.groupStudents).get());
    final sara = students.singleWhere((s) => s.lastName == 'مراد');
    expect(
      links.singleWhere((l) => l.studentId == sara.id).discountType,
      DiscountType.exempt.code,
      reason: 'المجانية تُضاف معفاة',
    );
  });

  appTest('فوج في ورقتين: صورة بعد صورة، والكل يُراجع ويُدخل معاً', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2600);
    List<SheetStudent> page(int from, int count) => [
      for (var i = from; i < from + count; i++)
        SheetStudent(
          firstName: 'تلميذ',
          // آخرهم بلا لقب: خطأ في الصفحة الأخيرة من المراجعة.
          lastName: i == 99 ? '' : 'رقم $i',
          phone: '',
          marks: const [],
        ),
    ];
    final reader = _FakeReader(
      SheetReading(dates: const [], students: page(0, SheetReading.photoLimit)),
      next: [SheetReading(dates: const [], students: page(80, 20))],
    );
    final runtime = await _openImport(tester, reader);
    final take = find.widgetWithText(ClayButton, 'تصوير الورقة');
    await tester.tap(take);
    await tester.pumpAndSettle();
    // الصورة بلغت أقصى ما يُقرأ منها: يُقال ذلك بدل أن يضيع الباقي بصمت.
    expect(find.byKey(const ValueKey('sheet-may-be-cut')), findsOneWidget);
    expect(find.text('التلاميذ 1 إلى 40 من 80'), findsNWidgets(2));

    // تصحيح في المراجعة يبقى بعد إضافة الورقة الثانية.
    await tester.enterText(
      find
          .descendant(
            of: find.widgetWithText(ClayTextField, 'اللقب').first,
            matching: find.byType(TextField),
          )
          .first,
      'المصحَّح',
    );
    final add = find.byKey(const ValueKey('sheet-add-page'));
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'رجوع'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ClayButton, 'إدخال 80 تلميذ'), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(take);
    await tester.pumpAndSettle();
    expect(reader.calls, 2);
    expect(find.byKey(const ValueKey('sheet-may-be-cut')), findsNothing);
    expect(find.text('التلاميذ 81 إلى 100 من 100'), findsNWidgets(2));

    // الإدخال يعود إلى صفحة الخطأ ولو كانت غيرها معروضة.
    await tester.tap(find.byKey(const ValueKey('sheet-page-previous')).first);
    await tester.pumpAndSettle();
    expect(find.text('التلاميذ 41 إلى 80 من 100'), findsNWidgets(2));
    final save = find.widgetWithText(ClayButton, 'إدخال 100 تلميذ');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('أدخل الاسم واللقب'), findsOneWidget);
    await tester.enterText(
      find
          .descendant(
            of: find.widgetWithText(ClayTextField, 'اللقب').last,
            matching: find.byType(TextField),
          )
          .first,
      'رقم 99',
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.textContaining('أُضيف 100 تلميذاً'), findsOneWidget);
    final students = await runDb(
      tester,
      () => runtime.db.select(runtime.db.students).get(),
    );
    expect(students, hasLength(100));
    expect(students.map((s) => s.lastName), contains('المصحَّح'));
  });

  appTest('المطوّر أوقف الإدخال من الورقة لهذه المدرسة: لا يظهر زرّه', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2600);
    final runtime = await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: const [_owner],
      pages: adminPages,
      provisioner: FakeAccountProvisioner(),
      overrides: [
        schoolFeatureSwitchesProvider.overrideWithValue(
          const SchoolFeatureSwitches({'sheet_import': false}),
        ),
      ],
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
        startDate: DateKey.of(DateTime.now()),
      );
    });
    await tester.tap(find.text('أفواج الدعم').last);
    await tester.pumpAndSettle();
    await tapGroup(tester);
    expect(find.text('إضافة تلاميذ مسجَّلين'), findsOneWidget);
    expect(find.text('إدخال من صورة ورقة الحضور'), findsNothing);
  });
}
