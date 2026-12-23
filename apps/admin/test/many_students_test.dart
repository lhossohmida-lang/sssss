import 'package:admin/screens/student_picker.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'classes_screens_test.dart' as classes_test;
import 'group_students_test.dart' as group_test;
import 'payments_screens_test.dart' as payments_test;

/// «يمكن في الأفواج والأقسام أن أضيف عدد غير محدود من تلاميذ» (طلب صاحب المشروع): الاختيار يبلغ آخر تلميذ في
/// المدرسة، و«تحديد الكل» يأخذهم كلهم لا الصفحة الظاهرة، والإضافة دفعة واحدة إلى الفوج والقسم والحصة.
void main() {
  const count = 230;

  /// تلاميذ «تلميذ 000» إلى «تلميذ 229» مرتبون باللقب؛ أول ثلاثين منهم في السنة [levelId].
  Future<void> seed(
    WidgetTester tester,
    AppRuntime runtime, {
    String? levelId,
  }) => runDb(
    tester,
    () => runtime.db.batch(
      (b) => b.insertAll(runtime.db.students, [
        for (var i = 0; i < count; i++)
          StudentsCompanion.insert(
            id: 'many$i',
            createdAt: 1,
            updatedAt: 1,
            firstName: 'تلميذ',
            lastName: 'ي${'$i'.padLeft(3, '0')}',
            parentPhone: '0550123456',
            qrCode: 'S-many$i',
            levelId: Value(i < 30 ? levelId : null),
          ),
      ]),
    ),
  );

  String nameOf(int i) => 'تلميذ ي${'$i'.padLeft(3, '0')}';

  /// يمرّر قائمة الاختيار حتى آخرها، وتُقرأ صفحاتها في الطريق.
  Future<void> scrollToEnd(WidgetTester tester) async {
    final list = find.descendant(
      of: find.byType(PagedStudentList),
      matching: find.byType(Scrollable),
    );
    double? before;
    for (var i = 0; i < 20; i++) {
      final position = tester.state<ScrollableState>(list.first).position;
      if (before == position.maxScrollExtent) break;
      before = position.maxScrollExtent;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
  }

  Finder selectAll() => find.byKey(const ValueKey('picker-select-all'));

  group('الفوج', () {
    Future<AppRuntime> openPicker(WidgetTester tester) async {
      final page = await group_test.openGroupPage(tester);
      await seed(tester, page.runtime);
      await tester.pumpAndSettle();
      final open = find.widgetWithText(ClayButton, 'إضافة تلاميذ مسجَّلين');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      return page.runtime;
    }

    appTest('القائمة تبلغ آخر تلميذ بالتمرير ويُختار', (tester) async {
      await openPicker(tester);
      expect(find.text(nameOf(0)), findsOneWidget);
      expect(find.text(nameOf(count - 1)), findsNothing);
      await scrollToEnd(tester);
      expect(find.text(nameOf(count - 1)), findsOneWidget);
      await tester.tap(find.text(nameOf(count - 1)));
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: 1'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'إضافة (1)'), findsOneWidget);
    });

    appTest('«تحديد الكل» يأخذ الكل لا الظاهر، والإضافة دفعة واحدة', (
      tester,
    ) async {
      final runtime = await openPicker(tester);
      await tester.tap(selectAll());
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: $count'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'إضافة ($count)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تلقائياً (التالية لما انعقد)'));
      await tester.pumpAndSettle();
      expect(find.text('أُضيف $count تلميذاً إلى الفوج'), findsOneWidget);
      expect(find.textContaining('جارٍ إضافة'), findsNothing);
      final rows = await runDb(
        tester,
        () => runtime.db.select(runtime.db.groupStudents).get(),
      );
      expect({for (final r in rows) r.studentId}, hasLength(count));
      // والشبكة تعرضهم دون أن تبني كل أسطرهم.
      await tester.pumpAndSettle();
      expect(find.textContaining('تلميذ ي').evaluate().length, lessThan(100));
      // وفي المرة التالية لا يُعرض من صار في الفوج.
      final open = find.widgetWithText(ClayButton, 'إضافة تلاميذ مسجَّلين');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('لا تلاميذ للإضافة'), findsOneWidget);
    });

    appTest('«تحديد الكل» مع البحث يأخذ المطابقين وحدهم ويزيد على المحدَّد', (
      tester,
    ) async {
      await openPicker(tester);
      final search = find.descendant(
        of: find.widgetWithText(
          ClayTextField,
          'ابحث بالاسم أو اللقب أو هاتف الوليّ',
        ),
        matching: find.byType(TextField),
      );
      await tester.enterText(search.last, 'ي1');
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      await tester.tap(selectAll());
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: 100'), findsOneWidget);
      await tester.enterText(search.last, 'ي22');
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      await tester.tap(selectAll());
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: 110'), findsOneWidget);
      await tester.tap(find.text('إلغاء التحديد'));
      await tester.pumpAndSettle();
      expect(find.text('اضغط على تلميذ لتحديده'), findsOneWidget);
    });
  });

  group('القسم', () {
    Future<(AppRuntime, String)> openClass(WidgetTester tester) async {
      final runtime = await classes_test.boot(
        tester,
        preset: classes_test.classesOnly,
        size: const Size(1000, 1200),
      );
      final id = await classes_test.seedClass(tester, runtime);
      await seed(tester, runtime, levelId: 'lv1');
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .go('/classes/$id');
      await tester.pumpAndSettle();
      await tester.tap(find.text('التلاميذ').last);
      await tester.pumpAndSettle();
      return (runtime, id);
    }

    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.text('إضافة تلميذ').last);
      await tester.pumpAndSettle();
    }

    appTest('كل تلاميذ المدرسة إلى القسم دفعة واحدة، ومن في غيره بسببه', (
      tester,
    ) async {
      final (runtime, id) = await openClass(tester);
      await runDb(tester, () async {
        final classes = ClassService(
          runtime.db,
          runtime.writer,
          ScheduleService(runtime.db),
        );
        final other = await classes.create(levelId: 'lv1', name: 'ب');
        await classes.addStudent(other, 'many7');
      });
      await openPicker(tester);
      expect(find.text('أمين بن علي'), findsNWidgets(1), reason: 'في القسم');
      await tester.tap(selectAll());
      await tester.pumpAndSettle();
      // 230 وسارة؛ وأمين في القسم أصلاً.
      expect(find.text('المحدَّد: ${count + 1}'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'إضافة (${count + 1})'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('أُضيف $count تلميذاً إلى القسم'),
        findsOneWidget,
      );
      expect(find.textContaining('${nameOf(7)} (التلميذ في القسم'), findsOne);
      final rows = await runDb(
        tester,
        () => (runtime.db.select(
          runtime.db.classStudents,
        )..where((r) => r.classId.equals(id))).get(),
      );
      expect(rows, hasLength(count + 1));
    });

    appTest('السنة تحصر القائمة و«تحديد الكل»', (tester) async {
      await openClass(tester);
      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('picker-year')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 متوسط').last);
      await tester.pumpAndSettle();
      await tester.tap(selectAll());
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: 31'), findsOneWidget);
      // بُدّلت السنة: من حُدّد يبقى، ويُذكر أنه ليس في هذه القائمة.
      await tester.tap(find.byKey(const ValueKey('picker-year')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('بلا سنة').last);
      await tester.pumpAndSettle();
      expect(find.text('المحدَّد: 31، منهم 31 من سنة أخرى'), findsOneWidget);
    });

    appTest('على هاتف صغير: السنة تحت البحث بعرض كامل، والنتائج تظهر فوق '
        'لوحة المفاتيح', (tester) async {
      await openClass(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      await openPicker(tester);
      final year = tester.getSize(find.byKey(const ValueKey('picker-year')));
      expect(year.width, greaterThan(250));
      expect(selectAll(), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.pumpAndSettle();
      expect(selectAll(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    appTest('توليد رسوم قسم كبير: قائمة محدودة الارتفاع، وتحديد الكل وإلغاؤه', (
      tester,
    ) async {
      final (runtime, id) = await openClass(tester);
      await runDb(
        tester,
        () => ClassService(
          runtime.db,
          runtime.writer,
          ScheduleService(runtime.db),
        ).addStudents(id, [for (var i = 0; i < count; i++) 'many$i']),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('class-generate-fees')));
      await tester.pumpAndSettle();
      const all = count + 1;
      expect(find.text('التلاميذ ($all من $all)'), findsOneWidget);
      final dialog = find.byType(ClayDialog);
      expect(
        find.descendant(of: dialog, matching: find.byType(ClayCheckbox)),
        findsAtLeast(3),
      );
      expect(
        find
            .descendant(of: dialog, matching: find.byType(ClayCheckbox))
            .evaluate()
            .length,
        lessThan(60),
      );
      final toggle = find.byKey(const Key('class-generate-toggle-all'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('التلاميذ (0 من $all)'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('التلاميذ ($all من $all)'), findsOneWidget);
    });
  });

  appTest('استمارة الدفع: التلميذ بعد أول ثلاثين يُبلغ بالتمرير ويُختار', (
    tester,
  ) async {
    final runtime = await payments_test.openPayments(tester);
    await seed(tester, runtime);
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/payments/new');
    await tester.pumpAndSettle();
    await scrollToEnd(tester);
    final last = find.text(nameOf(count - 1));
    expect(last, findsOneWidget);
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.text(nameOf(count - 1)), findsOneWidget);
    expect(find.byType(PagedStudentList), findsNothing);
  });
}
