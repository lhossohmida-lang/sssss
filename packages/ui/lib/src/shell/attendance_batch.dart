import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_selection.dart';
import '../clay/clay_time_picker.dart';
import '../clay/search_text.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// تلميذ في شاشة «تسجيل عدة تلاميذ».
class BatchStudent {
  const BatchStudent({
    required this.id,
    required this.name,
    this.status,
    this.enteredAt,
    this.guest = false,
    this.locked = false,
  });

  final String id;
  final String name;

  /// حالته المسجَّلة، و`null` إن لم يُسجَّل شيء.
  final AttendanceStatus? status;

  /// وقت دخوله (بالملي ثانية) إن سُجّل.
  final int? enteredAt;
  final bool guest;

  /// غيابه برخصة من الإدارة ولا يغيّرها هذا المستخدم: يظهر ولا يُحدَّد.
  final bool locked;
}

/// وقت دخول الدفعة في حصص الأفواج: يوم الحصة وبدايتها، وهل يُكتب وقت الآن وحده.
class BatchEntryTime {
  const BatchEntryTime({
    required this.date,
    required this.startMinutes,
    required this.isDuring,
  });

  final String date;
  final int startMinutes;

  /// هل اللحظة داخل الحصة (القاعدة نفسها في الخدمة)؟
  final bool Function(DateTime now) isDuring;
}

/// يسجّل المحدَّدين كلهم مرة واحدة.
typedef BatchRecorder = Future<BatchMarkResult> Function(
  Set<String> studentIds,
  AttendanceStatus status,
  DateTime? enteredAt,
);

/// تسجيل عدة تلاميذ: قائمة مضغوطة يُحدَّد منها بلمسة، ببحث و«تحديد الكل»، وشريط ثابت يسجّل المحدَّدين
/// بضغطة. لورقة الفوج وورقة القسم.
///
/// تبقى مفتوحة ما بقي من لم يُسجَّل (حاضرون ثم غائبون)، وتُغلق وحدها حين يُسجَّل آخرهم. ومن فتحها لتصحيح
/// حصة سُجّلت كلها يغلقها بنفسه.
class AttendanceBatchView extends ConsumerStatefulWidget {
  const AttendanceBatchView({
    required this.students,
    required this.statuses,
    required this.onRecord,
    required this.onClose,
    this.entryTime,
    super.key,
  });

  final List<BatchStudent> students;

  /// الحالات المتاحة في الشريط بترتيبها.
  final List<AttendanceStatus> statuses;
  final BatchRecorder onRecord;
  final VoidCallback onClose;

  /// دونه لا وقت دخول (حصص الأقسام).
  final BatchEntryTime? entryTime;

  @override
  ConsumerState<AttendanceBatchView> createState() =>
      _AttendanceBatchViewState();
}

class _AttendanceBatchViewState extends ConsumerState<AttendanceBatchView> {
  /// من هذا العرض تجتمع أدوات كل سطرين في سطر.
  static const double _wide = 560;

  final _search = TextEditingController();
  final Set<String> _selected = {};

  /// ما ضُغط ولم يصل بعد من القاعدة: يظهر فوراً فلا ينتظر الأستاذ الكتابة.
  Map<String, AttendanceStatus> _shown = const {};
  bool _writing = false;

  /// هل وصلت القائمة من القاعدة أثناء الكتابة؟
  bool _refreshed = false;

  /// وقت الدخول المختار (بالدقائق)، و`null`: الآن أثناء الحصة وإلا فبلا وقت.
  int? _minutes;
  Timer? _clock;

  List<BatchStudent>? _visible;

  @override
  void initState() {
    super.initState();
    // قد تبدأ الحصة أو تنتهي والشاشة مفتوحة.
    if (widget.entryTime != null) {
      _clock = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didUpdateWidget(AttendanceBatchView old) {
    super.didUpdateWidget(old);
    if (identical(old.students, widget.students)) return;
    _visible = null;
    if (_writing) {
      _refreshed = true;
    } else {
      _shown = const {};
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _search.dispose();
    super.dispose();
  }

  AttendanceStatus? _statusOf(BatchStudent s) => _shown[s.id] ?? s.status;

  List<BatchStudent> get _matching => _visible ??= [
    for (final s in widget.students)
      if (SearchText.matches(_search.text, [s.name])) s,
  ];

  /// من يحدّدهم «تحديد الكل» من الظاهرين: من لم يُسجَّل بعد، وإن سُجّلوا كلهم فكلهم (لتصحيحهم).
  List<String> get _all {
    final free = _matching.where((s) => !s.locked);
    final open = [
      for (final s in free)
        if (_statusOf(s) == null) s.id,
    ];
    return open.isNotEmpty ? open : [for (final s in free) s.id];
  }

  Set<String> get _picked => {
    for (final s in widget.students)
      if (!s.locked && _selected.contains(s.id)) s.id,
  };

  void _toggle(BatchStudent s) {
    if (s.locked) return;
    setState(() {
      if (!_selected.remove(s.id)) _selected.add(s.id);
    });
  }

  void _onSearch() => setState(() => _visible = null);

  Future<void> _pickTime(BatchEntryTime time) async {
    final now = DateTime.now();
    final minutes = await showClayTimePicker(
      context,
      title: tr('وقت دخول المحدَّدين'),
      initial:
          _minutes ??
          (DateKey.of(now) == time.date
              ? DateKey.minutesOf(now)
              : time.startMinutes),
      minuteStep: 1,
    );
    if (minutes != null && mounted) setState(() => _minutes = minutes);
  }

  Future<void> _record(AttendanceStatus status) async {
    final picked = _picked;
    if (picked.isEmpty || _writing) return;
    final messenger = ScaffoldMessenger.of(context);
    final time = widget.entryTime;
    final minutes = _minutes;
    final hadOpen = widget.students.any((s) => _statusOf(s) == null);
    DateTime? enteredAt;
    if (time != null && minutes != null && status == AttendanceStatus.present) {
      final day = DateKey.parse(time.date);
      enteredAt = DateTime(day.year, day.month, day.day, 0, minutes);
    }
    setState(() {
      _writing = true;
      _refreshed = false;
      _shown = {for (final id in picked) id: status};
      _selected.clear();
    });
    final BatchMarkResult result;
    try {
      result = await widget.onRecord(picked, status, enteredAt);
    } on ValidationException catch (e) {
      return _undoShown(messenger, picked, e.toString());
    } on Object {
      return _undoShown(
        messenger,
        picked,
        tr('تعذّر التسجيل، ولم يتغيّر حضور أحد. أعد المحاولة'),
      );
    }
    if (!mounted) return;
    await _announce(messenger, result, status);
    if (!mounted) return;
    _search.clear();
    _visible = null;
    final done = hadOpen && widget.students.every((s) => _statusOf(s) != null);
    setState(() {
      _writing = false;
      // وإلا بقي ما ضُغط ظاهراً حتى تصل القائمة الجديدة.
      if (_refreshed) _shown = const {};
      // الوقت المختار لدفعته وحدها: من يدخل بعدها يُسجَّل بوقت الآن. وخارج الحصة يبقى لبقية التلاميذ.
      if (enteredAt != null && time!.isDuring(DateTime.now())) _minutes = null;
    });
    if (done) widget.onClose();
  }

  /// لم يُكتب شيء: تعود الحالات كما كانت، ويبقى التحديد لإعادة المحاولة.
  void _undoShown(
    ScaffoldMessengerState messenger,
    Set<String> picked,
    String message,
  ) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    if (!mounted) return;
    setState(() {
      _writing = false;
      _shown = const {};
      _selected.addAll(picked);
    });
  }

  /// «سُجّل 25: حاضر، دخلوا 10:07» مع «تراجع» عن الدفعة كلها.
  Future<void> _announce(
    ScaffoldMessengerState messenger,
    BatchMarkResult result,
    AttendanceStatus status,
  ) async {
    final undo = ref.read(undoServiceProvider);
    UndoOperation? operation;
    if (result.recorded > 0) {
      try {
        operation = await undo.watchLatest().first;
      } on Object {
        // سُجّل الحضور؛ يُعلَن دون زر التراجع.
      }
    }
    final operationId = operation?.id;
    final entered = result.enteredAt;
    final present = status == AttendanceStatus.present;
    final message = [
      if (result.recorded == 0) ...[
        if (result.unchanged > 0) tr('لم يتغيّر شيء: هذه حالتهم من قبل'),
      ] else if (present && widget.entryTime != null)
        entered == null
            ? tr('سُجّل {0} حاضراً، بلا وقت دخول', [result.recorded])
            : tr('سُجّل {0} حاضراً، وقت الدخول {1}', [
                result.recorded,
                _time(entered),
              ])
      else
        tr('سُجّل {0}: {1}', [result.recorded, status.label]),
      if (result.excused > 0)
        tr('{0} برخصة من الإدارة لم يتغيّروا', [result.excused]),
      if (result.missing > 0)
        tr('{0} لم يعودوا من تلاميذ الحصة', [result.missing]),
    ].join('\n');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: Duration(seconds: operationId == null ? 4 : 8),
          persist: false,
          action: operationId == null
              ? null
              : SnackBarAction(
                  label: tr('تراجع'),
                  onPressed: () =>
                      unawaited(_undo(messenger, undo.writer, operationId)),
                ),
        ),
      );
  }

  static Future<void> _undo(
    ScaffoldMessengerState messenger,
    SyncWriter writer,
    String operationId,
  ) async {
    final result = await writer.undoOperation(operationId);
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result.status == UndoWriteStatus.undone
                ? tr('عاد الحضور كما كان')
                : tr('تعذّر التراجع: {0}', [
                    result.reason ?? tr('تغيّر الحضور بعدها'),
                  ]),
          ),
        ),
      );
  }

  static String _time(int stamp) => DateKey.formatMinutes(
    DateKey.minutesOf(DateTime.fromMillisecondsSinceEpoch(stamp)),
  );

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final matching = _matching;
    final all = _all;
    final picked = _picked;
    // هاتف بالعرض ولوحة مفاتيحه مفتوحة: يبقى البحث ونتائجه وحدها حتى تُغلق.
    final cramped =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        320;
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    final search = ClayTextField(
      key: const Key('batch-search'),
      controller: _search,
      hint: tr('ابحث بالاسم'),
      prefixIcon: ClayIcons.search,
      textInputAction: TextInputAction.search,
      suffix: _search.text.isEmpty
          ? null
          : IconButton(
              tooltip: tr('مسح البحث'),
              icon: const ClayIcon(ClayIcons.close, size: 20),
              onPressed: () {
                _search.clear();
                _onSearch();
              },
            ),
      onChanged: (_) => _onSearch(),
    );
    final select = [
      TextButton.icon(
        key: const Key('batch-select-all'),
        icon: const ClayIcon(Icons.done_all_outlined, size: 20),
        label: Text(tr('تحديد الكل ({0})', [all.length])),
        onPressed: all.isEmpty || picked.containsAll(all)
            ? null
            : () => setState(() => _selected.addAll(all)),
      ),
      TextButton(
        key: const Key('batch-clear'),
        onPressed: picked.isEmpty ? null : () => setState(_selected.clear),
        child: Text(tr('إلغاء التحديد')),
      ),
    ];
    return PopScope(
      // زر الرجوع يعود إلى الورقة، لا إلى ما قبلها.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onClose();
      },
      child: Scaffold(
        appBar: ClayAppBar(
          title: tr('تسجيل عدة تلاميذ'),
          leading: IconButton(
            key: const Key('batch-close'),
            tooltip: tr('العودة إلى ورقة الحضور'),
            icon: ClayIcon(ClayIcons.close, color: context.palette.text),
            onPressed: widget.onClose,
          ),
        ),
        body: Column(
          children: [
            // العريض (الهاتف بالعرض والحاسوب): البحث والتحديد في سطر واحد، فيبقى للقائمة ارتفاعها.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: ClaySpacing.sm),
              child: wide
                  ? Row(
                      children: [
                        Expanded(child: search),
                        if (!cramped) ...select,
                      ],
                    )
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: ClaySpacing.sm,
                          ),
                          child: search,
                        ),
                        if (!cramped)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              for (final button in select)
                                Flexible(child: button),
                            ],
                          ),
                      ],
                    ),
            ),
            Expanded(
              child: matching.isEmpty
                  ? ClayEmptyView(
                      title: _search.text.trim().isEmpty
                          ? tr('لا تلاميذ في هذه الحصة')
                          : tr('لا أحد بهذا الاسم'),
                      icon: ClayIcons.students,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ClaySpacing.sm,
                      ),
                      itemCount: matching.length,
                      itemExtent: math.max(60, 16 + scaler.scale(44)),
                      itemBuilder: (context, i) {
                        final s = matching[i];
                        return _BatchRow(
                          key: Key('batch-${s.id}'),
                          student: s,
                          status: _statusOf(s),
                          // بعد الضغط يظهر الوقت حين يُحفظ.
                          enteredAt: _shown.containsKey(s.id)
                              ? null
                              : s.enteredAt,
                          selected: picked.contains(s.id),
                          onTap: () => _toggle(s),
                        );
                      },
                    ),
            ),
          ],
        ),
        bottomNavigationBar: cramped ? null : _bar(context, picked.length),
      ),
    );
  }

  Widget _bar(BuildContext context, int count) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final time = widget.entryTime;
    final minutes = _minutes;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    Widget button(AttendanceStatus status) => ClayButton(
      key: Key('batch-mark-${status.code}'),
      label: '${status.label} ($count)',
      kind: switch (status) {
        AttendanceStatus.present => ClayButtonKind.primary,
        AttendanceStatus.absent => ClayButtonKind.danger,
        AttendanceStatus.excused => ClayButtonKind.secondary,
      },
      expand: true,
      onPressed: count == 0 || _writing ? null : () => _record(status),
    );
    // «غائب برخصة» أطول من أن يجاور غيره على هاتف.
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    final row = widget.statuses.where(
      (s) => wide || s != AttendanceStatus.excused,
    );
    return Material(
      color: p.surface,
      shape: Border(top: BorderSide(color: p.outline)),
      child: SafeArea(
        top: false,
        // فوق لوحة المفاتيح: يُبحث عن اسم ويُحدَّد ويُسجَّل دون إغلاقها.
        minimum: EdgeInsets.only(bottom: keyboard),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            ClaySpacing.md,
            ClaySpacing.xs,
            ClaySpacing.md,
            ClaySpacing.xs,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // مع لوحة المفاتيح تبقى الأزرار وحدها، فتظهر النتائج فوقها.
              if (keyboard == 0)
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          count == 0
                              ? tr('اضغط على تلميذ لتحديده')
                              : tr('المحدَّد: {0}', [count]),
                          key: const Key('batch-count'),
                          style: count == 0
                              ? text.bodySmall!.copyWith(color: p.textMuted)
                              : text.titleSmall,
                        ),
                      ),
                    ),
                    if (time != null) ...[
                      ClayChip(
                        key: const Key('batch-time'),
                        icon: Icons.schedule_outlined,
                        label: minutes != null
                            ? tr('الدخول: {0}', [
                                DateKey.formatMinutes(minutes),
                              ])
                            : time.isDuring(DateTime.now())
                            ? tr('الدخول: الآن')
                            : tr('بلا وقت دخول'),
                        onTap: () => unawaited(_pickTime(time)),
                      ),
                      if (minutes != null)
                        IconButton(
                          key: const Key('batch-time-clear'),
                          tooltip: tr('إلغاء الوقت المختار'),
                          icon: const ClayIcon(ClayIcons.close, size: 20),
                          onPressed: () => setState(() => _minutes = null),
                        ),
                    ],
                  ],
                ),
              Row(
                children: [
                  for (final (i, status) in row.indexed) ...[
                    if (i > 0) const SizedBox(width: ClaySpacing.xs),
                    Expanded(child: button(status)),
                  ],
                ],
              ),
              if (!wide &&
                  keyboard == 0 &&
                  widget.statuses.contains(AttendanceStatus.excused))
                button(AttendanceStatus.excused),
            ],
          ),
        ),
      ),
    );
  }
}

/// صف مضغوط: كله مساحة لمس، بمربع كبير والاسم وتحته حالته.
class _BatchRow extends StatelessWidget {
  const _BatchRow({
    required this.student,
    required this.status,
    required this.enteredAt,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final BatchStudent student;
  final AttendanceStatus? status;
  final int? enteredAt;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final entered = enteredAt;
    final state = [
      if (student.locked)
        tr('غائب برخصة من الإدارة')
      else if (status == null)
        tr('لم يُسجَّل بعد')
      else if (status == AttendanceStatus.present && entered != null)
        tr('حاضر · دخل {0}', [_AttendanceBatchViewState._time(entered)])
      else
        status!.label,
      if (student.guest) tr('ضيف'),
    ].join(' · ');
    return Semantics(
      checked: selected,
      enabled: !student.locked,
      label: '${student.name}، $state',
      onTap: student.locked ? null : onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(ClayRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(ClayRadius.sm),
          onTap: student.locked ? null : onTap,
          child: Row(
            children: [
              ClayCheckbox(
                value: selected,
                onChanged: student.locked ? null : (_) => onTap(),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      student.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall,
                    ),
                    Text(
                      state,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall!.copyWith(
                        color: switch (status) {
                          null => p.textMuted,
                          final s => p.status.forAttendance(s),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
