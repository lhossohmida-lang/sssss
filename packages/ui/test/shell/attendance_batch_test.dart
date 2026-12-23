import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import '../support/golden_support.dart';

class _NoUndo extends Fake implements UndoService {
  _NoUndo({this.broken = false});

  final bool broken;

  @override
  Stream<UndoOperation?> watchLatest() =>
      broken ? Stream.error(StateError('undo')) : Stream.value(null);
}

/// ورقة وهمية: تحفظ ما سُجّل كما تفعل القاعدة، وتعيد القائمة الجديدة.
class _Sheet extends StatefulWidget {
  const _Sheet({
    required this.students,
    this.statuses = const [AttendanceStatus.present, AttendanceStatus.absent],
    this.during = true,
    this.timed = true,
    this.record,
    super.key,
  });

  final List<BatchStudent> students;
  final List<AttendanceStatus> statuses;
  final bool during;
  final bool timed;
  final Future<void> Function()? record;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  late List<BatchStudent> students = widget.students;
  final List<(Set<String>, AttendanceStatus, DateTime?)> calls = [];
  bool open = true;

  Future<BatchMarkResult> _record(
    Set<String> ids,
    AttendanceStatus status,
    DateTime? enteredAt,
  ) async {
    calls.add((ids, status, enteredAt));
    await widget.record?.call();
    setState(() {
      students = [
        for (final s in students)
          ids.contains(s.id)
              ? BatchStudent(
                  id: s.id,
                  name: s.name,
                  status: status,
                  enteredAt: enteredAt?.millisecondsSinceEpoch,
                )
              : s,
      ];
    });
    return BatchMarkResult(
      recorded: ids.length,
      enteredAt: status == AttendanceStatus.present && widget.timed
          ? enteredAt?.millisecondsSinceEpoch ??
                (widget.during
                    ? DateTime(2026, 11, 14, 10, 7).millisecondsSinceEpoch
                    : null)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => open
      ? AttendanceBatchView(
          students: students,
          statuses: widget.statuses,
          entryTime: widget.timed
              ? BatchEntryTime(
                  date: '2026-11-14',
                  startMinutes: 600,
                  isDuring: (_) => widget.during,
                )
              : null,
          onRecord: _record,
          onClose: () => setState(() => open = false),
        )
      : const Scaffold(body: Text('الورقة'));
}

Future<_SheetState> _show(
  WidgetTester tester, {
  required List<BatchStudent> students,
  List<AttendanceStatus> statuses = const [
    AttendanceStatus.present,
    AttendanceStatus.absent,
  ],
  bool during = true,
  bool timed = true,
  Future<void> Function()? record,
  Size size = const Size(360, 640),
  double textScale = 1,
  bool brokenUndo = false,
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final key = GlobalKey<_SheetState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        undoServiceProvider.overrideWithValue(_NoUndo(broken: brokenUndo)),
      ],
      child: ClayApp(
        app: AppIdentity.teacher,
        home: _Sheet(
          key: key,
          students: students,
          statuses: statuses,
          during: during,
          timed: timed,
          record: record,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key.currentState!;
}

List<BatchStudent> _class(int count) => [
  for (var i = 1; i <= count; i++)
    BatchStudent(id: 's$i', name: 'عبد الرحمان بن عبد الله رقم $i'),
];

const _some = [
  BatchStudent(id: 'a', name: 'أحمد بن علي'),
  BatchStudent(id: 'b', name: 'إيمان حاجي'),
  BatchStudent(id: 'c', name: 'فاطمة أحمد', status: AttendanceStatus.absent),
  BatchStudent(
    id: 'd',
    name: 'ليلى سعيد',
    status: AttendanceStatus.excused,
    locked: true,
  ),
];

Finder _mark(AttendanceStatus status) =>
    find.byKey(Key('batch-mark-${status.code}'));

String _label(WidgetTester tester, AttendanceStatus status) =>
    tester.widget<ClayButton>(_mark(status)).label;

/// لا فيض، ولا نص مقطوع في الشريط ولا في صف التحديد.
void _fits(WidgetTester tester, List<String> texts) {
  expect(tester.takeException(), isNull);
  for (final value in texts) {
    final finder = find.text(value);
    expect(finder, findsOneWidget, reason: value);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: finder, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: value);
    final box = tester.getRect(finder);
    final screen = tester.view.physicalSize;
    expect(box.left, greaterThanOrEqualTo(0), reason: value);
    expect(box.right, lessThanOrEqualTo(screen.width), reason: value);
    expect(box.bottom, lessThanOrEqualTo(screen.height), reason: value);
  }
}

void main() {
  setUpAll(setUpGoldens);

  appTest('«تحديد الكل»: من لم يُسجَّل بعد، والمرخَّص له لا يُحدَّد', (
    tester,
  ) async {
    final sheet = await _show(tester, students: _some);
    expect(find.text('اضغط على تلميذ لتحديده'), findsOneWidget);
    expect(find.text('تحديد الكل (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    expect(find.text('المحدَّد: 2'), findsOneWidget);
    expect(_label(tester, AttendanceStatus.present), 'حاضر (2)');
    expect(_label(tester, AttendanceStatus.absent), 'غائب (2)');

    // المرخَّص له يظهر بحالته ولا يستجيب للمس.
    expect(find.text('غائب برخصة من الإدارة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-d')));
    await tester.pump();
    expect(find.text('المحدَّد: 2'), findsOneWidget);

    // الصف كله يُلمس، ومن سُجّل من قبل يُحدَّد بيده.
    await tester.tap(find.text('فاطمة أحمد'));
    await tester.pump();
    expect(find.text('المحدَّد: 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-a')));
    await tester.pump();
    expect(find.text('المحدَّد: 2'), findsOneWidget);

    await tester.tap(_mark(AttendanceStatus.absent));
    await tester.pumpAndSettle();
    expect(sheet.calls.single.$1, {'b', 'c'});
    expect(sheet.calls.single.$2, AttendanceStatus.absent);
    expect(sheet.calls.single.$3, isNull);
    expect(find.text('المحدَّد: 2'), findsNothing);
  });

  appTest('البحث ثم التحديد: النتائج وحدها، ويبقى ما حُدّد قبلها', (
    tester,
  ) async {
    final sheet = await _show(tester, students: _some);
    await tester.tap(find.byKey(const Key('batch-b')));
    await tester.enterText(find.byType(TextField), 'احمد');
    await tester.pump();
    // «احمد» تجد «أحمد»، ومن سُجّل منهم لا يدخل في «الكل».
    expect(find.byKey(const Key('batch-a')), findsOneWidget);
    expect(find.byKey(const Key('batch-c')), findsOneWidget);
    expect(find.byKey(const Key('batch-b')), findsNothing);
    expect(find.text('تحديد الكل (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    expect(_label(tester, AttendanceStatus.present), 'حاضر (2)');
    await tester.enterText(find.byType(TextField), 'لا أحد');
    await tester.pump();
    expect(find.text('لا أحد بهذا الاسم'), findsOneWidget);
    await tester.tap(find.byTooltip('مسح البحث'));
    await tester.pump();
    expect(find.byKey(const Key('batch-b')), findsOneWidget);
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(sheet.calls.single.$1, {'a', 'b'});
    // لم يبقَ من لم يُسجَّل.
    expect(find.text('الورقة'), findsOneWidget);
  });

  appTest('سُجّلوا كلهم: «تحديد الكل» لهم جميعاً للتصحيح', (tester) async {
    final sheet = await _show(
      tester,
      students: const [
        BatchStudent(id: 'a', name: 'أحمد', status: AttendanceStatus.absent),
        BatchStudent(id: 'b', name: 'إيمان', status: AttendanceStatus.absent),
      ],
    );
    await tester.tap(find.text('تحديد الكل (2)'));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(sheet.calls.single.$1, {'a', 'b'});
    // تبقى مفتوحة لبقية التصحيح.
    await tester.tap(find.byKey(const Key('batch-a')));
    await tester.pump();
    expect(_label(tester, AttendanceStatus.absent), 'غائب (1)');
    await tester.tap(find.byKey(const Key('batch-clear')));
    await tester.pump();
    expect(find.text('اضغط على تلميذ لتحديده'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-close')));
    await tester.pumpAndSettle();
    expect(find.text('الورقة'), findsOneWidget);
  });

  appTest('تبقى مفتوحة للغائبين بعد الحاضرين، وتُغلق حين يُسجَّل الجميع', (
    tester,
  ) async {
    final sheet = await _show(tester, students: _class(4));
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.tap(find.byKey(const Key('batch-s2')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(find.text('سُجّل 2 حاضراً، وقت الدخول 10:07'), findsOneWidget);
    expect(find.text('تحديد الكل (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.absent));
    await tester.pumpAndSettle();
    expect(sheet.calls.last.$1, {'s3', 's4'});
    expect(find.text('الورقة'), findsOneWidget);
  });

  appTest('ما ضُغط يظهر فوراً قبل أن تنتهي الكتابة، ولا يُكتب مرتين', (
    tester,
  ) async {
    final gate = Completer<void>();
    final sheet = await _show(
      tester,
      students: _class(3),
      record: () => gate.future,
    );
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('batch-s1')),
        matching: find.text('حاضر'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('batch-s2')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.absent));
    await tester.pump();
    expect(sheet.calls, hasLength(1));
    gate.complete();
    await tester.pumpAndSettle();
    // المحدَّد أثناء الكتابة يبقى للضغطة التالية.
    expect(_label(tester, AttendanceStatus.absent), 'غائب (1)');
  });

  appTest('تعذّر التسجيل: تعود الحالات والتحديد كما كانا', (tester) async {
    await _show(
      tester,
      students: _class(3),
      record: () async => throw StateError('disk'),
    );
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(find.textContaining('تعذّر التسجيل'), findsOneWidget);
    expect(find.text('لم يُسجَّل بعد'), findsNWidgets(3));
    expect(_label(tester, AttendanceStatus.present), 'حاضر (1)');
  });

  appTest('سُجّل الحضور وتعذّر ما بعده: لا يُقال إنه لم يُسجَّل', (
    tester,
  ) async {
    await _show(tester, students: _class(3), brokenUndo: true);
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(find.textContaining('تعذّر التسجيل'), findsNothing);
    expect(find.text('سُجّل 1 حاضراً، وقت الدخول 10:07'), findsOneWidget);
    expect(find.text('تراجع'), findsNothing);
    expect(_label(tester, AttendanceStatus.present), 'حاضر (0)');
  });

  /// يختار 10:07 من شريط الدفعة.
  Future<void> pickTime(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('batch-time')));
    await tester.pumpAndSettle();
    expect(find.text('وقت دخول المحدَّدين'), findsOneWidget);
    for (final (field, value) in [(0, '10'), (1, '07')]) {
      await tester.tap(find.byType(DropdownButton<int>).at(field));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(value).last,
        -300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text(value).last);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(ClayButton, 'تأكيد'));
    await tester.pumpAndSettle();
    expect(find.text('الدخول: 10:07'), findsOneWidget);
  }

  appTest('وقت الدخول: الآن أثناء الحصة، ويُختار غيره لدفعة واحدة ويُلغى', (
    tester,
  ) async {
    final sheet = await _show(tester, students: _class(5));
    expect(find.text('الدخول: الآن'), findsOneWidget);
    await pickTime(tester);
    await tester.tap(find.byKey(const Key('batch-time-clear')));
    await tester.pump();
    expect(find.text('الدخول: الآن'), findsOneWidget);

    await pickTime(tester);
    // الغائب لا وقت له، ويبقى الوقت لمن بعده.
    await tester.tap(find.byKey(const Key('batch-s2')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.absent));
    await tester.pumpAndSettle();
    expect(sheet.calls.last.$3, isNull);
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(sheet.calls.last.$3, DateTime(2026, 11, 14, 10, 7));
    expect(find.text('حاضر · دخل 10:07'), findsOneWidget);
    // من يدخل بعدها يُسجَّل بوقت الآن.
    expect(find.text('الدخول: الآن'), findsOneWidget);
  });

  appTest('خارج وقت الحصة: «بلا وقت دخول»، والقسم بلا وقت أصلاً', (
    tester,
  ) async {
    await _show(tester, students: _class(2), during: false);
    expect(find.text('بلا وقت دخول'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(find.text('سُجّل 1 حاضراً، بلا وقت دخول'), findsOneWidget);

    // حصة مضت: الوقت المختار يبقى لبقية التلاميذ.
    final sheet = await _show(tester, students: _class(3), during: false);
    await pickTime(tester);
    await tester.tap(find.byKey(const Key('batch-s1')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(sheet.calls.single.$3, DateTime(2026, 11, 14, 10, 7));
    expect(find.text('الدخول: 10:07'), findsOneWidget);

    await _show(tester, students: _class(2), timed: false);
    expect(find.byKey(const Key('batch-time')), findsNothing);
  });

  appTest('زر الرجوع يعود إلى الورقة', (tester) async {
    await _show(tester, students: _class(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('الورقة'), findsOneWidget);
  });

  for (final scale in [1.0, 1.3]) {
    appTest('هاتف صغير 360×640 وخط $scale: الشريط كامل بلا فيض', (
      tester,
    ) async {
      await _show(
        tester,
        students: _class(300),
        statuses: AttendanceStatus.values,
        during: false,
        textScale: scale,
      );
      _fits(tester, ['بلا وقت دخول', 'تحديد الكل (300)', 'إلغاء التحديد']);
      await tester.tap(find.byKey(const Key('batch-select-all')));
      await tester.pumpAndSettle();
      _fits(tester, [
        'المحدَّد: 300',
        'حاضر (300)',
        'غائب (300)',
        'غائب برخصة (300)',
      ]);
      // خمسة صفوف على الأقل بين البحث والشريط.
      expect(
        find.byType(ClayCheckbox).hitTestable(),
        findsAtLeastNWidgets(scale == 1 ? 5 : 3),
      );

      // لوحة المفاتيح مفتوحة: الأزرار فوقها والنتائج ظاهرة.
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(find.byType(TextField), 'رقم 77');
      await tester.pumpAndSettle();
      _fits(tester, ['حاضر (300)', 'غائب (300)']);
      expect(
        tester.getRect(_mark(AttendanceStatus.present)).bottom,
        lessThanOrEqualTo(640 - 270),
      );
      expect(find.byKey(const Key('batch-s77')).hitTestable(), findsOneWidget);
    });
  }

  appTest('الهاتف بالعرض، ولوحة المفاتيح مفتوحة ثم مغلقة: بلا فيض', (
    tester,
  ) async {
    await _show(
      tester,
      students: _class(40),
      statuses: AttendanceStatus.values,
      size: const Size(640, 360),
    );
    _fits(tester, [
      'تحديد الكل (40)',
      'إلغاء التحديد',
      'الدخول: الآن',
      'حاضر (0)',
      'غائب (0)',
      'غائب برخصة (0)',
    ]);
    expect(find.byType(ClayCheckbox).hitTestable(), findsAtLeastNWidgets(2));
    tester.view.viewInsets = const FakeViewPadding(bottom: 190);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byType(TextField), 'رقم 7');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_mark(AttendanceStatus.present), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-s7')));
    await tester.pump();
    expect(_label(tester, AttendanceStatus.present), 'حاضر (1)');
    expect(tester.takeException(), isNull);
  });

  appTest('1000 تلميذ: يُبنى ما يظهر وحده', (tester) async {
    final sheet = await _show(tester, students: _class(1000));
    expect(find.byType(ClayCheckbox).evaluate().length, lessThan(30));
    await tester.tap(find.byKey(const Key('batch-select-all')));
    await tester.pump();
    await tester.tap(_mark(AttendanceStatus.present));
    await tester.pumpAndSettle();
    expect(sheet.calls.single.$1, hasLength(1000));
    expect(find.text('الورقة'), findsOneWidget);
  });
}
