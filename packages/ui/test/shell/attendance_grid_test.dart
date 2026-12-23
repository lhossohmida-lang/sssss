import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import '../support/golden_support.dart';

SessionRow _session(
  String id,
  String date, {
  int? number,
  int start = 600,
  SessionStatus status = SessionStatus.normal,
}) => SessionRow(
  id: id,
  createdAt: 1,
  updatedAt: 1,
  groupId: 'g1',
  cycleNumber: 1,
  sessionNumber: number,
  date: date,
  startMinutes: start,
  endMinutes: start + 90,
  status: status.code,
);

int _at(int day, int hour, int minute) =>
    DateTime(2026, 11, day, hour, minute).millisecondsSinceEpoch;

/// شبكة فيها حصة عادية وثانية بوقت آخر، ومراجعة، وملغاة.
GroupGrid _grid({int cycle = 1}) => GroupGrid(
  group: const GroupRow(
    id: 'g1',
    createdAt: 1,
    updatedAt: 1,
    number: 1,
    subjectId: 'sub',
    teacherId: 't1',
    sessionsPerCycle: 4,
    currentCycleNumber: 1,
    monthlyPrice: 2000,
    isReview: false,
    payModel: 'perStudent',
  ),
  cycleNumber: cycle,
  sessions: [
    _session('a', '2026-11-07', number: 1),
    _session('b', '2026-11-10', number: 2, start: 990),
    _session('x', '2026-11-14', start: 615, status: SessionStatus.cancelled),
  ],
  reviewSessions: [_session('r', '2026-11-12', start: 840)],
  students: [
    GridStudent(
      studentId: 's1',
      name: 'سمير بن علي',
      cells: const {
        'a': AttendanceStatus.present,
        'b': AttendanceStatus.present,
        'r': AttendanceStatus.present,
      },
      leftGroup: false,
      reviewSessionIds: const {'r'},
      coveredSessions: 1,
      enteredAt: {'a': _at(7, 10, 7), 'r': _at(12, 13, 55)},
    ),
    const GridStudent(
      studentId: 's2',
      name: 'نور الهدى بن عبد الرحمن',
      cells: {'a': AttendanceStatus.absent},
      leftGroup: false,
    ),
  ],
);

Future<void> _show(
  WidgetTester tester, {
  GroupGrid? grid,
  double width = 360,
  double textScale = 1.3,
  GridCellTap? onCellTap,
  GridSessionTap? onSessionTap,
  GridSessionTap? onDateTap,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        groupGridProvider.overrideWith(
          (ref, key) => Stream.value(grid ?? _grid()),
        ),
        groupCycleSpansProvider.overrideWith((ref, id) => Stream.value([])),
      ],
      child: ClayApp(
        app: AppIdentity.admin,
        home: Scaffold(
          body: GroupGridView(
            groupId: 'g1',
            onCellTap: onCellTap,
            onSessionTap: onSessionTap,
            onDateTap: onDateTap,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _cell(String session, String student) =>
    find.byKey(ValueKey('grid-cell-$session-$student'));

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

void main() {
  setUpAll(setUpGoldens);

  for (final (width, scale) in [(360.0, 1.3), (360.0, 1.0), (1200.0, 1.0)]) {
    appTest('الوقتان في مكانهما بلا تجاوز: عرض $width وخط $scale', (
      tester,
    ) async {
      await _show(
        tester,
        width: width,
        textScale: scale,
        onCellTap: (_, _) {},
        onSessionTap: (_) {},
        onDateTap: (_) {},
      );
      expect(tester.takeException(), isNull);

      // الرأس: وقت البداية ثم الرقم ثم التاريخ، في عمود واحد.
      final start = tester.getRect(find.text('10:00'));
      final number = tester.getRect(
        _in(
          find.byKey(const ValueKey('grid-session-a')),
          find.byType(RichText),
        ),
      );
      final date = tester.getRect(find.text('07/11'));
      expect(start.bottom, lessThanOrEqualTo(number.top));
      expect(number.bottom, lessThanOrEqualTo(date.top));
      expect(start.center.dx, moreOrLessEquals(number.center.dx, epsilon: 1));
      expect(start.width, lessThanOrEqualTo(AttendanceGridTable.cellWidth));

      // الخانة: وقت الدخول فوق المربع وداخل خانته.
      final cell = _cell('a', 's1');
      final entered = tester.getRect(_in(cell, find.text('10:07')));
      final box = tester.getRect(
        find
            .ancestor(
              of: _in(cell, find.byIcon(ClayIcons.check)),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(entered.bottom, lessThanOrEqualTo(box.top));
      expect(box.top - entered.bottom, lessThan(4));
      expect(entered.center.dx, moreOrLessEquals(box.center.dx, epsilon: 1));
      final row = tester.getRect(cell);
      expect(entered.top, greaterThanOrEqualTo(row.top));
      expect(box.bottom, lessThanOrEqualTo(row.bottom));
    });
  }

  appTest('حصص المراجعة بوقتها، والملغاة بلا وقت', (tester) async {
    await _show(tester, width: 900, textScale: 1);
    expect(find.text('16:30'), findsOneWidget);
    expect(find.text('14:00'), findsOneWidget);
    expect(find.text('13:55'), findsOneWidget);
    expect(find.text('10:15'), findsNothing);
    // الأرقام والتواريخ في سطر واحد في كل الأعمدة، ومنها الملغاة.
    final top = tester.getTopLeft(find.text('07/11')).dy;
    for (final date in ['10/11', '12/11', '14/11']) {
      expect(tester.getTopLeft(find.text(date)).dy, moreOrLessEquals(top));
    }
  });

  appTest('خانة بلا وقت تحفظ مكانها: علامات الصف على خط واحد', (tester) async {
    await _show(tester, width: 900, textScale: 1, onCellTap: (_, _) {});
    final timed = tester.getCenter(
      _in(_cell('a', 's1'), find.byIcon(ClayIcons.check)),
    );
    final untimed = _cell('b', 's1');
    expect(_in(untimed, find.textContaining(':')), findsNothing);
    expect(
      tester.getCenter(_in(untimed, find.byIcon(ClayIcons.check))).dy,
      moreOrLessEquals(timed.dy),
    );
    // الغائب بلا وقت.
    expect(_in(_cell('a', 's2'), find.textContaining(':')), findsNothing);
  });

  appTest('الضغط على الرقم والتاريخ والخانة يعمل كما كان', (tester) async {
    final taps = <String>[];
    await _show(
      tester,
      onCellTap: (session, student) =>
          taps.add('cell ${session.id} ${student.studentId}'),
      onSessionTap: (session) => taps.add('session ${session.id}'),
      onDateTap: (session) => taps.add('date ${session.id}'),
    );
    await tester.tap(find.byKey(const ValueKey('grid-session-a')));
    await tester.tap(find.byKey(const ValueKey('grid-date-a')));
    await tester.tap(find.text('10:07'));
    expect(taps, ['session a', 'date a', 'cell a s1']);
  });

  appTest('قارئ الشاشة يقرأ الوقتين، والدليل يشرحهما', (tester) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, width: 900, textScale: 1);
    final row = tester.getSemantics(find.text('سمير بن علي')).label;
    expect(row, contains('حاضر · مدفوعة · دخل 10:07'));
    expect(RegExp('دخل').allMatches(row), hasLength(2));
    // الوقت المرسوم لا يُقرأ مرة ثانية بجانب وصف الخانة.
    expect(RegExp('10:07').allMatches(row), hasLength(1));
    expect(
      find.bySemanticsLabel(RegExp('حصة 1 07/11 · تبدأ 10:00')),
      findsWidgets,
    );
    expect(
      find.bySemanticsLabel(RegExp('حصة مراجعة 12/11 · تبدأ 14:00')),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp('حصة ملغاة 14/11')), findsWidgets);
    expect(
      find.text('فوق رقم الحصة وقت بدايتها، وفوق علامة التلميذ وقت دخوله.'),
      findsOneWidget,
    );
    semantics.dispose();
  });

  group('فوج بألف تلميذ', () {
    GroupGrid big(int count) {
      final small = _grid();
      return GroupGrid(
        group: small.group,
        cycleNumber: 1,
        sessions: small.sessions,
        reviewSessions: small.reviewSessions,
        students: [
          for (var i = 0; i < count; i++)
            GridStudent(
              studentId: 's$i',
              name: 'تلميذ رقم $i',
              cells: const {'a': AttendanceStatus.present},
              leftGroup: false,
            ),
        ],
      );
    }

    int built(WidgetTester tester) =>
        find.textContaining('تلميذ رقم').evaluate().length;

    appTest('يُبنى الظاهر وحده، والتمرير يبلغ آخر تلميذ وخانته تعمل', (
      tester,
    ) async {
      final tapped = <String>[];
      await _show(
        tester,
        grid: big(1000),
        textScale: 1,
        onCellTap: (_, student) => tapped.add(student.studentId),
      );
      expect(built(tester), lessThan(80));
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      // ارتفاع الأسطر كلها محجوز: الشريط يعرف طول القائمة من البداية.
      expect(position.maxScrollExtent, greaterThan(1000 * 52));
      for (final at in [0.25, 0.5, 1.0]) {
        position.jumpTo(position.maxScrollExtent * at);
        await tester.pumpAndSettle();
        expect(built(tester), inInclusiveRange(1, 80));
      }
      final last = _cell('a', 's999');
      expect(last, findsOneWidget);
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      expect(tapped, ['s999']);
      // والعودة إلى الأعلى.
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('تلميذ رقم 0'), findsOneWidget);
      expect(find.text('تلميذ رقم 999'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    appTest('البحث بالاسم يجد تلميذاً بعيداً دون تمرير', (tester) async {
      await _show(tester, grid: big(1000), textScale: 1);
      await tester.enterText(find.byKey(const ValueKey('grid-search')), '987');
      await tester.pumpAndSettle();
      expect(find.text('تلميذ رقم 987'), findsOneWidget);
      expect(built(tester), 1);
      await tester.enterText(find.byKey(const ValueKey('grid-search')), 'xyz');
      await tester.pumpAndSettle();
      expect(find.text('لا نتائج مطابقة للبحث'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('grid-search')), '');
      await tester.pumpAndSettle();
      expect(find.text('تلميذ رقم 0'), findsOneWidget);
    });

    appTest('فوج عادي: كل أسطره مبنية وبلا حقل بحث', (tester) async {
      await _show(tester, grid: big(30), textScale: 1);
      expect(built(tester), 30);
      expect(find.byKey(const ValueKey('grid-search')), findsNothing);
    });
  });
}
