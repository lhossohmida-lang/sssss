import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'group_details_screen_test.dart' hide main;
import 'groups_screens_test.dart' show owner;

void main() {
  appTest('المدير يغيّر حضور تلميذ في حصة مضت من الشبكة، ولو كانت مغلقة', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final sessions = await runDb(
      tester,
      () => (db.select(
        db.sessions,
      )..orderBy([(s) => OrderingTerm(expression: s.date)])).get(),
    );
    // تُغلق الحصة الثانية (غياب سمير فيها) فيبقى تغييرها ممكناً.
    await runDb(
      tester,
      () => (db.update(db.sessions)..where((s) => s.id.equals(sessions[1].id)))
          .write(const SessionsCompanion(closedAt: Value(1))),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('اضغط خانة تلميذ لتغيير حضوره'), findsOneWidget);
    // خانة سمير في الحصة الثانية (غيابه).
    await tester.tap(find.byKey(ValueKey('grid-cell-${sessions[1].id}-s1')));
    await tester.pumpAndSettle();
    expect(find.text('الحالي'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('حاضر'),
      ),
    );
    await tester.pumpAndSettle();
    final row = await runDb(
      tester,
      () =>
          (db.select(db.attendance)..where(
                (a) =>
                    a.sessionId.equals(sessions[1].id) &
                    a.studentId.equals('s1'),
              ))
              .getSingle(),
    );
    expect(row.status, AttendanceStatus.present.code);
    expect(find.text('سمير بن علي: حاضر'), findsOneWidget);
  });

  appTest('وقت دخول الحاضر يُكتب من خانته ويظهر فوق علامته، ثم يُصحَّح', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final sessions = await runDb(
      tester,
      () => (db.select(
        db.sessions,
      )..orderBy([(s) => OrderingTerm(expression: s.date)])).get(),
    );
    final cell = find.byKey(ValueKey('grid-cell-${sessions[0].id}-s1'));
    final tile = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('وقت الدخول'),
    );
    Future<AttendanceRow> row() => runDb(
      tester,
      () =>
          (db.select(db.attendance)..where(
                (a) =>
                    a.sessionId.equals(sessions[0].id) &
                    a.studentId.equals('s1'),
              ))
              .getSingle(),
    );
    Future<void> openPicker() async {
      await tester.ensureVisible(cell);
      await tester.tap(cell);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    Future<void> chooseMinute(String minute) async {
      await tester.tap(
        find.descendant(
          of: find
              .ancestor(of: find.text('الدقيقة'), matching: find.byType(Column))
              .first,
          matching: find.byWidgetPredicate((w) => w is DropdownButton),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(minute).last);
      await tester.pumpAndSettle();
    }

    // الإلغاء لا يكتب شيئاً. ويبدأ الاختيار من وقت بداية الحصة.
    await openPicker();
    expect(find.text('10'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'إلغاء'));
    await tester.pumpAndSettle();
    expect((await row()).scannedAt, isNull);

    await openPicker();
    await chooseMinute('07');
    await tester.tap(find.widgetWithText(ClayButton, 'تأكيد'));
    await tester.pumpAndSettle();
    var saved = await row();
    // في يوم الحصة نفسه، ولو كُتب بعده.
    expect(
      saved.scannedAt,
      DateTime(2026, 11, 7, 10, 7).millisecondsSinceEpoch,
    );
    expect(saved.status, AttendanceStatus.present.code);
    expect(saved.method, AttendanceMethod.manual.code);
    expect(find.text('سمير بن علي: دخل 10:07'), findsOneWidget);
    expect(
      find.descendant(of: cell, matching: find.text('10:07')),
      findsOneWidget,
    );

    // التصحيح يبدأ من الوقت المسجَّل بدقيقته.
    await openPicker();
    expect(find.text('07'), findsOneWidget);
    await chooseMinute('09');
    await tester.tap(find.widgetWithText(ClayButton, 'تأكيد'));
    await tester.pumpAndSettle();
    saved = await row();
    expect(
      saved.scannedAt,
      DateTime(2026, 11, 7, 10, 9).millisecondsSinceEpoch,
    );
  });

  appTest('«وقت الدخول» للحاضر وحده', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final sessions = await runDb(
      tester,
      () => (runtime.db.select(
        runtime.db.sessions,
      )..orderBy([(s) => OrderingTerm(expression: s.date)])).get(),
    );
    // غائب، وبرخصة، وبلا تسجيل.
    for (final i in [1, 2, 3]) {
      final cell = find.byKey(ValueKey('grid-cell-${sessions[i].id}-s1'));
      await tester.ensureVisible(cell);
      await tester.tap(cell);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('وقت الدخول'), findsNothing);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
    }
  });

  appTest('ورقة الخانة على هاتف صغير وخط كبير: لا تجاوز، وزر الدفع يُبلغ', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final first = await runDb(
      tester,
      () =>
          (runtime.db.select(runtime.db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    final cell = find.byKey(ValueKey('grid-cell-${first.id}-s1'));
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(360, 460);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final pay = find.widgetWithText(ClayButton, 'دفع هذه الحصة');
    await tester.ensureVisible(pay);
    await tester.pumpAndSettle();
    await tester.tap(pay);
    await tester.pumpAndSettle();
    expect(
      await runDb(tester, () => runtime.db.select(runtime.db.payments).get()),
      hasLength(1),
    );
  });

  appTest('عنوان حصة مضت يفتح ورقة حضورها', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final first = await runDb(
      tester,
      () =>
          (runtime.db.select(runtime.db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    await tester.tap(find.byKey(ValueKey('grid-session-${first.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('حاضر 2 · غائب 0'), findsOneWidget);
  });

  appTest('دفع حصة من خانة التلميذ في الشبكة', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final first = await runDb(
      tester,
      () =>
          (db.select(db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    final cell = find.byKey(ValueKey('grid-cell-${first.id}-s1'));
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'دفع هذه الحصة'));
    await tester.pumpAndSettle();
    final paid = await runDb(tester, () => db.select(db.payments).get());
    expect(paid, hasLength(1));
    expect(paid.single.studentId, 's1');
    expect(find.textContaining('دُفعت حصة'), findsOneWidget);
  });

  appTest('خانة الدفع تتلوّن فور الدفع ثم تعود فور إلغائه', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final first = await runDb(
      tester,
      () =>
          (db.select(db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    // حق الأستاذ وحق المدرسة ظاهران في صفحة الفوج، وعن كل تلميذ.
    expect(find.text('حق الأستاذ'), findsOneWidget);
    expect(find.text('حق المدرسة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('group-money-details')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('group-money-per-student')),
      findsOneWidget,
    );
    expect(find.textContaining('للمدرسة'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('group-money-details')));
    await tester.pumpAndSettle();
    final cell = find.byKey(ValueKey('grid-cell-${first.id}-s1'));
    bool paidNow() => tester
        .widgetList<Semantics>(
          find.descendant(of: cell, matching: find.byType(Semantics)),
        )
        .any((s) => (s.properties.label ?? '').contains('مدفوعة'));
    expect(paidNow(), isFalse);
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'دفع هذه الحصة'));
    await tester.pumpAndSettle();
    expect(paidNow(), isTrue);
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إلغاء دفع هذه الحصة'));
    await tester.pumpAndSettle();
    await confirmPassword(tester, owner.password, confirm: 'حذف نهائي');
    expect(paidNow(), isFalse);
  });

  appTest('ورقة الحصة: حذف حضورها كله بعد التأكيد', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final first = await runDb(
      tester,
      () =>
          (db.select(db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    await tester.tap(find.byKey(ValueKey('grid-session-${first.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف حضور الحصة'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف الحضور'));
    await tester.pumpAndSettle();
    final left = await runDb(
      tester,
      () =>
          (db.select(db.attendance)..where(
                (a) => a.sessionId.equals(first.id) & a.deletedAt.isNull(),
              ))
              .get(),
    );
    expect(left, isEmpty);
    expect(find.textContaining('بلا تسجيل 2'), findsOneWidget);
  });

  appTest('الضغط الثاني على دفع الحصة يلغي دفعها', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    final first = await runDb(
      tester,
      () =>
          (db.select(db.sessions)
                ..orderBy([(s) => OrderingTerm(expression: s.date)])
                ..limit(1))
              .getSingle(),
    );
    final cell = find.byKey(ValueKey('grid-cell-${first.id}-s1'));
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'دفع هذه الحصة'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إلغاء دفع هذه الحصة'));
    await tester.pumpAndSettle();
    // لا يُحذف شيء قبل كلمة السر الصحيحة.
    await confirmPassword(tester, 'خطأ', confirm: 'حذف نهائي');
    expect(find.text('كلمة السر الحالية غير صحيحة'), findsOneWidget);
    expect(
      await runDb(tester, () => db.select(db.payments).get()),
      hasLength(1),
    );
    await confirmPassword(tester, owner.password, confirm: 'حذف نهائي');
    final paid = await runDb(tester, () => db.select(db.payments).get());
    // محوٌ نهائي لا إخفاء.
    expect(paid, isEmpty);
  });

  appTest('حذف حضور الفوج كله من الشبكة', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    final runtime = await openDetails(tester);
    await tester.pumpAndSettle();
    final db = runtime.db;
    await tester.ensureVisible(
      find.widgetWithText(ClayButton, 'حذف حضور الفوج'),
    );
    await tester.tap(find.widgetWithText(ClayButton, 'حذف حضور الفوج'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'كل الدورات'));
    await tester.pumpAndSettle();
    final left = await runDb(
      tester,
      () =>
          (db.select(db.attendance)..where((a) => a.deletedAt.isNull())).get(),
    );
    expect(left, isEmpty);
  });

  appTest('ورقة الفوج من «دفع الأستاذ» (R12): الحضور وما يأخذه الأستاذ', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    final presenter = FakePdfPresenter();
    await openDetails(tester, pdfPresenter: presenter);
    await tester.pumpAndSettle();
    final button = find.widgetWithText(ClayButton, 'دفع الأستاذ');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'ورقة الفوج (طباعة)'));
    await tester.pumpAndSettle();
    expect(presenter.shown, hasLength(1));
    expect(presenter.shown.single.fileName, 'group-1-cycle-1.pdf');
    expect(String.fromCharCodes(presenter.shown.single.bytes.take(5)), '%PDF-');
  });

  appTest('R23: «طباعة الحضور» تعرض معاينة الشهر المعروض', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    final presenter = FakePdfPresenter();
    await openDetails(tester, pdfPresenter: presenter);
    await tester.pumpAndSettle();
    final button = find.text('طباعة الحضور');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(presenter.shown.single.fileName, 'group-1-cycle-1.pdf');
  });

  group('R2–R5: تواريخ الحصص والأشهر من صفحة الفوج', () {
    Future<List<SessionRow>> liveSessions(AppRuntime runtime) {
      final db = runtime.db;
      return (db.select(db.sessions)
            ..where((s) => s.deletedAt.isNull())
            ..orderBy([(s) => OrderingTerm(expression: s.date)]))
          .get();
    }

    /// يختار اليوم [day] من الشهر المعروض في نافذة التاريخ ثم «حسناً».
    Future<void> pickDay(WidgetTester tester, String day) async {
      final picker = find.byType(DatePickerDialog);
      expect(picker, findsOneWidget);
      await tester.tap(find.descendant(of: picker, matching: find.text(day)));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: picker, matching: find.byType(TextButton)).last,
      );
      await tester.pumpAndSettle();
    }

    appTest('R2/R3: تاريخ الحصة في رأس عمودها يُغيَّر وتتحرك ما بعدها', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1400);
      final runtime = await openDetails(tester);
      await tester.pumpAndSettle();
      final before = await runDb(tester, () => liveSessions(runtime));
      // الحصة الثانية (14/11) تتأخر أسبوعاً: كل ما بعدها يتأخر أسبوعاً حسب أيام الفوج.
      await tester.tap(find.byKey(ValueKey('grid-date-${before[1].id}')));
      await tester.pumpAndSettle();
      await pickDay(tester, '21');
      expect(find.textContaining('14/11 ← 21/11'), findsOneWidget);
      expect(find.textContaining('21/11 ← 28/11'), findsOneWidget);
      await tester.tap(find.text('تغيير التاريخ'));
      await tester.pumpAndSettle();
      final after = await runDb(tester, () => liveSessions(runtime));
      expect(
        [for (final s in after.take(3)) s.date],
        ['2026-11-07', '2026-11-21', '2026-11-28'],
      );
      expect(after, hasLength(before.length));
      // رقم الحصة ما زال يفتح ورقة حضورها.
      expect(
        find.byKey(ValueKey('grid-session-${after[1].id}')),
        findsOneWidget,
      );
    });

    appTest('R4: زر «تاريخ أول حصة» يغيّر أول حصة وتتحرك الدورة معها', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1400);
      final runtime = await openDetails(tester);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('تاريخ أول حصة'));
      await tester.tap(find.text('تاريخ أول حصة'));
      await tester.pumpAndSettle();
      await pickDay(tester, '14');
      expect(find.textContaining('07/11 ← 14/11'), findsOneWidget);
      await tester.tap(find.text('تغيير التاريخ'));
      await tester.pumpAndSettle();
      final after = await runDb(tester, () => liveSessions(runtime));
      expect(after.first.date, '2026-11-14');
      expect(after[1].date, '2026-11-21');
    });

    appTest('R26: الدورة القادمة بمواعيدها المتوقَّعة، ويُسجَّل فيها غياب', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1400);
      final runtime = await openDetails(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cycle-chip-2')), findsOneWidget);
      await tester.tap(find.byTooltip('الدورة التالية'));
      await tester.pumpAndSettle();
      expect(find.text('الدورة 2 (لم تبدأ)'), findsOneWidget);
      expect(find.textContaining('شهر لم يبدأ بعد'), findsOneWidget);
      // الدورة 1: ثمانية أسابيع من 07/11 إلى 26/12؛ الثانية تبدأ 02/01.
      expect(find.text('02/01'), findsOneWidget);
      Finder keyed(String prefix) => find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(prefix),
      );
      // لا تواريخ تُغيَّر في شهر لم يبدأ.
      expect(keyed('grid-date-'), findsNothing);
      await tester.tap(keyed('grid-cell-').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('غائب'),
        ),
      );
      await tester.pumpAndSettle();
      final db = runtime.db;
      final future = await runDb(
        tester,
        () => (db.select(
          db.sessions,
        )..where((s) => s.cycleNumber.equals(2))).get(),
      );
      expect(future, isNotEmpty);
      final marks = await runDb(
        tester,
        () =>
            (db.select(db.attendance)..where(
                  (a) => a.sessionId.isIn([for (final s in future) s.id]),
                ))
                .get(),
      );
      expect(marks.single.status, AttendanceStatus.absent.code);
      // ويعود إلى الحالية من الرزنامة.
      await tester.tap(find.byKey(const ValueKey('cycle-chip-1')));
      await tester.pumpAndSettle();
      expect(find.text('الدورة 1 (الحالية)'), findsOneWidget);
    });
  });
}
