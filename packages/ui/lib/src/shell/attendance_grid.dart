import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/search_text.dart';
import '../clay/windowed_rows.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// ضغطة على خانة تلميذ في حصة (لتغيير حضوره).
typedef GridCellTap = void Function(SessionRow session, GridStudent student);

/// ضغطة على عنوان حصة (لفتح ورقة حضورها).
typedef GridSessionTap = void Function(SessionRow session);

/// ضغطة على اسم تلميذ في شبكة شهر [grid] (بطاقته في الفوج: دفعاته وتسديده).
typedef GridStudentTap = void Function(GroupGrid grid, GridStudent student);

/// لون التلميذ المجاني في الشبكة (R9): برتقالي على الإدارة، وبنفسجي على الأستاذ، وأصفر لمن لا
/// يُحسب على أحد (R33).
Color freeKindColor(FreeKind kind) => switch (kind) {
  FreeKind.school => const Color(0xFFE67E22),
  FreeKind.teacher => const Color(0xFF8E44AD),
  FreeKind.none => const Color(0xFFFFD600),
};

/// شفافية خلفية سطره: الأصفر فاتح بطبعه فيُقوّى ليتميّز.
double freeKindRowAlpha(FreeKind kind) => kind == FreeKind.none ? 0.32 : 0.12;

/// اسم (أو وصف) بلون نوع المجاني. الأصفر لا يُقرأ نصاً على خلفية فاتحة، فيُكتب النص داكناً فوق
/// خلفية صفراء؛ وبقية الألوان تلوّن النص نفسه.
class FreeKindText extends StatelessWidget {
  const FreeKindText(
    this.text, {
    required this.kind,
    this.style,
    this.maxLines,
    super.key,
  });

  /// لون النص فوق الخلفية الصفراء (في الوضعين الفاتح والداكن).
  static const Color onYellow = Color(0xFF1E2433);

  final String text;
  final FreeKind? kind;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final kind = this.kind;
    final yellow = kind == FreeKind.none;
    final color = kind == null
        ? style?.color
        : yellow
        ? onYellow
        : freeKindColor(kind);
    final label = Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: (style ?? const TextStyle()).copyWith(
        color: color,
        decorationColor: color,
      ),
    );
    if (!yellow) return label;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: freeKindColor(FreeKind.none),
        borderRadius: BorderRadius.circular(ClayRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: label,
      ),
    );
  }
}

/// هل تُعدَّل خانات هذه الحصة؟ كل حصة غير ملغاة، ماضية أو قادمة ([today] للتوافق).
bool gridSessionEditable(SessionRow s, String today) =>
    SessionStatus.fromCode(s.status).countsInCycle;

/// شبكة حضور دورة مجموعة بتنقل بين الدورات وتقدّم حصصها ودليل الألوان، تُعرض
/// تحت [header] (بطاقة معلومات المجموعة). مشتركة بين الإدارة والأستاذ.
class GroupGridView extends ConsumerStatefulWidget {
  const GroupGridView({
    required this.groupId,
    this.header = const [],
    this.onCellTap,
    this.onSessionTap,
    this.onDateTap,
    this.onStudentTap,
    this.belowCycle,
    super.key,
  });

  final String groupId;
  final List<Widget> header;

  /// ما يُعرض تحت شريط الدورة للدورة المعروضة (الإدارة: مال الفوج فيها).
  final Widget Function(GroupGrid grid)? belowCycle;

  /// الإدارة: تغيير حضور تلميذ في حصة مضت أو حصة اليوم بضغط خانته. `null` (الأستاذ): للعرض فقط.
  final GridCellTap? onCellTap;

  /// الإدارة: فتح ورقة حضور الحصة بضغط رقمها.
  final GridSessionTap? onSessionTap;

  /// الإدارة: تغيير تاريخ الحصة بضغط تاريخها في عنوان عمودها (R2).
  final GridSessionTap? onDateTap;

  /// الإدارة: بطاقة التلميذ في الفوج بضغط اسمه (R8).
  final GridStudentTap? onStudentTap;

  @override
  ConsumerState<GroupGridView> createState() => _GroupGridViewState();
}

class _GroupGridViewState extends ConsumerState<GroupGridView> {
  /// الدورة المعروضة؛ `null` يعني الحالية.
  int? _cycle;

  /// فوج أكبر من هذا يُبحث فيه عن تلميذ بالاسم بدل التمرير إليه.
  static const int _searchFrom = 30;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final grid = ref.watch(
      groupGridProvider((groupId: widget.groupId, cycle: _cycle)),
    );
    return grid.when(
      loading: () => const ClayLoadingView(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة الفوج'),
        onRetry: () => ref.invalidate(groupGridProvider),
      ),
      data: (g) {
        if (g == null) {
          return ClayEmptyView(title: tr('هذا الفوج غير موجود'));
        }
        final searchable = g.students.length > _searchFrom;
        final shown = !searchable || _query.trim().isEmpty
            ? g.students
            : [
                for (final s in g.students)
                  if (SearchText.matches(_query, [s.name])) s,
              ];
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            ...widget.header,
            _CycleBar(
              grid: g,
              onChanged: (cycle) => setState(
                () =>
                    _cycle = cycle == g.group.currentCycleNumber ? null : cycle,
              ),
            ),
            _CycleStrip(
              groupId: widget.groupId,
              selected: g.cycleNumber,
              onChanged: (cycle) => setState(
                () =>
                    _cycle = cycle == g.group.currentCycleNumber ? null : cycle,
              ),
            ),
            const SizedBox(height: ClaySpacing.md),
            ?widget.belowCycle?.call(g),
            if (g.sessions.isEmpty)
              ClayEmptyView(
                title: tr('لا حصص في هذه الدورة'),
                icon: ClayIcons.schedule,
              )
            else if (g.students.isEmpty)
              ClayEmptyView(
                title: tr('لا تلاميذ في هذا الفوج'),
                message: tr('يُنسب التلاميذ إليها من استمارة التسجيل أو ملفهم'),
                icon: ClayIcons.students,
              )
            else ...[
              if (g.isFuture)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: Text(
                    widget.onCellTap == null
                        ? tr(
                            'شهر لم يبدأ بعد: المواعيد متوقَّعة من أيام الفوج.',
                          )
                        : tr(
                            'شهر لم يبدأ بعد: المواعيد متوقَّعة من أيام الفوج. اضغط خانة تلميذ لتسجيل حضوره أو غيابه، ويُحسب حين يبدأ الشهر. يمكن الدفع له مسبقاً من اسم التلميذ.',
                          ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              else if (widget.onCellTap != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: Text(
                    // من لا يغيّر التواريخ (بلا صلاحية، أو دورة انتهت) لا يُقال له إن التاريخ يُضغط.
                    widget.onDateTap == null
                        ? tr(
                            'اضغط خانة تلميذ لتغيير حضوره أو دفع حصته، ورقم الحصة لفتح ورقة حضورها، واسم التلميذ لبطاقته ودفعاته.',
                          )
                        : tr(
                            'اضغط خانة تلميذ لتغيير حضوره أو دفع حصته، في حصة مضت أو قادمة (ولو أُغلقت)، ورقم الحصة لفتح ورقة حضورها، وتاريخها لتغييره، واسم التلميذ لبطاقته ودفعاته.',
                          ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (searchable)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: ClayTextField(
                    key: const ValueKey('grid-search'),
                    hint: tr('ابحث باسم التلميذ'),
                    prefixIcon: ClayIcons.search,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
              if (shown.isEmpty)
                ClayEmptyView(
                  title: tr('لا نتائج مطابقة للبحث'),
                  icon: ClayIcons.search,
                )
              else
                AttendanceGridTable(
                  grid: g,
                  students: shown,
                  // شهر لم يبدأ: حضوره يُعدَّل من الخانة (R26)، ولا ورقة حصة ولا تغيير تاريخ.
                  onCellTap: widget.onCellTap,
                  onSessionTap: g.isFuture ? null : widget.onSessionTap,
                  onDateTap: g.isFuture ? null : widget.onDateTap,
                  onStudentTap: widget.onStudentTap,
                ),
            ],
            const SizedBox(height: ClaySpacing.lg),
            _Legend(
              showPayment: g.students.any((s) => s.coveredSessions != null),
              showReview: g.reviewSessions.isNotEmpty,
              free: {
                for (final s in g.students)
                  if (s.free != null) s.free!,
              },
            ),
          ],
        );
      },
    );
  }
}

/// شريط الدورة: رقمها والتنقل بين الدورات، وتقدّم حصصها.
class _CycleBar extends StatelessWidget {
  const _CycleBar({required this.grid, required this.onChanged});

  final GroupGrid grid;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final cycle = grid.cycleNumber;
    final current = grid.group.currentCycleNumber;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: tr('الدورة السابقة'),
              icon: const ClayIcon(Icons.chevron_left_outlined),
              onPressed: cycle > 1 ? () => onChanged(cycle - 1) : null,
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  grid.isCurrent
                      ? tr('الدورة {0} (الحالية)', [cycle])
                      : grid.isFuture
                      ? tr('الدورة {0} (لم تبدأ)', [cycle])
                      : tr('الدورة {0}', [cycle]),
                  textAlign: TextAlign.center,
                  style: text.titleMedium,
                ),
              ),
            ),
            IconButton(
              tooltip: tr('الدورة التالية'),
              icon: const ClayIcon(Icons.chevron_right_outlined),
              // الأشهر القادمة أيضاً (R5): بمواعيدها المتوقَّعة.
              onPressed: cycle < current + GroupGridQueries.maxAhead
                  ? () => onChanged(cycle + 1)
                  : null,
            ),
          ],
        ),
        ClayProgress(
          value: grid.group.sessionsPerCycle == 0
              ? 0
              : grid.heldSessions / grid.group.sessionsPerCycle,
          semanticLabel: tr('حصص الدورة المنعقدة'),
        ),
        const SizedBox(height: ClaySpacing.xs),
        Text(
          grid.isFuture
              ? grid.sessions.isEmpty
                    ? tr('لم تبدأ بعد')
                    : tr('تبدأ {0}', [_short(grid.sessions.first.date)])
              : tr('انعقدت {0} من {1} حصة', [
                  grid.heldSessions,
                  grid.group.sessionsPerCycle,
                ]),
          style: text.bodySmall,
        ),
      ],
    );
  }
}

String _short(String key) {
  final p = key.split('-');
  return '${p[2]}/${p[1]}';
}

/// رزنامة أشهر الفوج (R5): ما مضى والحالي وشهران قادمان، لكلٍ تاريخ أول حصصه وآخرها. الضغط يفتحه.
class _CycleStrip extends ConsumerWidget {
  const _CycleStrip({
    required this.groupId,
    required this.selected,
    required this.onChanged,
  });

  final String groupId;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spans = ref.watch(groupCycleSpansProvider(groupId)).value ?? const [];
    if (spans.length < 2) return const SizedBox.shrink();
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.sm),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final span in spans)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: ClaySpacing.xs),
                child: InkWell(
                  key: ValueKey('cycle-chip-${span.number}'),
                  borderRadius: BorderRadius.circular(ClayRadius.md),
                  onTap: () => onChanged(span.number),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.sm,
                      vertical: ClaySpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: span.number == selected ? p.accent : p.surface,
                      borderRadius: BorderRadius.circular(ClayRadius.md),
                      border: Border.all(
                        color: span.state == CycleState.current
                            ? p.accent
                            : p.outline,
                        width: span.state == CycleState.current ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          span.state == CycleState.future
                              ? tr('الدورة {0} (قادمة)', [span.number])
                              : tr('الدورة {0}', [span.number]),
                          style: text.labelMedium!.copyWith(
                            color: span.number == selected
                                ? p.onAccent
                                : p.text,
                          ),
                        ),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            '${_short(span.from)}–${_short(span.to)}',
                            style: text.labelSmall!.copyWith(
                              color: span.number == selected
                                  ? p.onAccent
                                  : p.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// جدول الحضور: عمود للتلميذ وعمود لكل حصة، وخلية بحالته. يتمرر أفقياً إن
/// ضاق العرض، ولا يُبنى من صفوفه (ارتفاعها ثابت) إلا الظاهر، مهما كثر تلاميذ الفوج.
class AttendanceGridTable extends StatelessWidget {
  const AttendanceGridTable({
    required this.grid,
    this.students,
    this.onCellTap,
    this.onSessionTap,
    this.onDateTap,
    this.onStudentTap,
    super.key,
  });

  final GroupGrid grid;

  /// من يُعرض من تلاميذ [grid] (نتيجة البحث)؛ `null` كلهم.
  final List<GridStudent>? students;
  final GridCellTap? onCellTap;
  final GridSessionTap? onSessionTap;
  final GridSessionTap? onDateTap;
  final GridStudentTap? onStudentTap;

  static const double nameWidth = 150;

  /// أضيق خانة حصة: يتسع سطر وقتها وتاريخها بخط الجهاز.
  static double cellWidthOf(BuildContext context) =>
      math.max(56, MediaQuery.textScalerOf(context).scale(44));
  static const double totalsWidth = 64;

  /// ارتفاع الصف: المربع ومسافته، وفوقه سطر وقت الدخول (يكبر مع حجم خط الجهاز).
  static double rowHeight(BuildContext context) =>
      52 + _TimeLine.heightOf(context);

  /// ارتفاع الرأس: وقت بداية الحصة، ثم رقمها، ثم تاريخها.
  static double headerHeight(BuildContext context) =>
      math.max(64, 14 + MediaQuery.textScalerOf(context).scale(42)) +
      _TimeLine.heightOf(context);

  static String _shortDate(String key) {
    final parts = key.split('-');
    return '${parts[2]}/${parts[1]}';
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // على الشاشات العريضة تتمدد خانات الحصص لتملأ العرض.
      final shown = grid.sessions.length + grid.reviewSessions.length;
      final sessionCount = shown == 0 ? 1 : shown;
      final spare = box.maxWidth - nameWidth - totalsWidth;
      final cellWidth = cellWidthOf(context);
      final cell = spare / sessionCount > cellWidth
          ? spare / sessionCount
          : cellWidth;
      return _table(context, cell);
    },
  );

  Widget _table(BuildContext context, double cellWidth) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final sessions = grid.sessions;
    final rows = students ?? grid.students;
    // أعمدة الدورة بالترتيب الزمني: حصصها، وحصص المراجعة التي حضرها بعض تلاميذ الفوج (تُعدّ حصصاً من
    // دورتهم فتقع بين حصصها بحسب تاريخها).
    final columns = _GridColumn.merge(sessions, grid.reviewSessions);
    final tableWidth = nameWidth + columns.length * cellWidth + totalsWidth;
    final today = DateKey.of(DateTime.now());
    final headerHeight = AttendanceGridTable.headerHeight(context);
    final rowHeight = AttendanceGridTable.rowHeight(context);
    String starts(SessionRow s) =>
        tr(' · تبدأ {0}', [DateKey.formatMinutes(s.startMinutes)]);

    Widget header(SessionRow s) {
      final cancelled = !SessionStatus.fromCode(s.status).countsInCycle;
      final open = onSessionTap;
      final move = onDateTap;
      final editable = gridSessionEditable(s, today);
      Widget number = Text(
        cancelled ? '—' : '${s.sessionNumber ?? ''}',
        style: text.labelLarge!.copyWith(
          color: cancelled ? p.textMuted : p.text,
        ),
      );
      if (open != null && editable) {
        number = InkWell(
          key: ValueKey('grid-session-${s.id}'),
          onTap: () => open(s),
          child: SizedBox(
            width: cellWidth,
            child: Center(child: number),
          ),
        );
      }
      Widget date = Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          _shortDate(s.date),
          style: text.labelSmall!.copyWith(
            decoration: cancelled
                ? TextDecoration.lineThrough
                : move != null && editable
                ? TextDecoration.underline
                : null,
            color: move != null && editable && !cancelled ? p.accent : null,
          ),
        ),
      );
      if (move != null && editable) {
        date = Tooltip(
          message: tr('تغيير تاريخ الحصة'),
          child: InkWell(
            key: ValueKey('grid-date-${s.id}'),
            onTap: () => move(s),
            child: SizedBox(
              width: cellWidth,
              child: Center(child: date),
            ),
          ),
        );
      }
      return SizedBox(
        width: cellWidth,
        height: headerHeight,
        child: Semantics(
          label: cancelled
              ? tr('حصة ملغاة {0}', [_shortDate(s.date)])
              : tr('حصة {0} {1}', [s.sessionNumber ?? '', _shortDate(s.date)]) +
                    starts(s),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _TimeLine(cancelled ? null : s.startMinutes),
              number,
              const SizedBox(height: 2),
              date,
            ],
          ),
        ),
      );
    }

    // حصة مراجعة حضرها بعض تلاميذ الفوج ضيوفاً: حصة من دورتهم بعنوان «م» بدل رقم الحصة.
    Widget reviewHeader(SessionRow s) => SizedBox(
      width: cellWidth,
      height: headerHeight,
      child: Semantics(
        label: tr('حصة مراجعة {0}', [_shortDate(s.date)]) + starts(s),
        excludeSemantics: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _TimeLine(s.startMinutes),
            Text(tr('م'), style: text.labelLarge!.copyWith(color: p.accent)),
            const SizedBox(height: 2),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(_shortDate(s.date), style: text.labelSmall),
            ),
          ],
        ),
      ),
    );

    return ClayContainer.flat(
      padding: EdgeInsets.zero,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: tableWidth,
          child: Column(
            children: [
              Container(
                height: headerHeight,
                color: p.surfacePressed,
                child: Row(
                  children: [
                    SizedBox(
                      width: nameWidth,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ClaySpacing.md,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(tr('التلميذ')),
                        ),
                      ),
                    ),
                    for (final c in columns)
                      c.review ? reviewHeader(c.session) : header(c.session),
                    SizedBox(
                      width: totalsWidth,
                      child: Center(
                        child: Text(tr('حضور'), style: text.labelMedium),
                      ),
                    ),
                  ],
                ),
              ),
              WindowedRows(
                count: rows.length,
                extent: rowHeight,
                itemBuilder: (context, i) => _GridRow(
                  student: rows[i],
                  sessions: sessions,
                  columns: columns,
                  cellWidth: cellWidth,
                  today: today,
                  onCellTap: onCellTap,
                  onStudentTap: onStudentTap == null
                      ? null
                      : (student) => onStudentTap!(grid, student),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// سطر وقت صغير `HH:mm` في الشبكة: بداية الحصة فوق رقمها، ودخول التلميذ فوق علامته. بلا وقت يبقى
/// مكانه فارغاً بالارتفاع نفسه، فتبقى الأرقام والعلامات على خط واحد. قارئ الشاشة يقرؤه من وصف
/// العمود أو الخانة.
class _TimeLine extends StatelessWidget {
  const _TimeLine(this.minutes);

  /// دقائق اليوم، أو `null`.
  final int? minutes;

  static const double _lineHeight = 1.25;

  static double heightOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(ClayFontSize.caption) *
      _lineHeight;

  @override
  Widget build(BuildContext context) {
    final minutes = this.minutes;
    return SizedBox(
      height: heightOf(context),
      child: minutes == null
          ? null
          : ExcludeSemantics(
              child: Text(
                DateKey.formatMinutes(minutes),
                textDirection: TextDirection.ltr,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelSmall!
                    .copyWith(height: _lineHeight, color: context.palette.text),
              ),
            ),
    );
  }
}

/// عمود في الشبكة: حصة من حصص الدورة أو حصة مراجعة هي حصة من دورة من حضرها ضيفاً.
class _GridColumn {
  const _GridColumn(this.session, {required this.review});

  final SessionRow session;
  final bool review;

  /// الأعمدة بالترتيب الزمني (التاريخ ثم وقت البداية، ثم الحصة العامة قبل المراجعة، ثم المعرّف).
  static List<_GridColumn> merge(
    List<SessionRow> sessions,
    List<SessionRow> reviews,
  ) =>
      [
        for (final s in sessions) _GridColumn(s, review: false),
        for (final s in reviews) _GridColumn(s, review: true),
      ]..sort((a, b) {
        final byDate = a.session.date.compareTo(b.session.date);
        if (byDate != 0) return byDate;
        final byStart = a.session.startMinutes.compareTo(
          b.session.startMinutes,
        );
        if (byStart != 0) return byStart;
        if (a.review != b.review) return a.review ? 1 : -1;
        return a.session.id.compareTo(b.session.id);
      });
}

class _GridRow extends StatelessWidget {
  const _GridRow({
    required this.student,
    required this.sessions,
    required this.columns,
    required this.cellWidth,
    required this.today,
    this.onCellTap,
    this.onStudentTap,
  });

  final GridStudent student;
  final String today;
  final GridCellTap? onCellTap;
  final ValueChanged<GridStudent>? onStudentTap;

  /// حصص الدورة العامة (للمجموع)، و[columns] كل أعمدة الشبكة بترتيبها الزمني.
  final List<SessionRow> sessions;
  final List<_GridColumn> columns;
  final double cellWidth;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final counted = sessions
        .where((s) => SessionStatus.fromCode(s.status).countsInCycle)
        .length;
    // الحصص المحسوبة (غير الملغاة) بالترتيب: من دفع شهره تُدفع أولى حصصه بقدر ما دفع. وحصة المراجعة
    // خلية لمن هو ضيف فيها (حصة من دورته)، وفراغ لغيره، ولا تدخل ترتيب التسديد.
    var position = 0;
    final cells = <Widget>[];
    // خانة تُضغط لتغيير الحضور (الإدارة): حصة اليوم أو ما قبله غير ملغاة.
    Widget tappable(SessionRow s, Widget cell) {
      final tap = onCellTap;
      if (tap == null || !gridSessionEditable(s, today)) return cell;
      // الصف يبقى وحدة واحدة لقارئ الشاشة؛ وتغيير الحضور له من ورقة الحصة (عنوان العمود).
      return GestureDetector(
        key: ValueKey('grid-cell-${s.id}-${student.studentId}'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => tap(s, student),
        child: cell,
      );
    }

    for (final c in columns) {
      final s = c.session;
      if (c.review) {
        cells.add(
          student.reviewSessionIds.contains(s.id)
              ? tappable(
                  s,
                  _Cell(
                    width: cellWidth,
                    status: student.cells[s.id],
                    enteredAt: student.enteredAt[s.id],
                    cancelled: false,
                    review: true,
                  ),
                )
              : SizedBox(width: cellWidth),
        );
        continue;
      }
      final cancelled = !SessionStatus.fromCode(s.status).countsInCycle;
      cells.add(
        tappable(
          s,
          _Cell(
            width: cellWidth,
            status: student.cells[s.id],
            enteredAt: cancelled ? null : student.enteredAt[s.id],
            cancelled: cancelled,
            visited: student.otherGroups.containsKey(s.id),
            visitedGroup: student.otherGroups[s.id],
            paid: cancelled ? null : student.paidFor(s.id, position),
            credit:
                !cancelled &&
                student.coveredSessions != null &&
                student.creditFor(s.id, position),
          ),
        ),
      );
      if (!cancelled) position++;
    }
    // R9: سطر التلميذ المجاني واسمه بلون نوعه.
    final free = student.free;
    final freeColor = free == null ? null : freeKindColor(free);
    Widget name = Padding(
      padding: const EdgeInsets.symmetric(horizontal: ClaySpacing.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: FreeKindText(
          student.leftGroup ? tr('{0} (غادر)', [student.name]) : student.name,
          kind: student.leftGroup ? null : free,
          maxLines: 2,
          style: text.bodyMedium!.copyWith(
            color: student.leftGroup ? p.textMuted : p.text,
            fontWeight: freeColor == null ? null : FontWeight.w600,
            decoration: onStudentTap == null ? null : TextDecoration.underline,
            decorationColor: p.textMuted,
          ),
        ),
      ),
    );
    final open = onStudentTap;
    if (open != null) {
      name = InkWell(
        key: ValueKey('grid-student-${student.studentId}'),
        onTap: () => open(student),
        child: name,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: free == null
            ? null
            : freeColor!.withValues(alpha: freeKindRowAlpha(free)),
        border: Border(
          bottom: BorderSide(color: p.outline.withValues(alpha: 0.4)),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: AttendanceGridTable.nameWidth,
            height: AttendanceGridTable.rowHeight(context),
            child: Semantics(label: free?.label, child: name),
          ),
          ...cells,
          SizedBox(
            width: AttendanceGridTable.totalsWidth,
            child: Center(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '${student.presentTotal(sessions)}/${student.sessionsTotal(counted)}',
                  style: text.labelMedium,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// خلية حضور: مربع تدل علامته على الحضور (✓ حاضر، ✗ غائب، رمز «برخصة»)، ولونه على الدفع:
/// **أزرق** لحصة مدفوعة (حتى قبل أن يحضرها)، و**أحمر** لمن حضر ولم يدفع، وبلا لون لما سوى ذلك.
/// ومن غاب عن حصة لم يدفعها تبقى خليته فارغة (لا ✗).
/// حيث لا تُحسب المدفوعات (تطبيق الأستاذ) تبقى العلامة وحدها. والحصة الملغاة خلية فارغة. الحالة
/// تُقرأ أيضاً بقارئ الشاشة لا باللون فقط.
class _Cell extends StatelessWidget {
  const _Cell({
    required this.width,
    required this.status,
    required this.cancelled,
    this.enteredAt,
    this.paid,
    this.credit = false,
    this.review = false,
    this.visited = false,
    this.visitedGroup,
  });

  final double width;

  /// حضرها في فوج آخر لنفس المادة (R25)، ورقم ذلك الفوج إن كان ظاهراً.
  final bool visited;
  final int? visitedGroup;

  /// حصة دُفعت في الشهر السابق (رصيد التحاق في منتصفه أو غياب برخصة): زرقاء بإطار أبيض.
  final bool credit;
  final AttendanceStatus? status;
  final bool cancelled;

  /// وقت دخوله إلى الحصة (مللي ثانية)، فوق مربعه.
  final int? enteredAt;

  /// حصة مراجعة هي حصة من دورة التلميذ (تُذكر لقارئ الشاشة).
  final bool review;

  /// هل الحصة مدفوعة؟ `null` إن لم تُحسب المدفوعات.
  final bool? paid;

  static const double _box = 34;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (IconData?, Color, String) look = cancelled
        ? (null, p.outline, tr('ملغاة'))
        : switch (status) {
            AttendanceStatus.present => (
              ClayIcons.check,
              p.status.success,
              tr('حاضر'),
            ),
            AttendanceStatus.absent => (
              ClayIcons.close,
              p.status.danger,
              tr('غائب'),
            ),
            AttendanceStatus.excused => (
              Icons.remove_circle_outline_outlined,
              p.status.excused,
              tr('غائب برخصة'),
            ),
            null => (null, p.outline, tr('لم يُسجَّل')),
          };
    final unpaidAttended = paid == false && status == AttendanceStatus.present;
    // غاب عن حصة لم يدفعها: لا ✗ ولا لون، لأنه لم يدفع الحصة ولم يحضرها (قد يكون انقطع مدة). الغياب
    // يبقى مسجَّلاً، فتظهر ✗ إن دفع الحصة بعدها، ويقرؤه قارئ الشاشة.
    final unpaidAbsent = paid == false && status == AttendanceStatus.absent;
    final Color? fill = cancelled
        ? null
        : paid == true
        ? p.status.info
        : unpaidAttended
        ? p.status.danger
        : null;
    final payment = cancelled || paid == null
        ? ''
        : paid!
        ? (credit ? tr(' · مدفوعة من الشهر السابق') : tr(' · مدفوعة'))
        : unpaidAttended || unpaidAbsent
        ? tr(' · لم يدفع')
        : '';
    final elsewhere = !visited
        ? ''
        : visitedGroup == null
        ? tr(' · في فوج آخر')
        : tr(' · في الفوج {0}', [visitedGroup]);
    final entered = enteredAt == null
        ? null
        : DateKey.minutesOf(DateTime.fromMillisecondsSinceEpoch(enteredAt!));
    final entry = entered == null
        ? ''
        : tr(' · دخل {0}', [DateKey.formatMinutes(entered)]);
    Widget marked(Widget box) => !visited
        ? box
        : Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              box,
              Positioned(
                bottom: -7,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border.all(color: p.outline),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    visitedGroup == null
                        ? tr('ف؟')
                        : tr('ف{0}', [visitedGroup]),
                    style: TextStyle(
                      color: p.text,
                      fontSize: 10,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          );
    return SizedBox(
      width: width,
      child: Center(
        child: Semantics(
          label:
              '${look.$3}$payment$elsewhere'
              '${review ? tr(' · حصة مراجعة') : ''}$entry',
          excludeSemantics: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _TimeLine(entered),
              const SizedBox(height: 2),
              // العلامة في مكان المربع دائماً، فتبقى علامات الصف على خط واحد.
              SizedBox(
                height: _box,
                child: Center(
                  child: marked(
                    fill != null
                        ? Container(
                            width: _box,
                            height: _box,
                            decoration: BoxDecoration(
                              color: fill,
                              borderRadius: BorderRadius.circular(
                                ClayRadius.sm,
                              ),
                              border: credit
                                  ? Border.all(color: Colors.white, width: 2)
                                  : null,
                              boxShadow: credit
                                  ? [BoxShadow(color: fill, spreadRadius: 1.5)]
                                  : null,
                            ),
                            child: look.$1 == null
                                ? null
                                : ClayIcon(
                                    look.$1,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                          )
                        : unpaidAbsent
                        ? const SizedBox(width: _box, height: _box)
                        : look.$1 == null
                        ? Text(
                            '·',
                            style: TextStyle(
                              color: look.$2,
                              fontSize: 20,
                              height: 1,
                            ),
                          )
                        : ClayIcon(look.$1, color: look.$2, size: 24),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    this.showPayment = false,
    this.showReview = false,
    this.free = const {},
  });

  /// أنواع المجاني الظاهرة في الشبكة (R9).
  final Set<FreeKind> free;

  /// هل تُحسب المدفوعات؟ فيُشرح لونا المربعين.
  final bool showPayment;

  /// هل في الدورة حصة مراجعة؟ فيُشرح عنوانها «م».
  final bool showReview;

  @override
  Widget build(BuildContext context) {
    final badges = Wrap(
      spacing: ClaySpacing.sm,
      runSpacing: ClaySpacing.xs,
      children: [
        ClayBadge(label: tr('حاضر'), tone: ClayTone.success),
        ClayBadge(label: tr('غائب'), tone: ClayTone.danger),
        ClayBadge(label: tr('غائب برخصة'), tone: ClayTone.excused),
        if (showPayment) ...[
          ClayBadge(label: tr('مربع أزرق: حصة مدفوعة'), tone: ClayTone.info),
          ClayBadge(
            label: tr('أزرق بإطار: دُفعت في الشهر السابق'),
            tone: ClayTone.info,
          ),
          ClayBadge(
            label: tr('مربع أحمر: حضر ولم يدفع'),
            tone: ClayTone.danger,
          ),
          ClayBadge(
            label: tr('خانة فارغة: غاب عن حصة لم يدفعها'),
            tone: ClayTone.neutral,
          ),
        ],
        if (showReview)
          ClayBadge(
            label: tr('م: حصة مراجعة من دورة من حضرها'),
            tone: ClayTone.info,
          ),
        for (final kind in FreeKind.values)
          if (free.contains(kind))
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.sm,
                vertical: 2,
              ),
              decoration: BoxDecoration(
                color: freeKindColor(kind)
                    .withValues(alpha: kind == FreeKind.none ? 1 : 0.16),
                borderRadius: BorderRadius.circular(ClayRadius.sm),
              ),
              child: Text(
                tr('سطر {0}: {1}', [
                  switch (kind) {
                    FreeKind.school => 'برتقالي',
                    FreeKind.teacher => 'بنفسجي',
                    FreeKind.none => 'أصفر',
                  },
                  kind.label,
                ]),
                style: Theme.of(context).textTheme.labelMedium!.copyWith(
                  color: kind == FreeKind.none
                      ? FreeKindText.onYellow
                      : freeKindColor(kind),
                ),
              ),
            ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('فوق رقم الحصة وقت بدايتها، وفوق علامة التلميذ وقت دخوله.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: ClaySpacing.xs),
        badges,
      ],
    );
  }
}
