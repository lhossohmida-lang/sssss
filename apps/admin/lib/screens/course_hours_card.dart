import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'teacher_balance_card.dart';
import 'teacher_pay_dialog.dart';

/// وقت الحصة الفعلي وساعات أستاذ فوج الدورة.
final sessionTimeServiceProvider = Provider<SessionTimeService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return SessionTimeService(
    runtime.db,
    runtime.writer,
    ref.watch(payoutServiceProvider),
  );
});

/// «السبت 14/11» من `2026-11-14`.
String _dayText(String date) =>
    '${trWeekday(DateKey.weekday(date))} '
    '${SessionRescheduleService.shortDate(date)}';

String _range(int start, int end) =>
    '${DateKey.formatMinutes(start)}–${DateKey.formatMinutes(end)}';

/// «ساعات الأستاذ» في صفحة فوج الدورة: مجموع ساعات حصصه × سعر الساعة = حقه، ثم سطر لكل حصة بوقت بدايتها
/// ونهايتها ومبلغها. ضغط السطر يسجّل وقتها الفعلي. المبلغ هو نفسه في «خلاص الأساتذة» ووصل الأستاذ.
class CourseHoursCard extends ConsumerStatefulWidget {
  const CourseHoursCard({required this.grid, super.key});

  final GroupGrid grid;

  @override
  ConsumerState<CourseHoursCard> createState() => _CourseHoursCardState();
}

class _CourseHoursCardState extends ConsumerState<CourseHoursCard> {
  /// ما يظهر من حصص دورة طويلة قبل «عرض كل الحصص»، كي لا تنزل الشبكة تحت البطاقة.
  static const int _latest = 3;

  late Future<TeacherHours> _hours = _load();
  bool _showAll = false;

  /// يُعاد مع كل شبكة جديدة (حضور، إغلاق حصة، وقت سُجّل، سعر ساعة تغيّر) كبطاقة مال الفوج.
  Future<TeacherHours> _load() =>
      ref.read(sessionTimeServiceProvider).courseHours(widget.grid.group.id);

  @override
  void didUpdateWidget(CourseHoursCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.grid, widget.grid)) _hours = _load();
  }

  Future<void> _edit(SessionHours session, int hourlyRate) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          SessionTimeDialog(session: session, hourlyRate: hourlyRate),
    );
    if (saved == null || !mounted) return;
    final group = widget.grid.group;
    ref
      ..invalidate(teacherAccountProvider(group.id))
      ..invalidate(teacherAccountsProvider(group.teacherId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved
              ? tr('سُجّل وقت حصة {0}', [_dayText(session.date)])
              : tr('حصة {0}: عاد وقتها كما بُرمج', [_dayText(session.date)]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.groups, PermissionAction.edit);
    return FutureBuilder<TeacherHours>(
      future: _hours,
      builder: (context, snapshot) {
        final hours = snapshot.data;
        if (hours == null) return const SizedBox.shrink();
        // الأحدث أولاً: هي التي يُسجَّل وقتها.
        final sessions = hours.sessions.reversed.toList();
        final folded = !_showAll && sessions.length > _latest + 1;
        final shown = folded ? sessions.take(_latest).toList() : sessions;
        return Padding(
          padding: const EdgeInsets.only(bottom: ClaySpacing.md),
          child: ClayCard(
            key: const ValueKey('course-hours'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('ساعات الأستاذ'), style: text.titleSmall),
                const SizedBox(height: ClaySpacing.sm),
                _HoursTotal(hours: hours),
                if (hours.roundedPerSession) ...[
                  const SizedBox(height: ClaySpacing.xs),
                  Text(
                    tr('مبلغ كل حصة مقرَّب إلى أقرب 10 دج، والمجموع مجموعها.'),
                    key: const ValueKey('course-hours-rounded'),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                ],
                const SizedBox(height: ClaySpacing.sm),
                if (sessions.isEmpty)
                  Text(
                    tr('لا حصة بدأت بعد. تظهر كل حصة هنا حين يحين موعدها.'),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  )
                else if (canEdit)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.xs),
                    child: Text(
                      tr('اضغط حصة لتسجيل وقت بدايتها ونهايتها.'),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                  ),
                for (final session in shown) ...[
                  Divider(height: 1, color: p.outline.withValues(alpha: 0.5)),
                  _SessionLine(
                    key: ValueKey('course-hours-${session.sessionId}'),
                    session: session,
                    onTap: canEdit
                        ? () => unawaited(_edit(session, hours.hourlyRate))
                        : null,
                  ),
                ],
                if (sessions.length > _latest + 1)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const ValueKey('course-hours-all'),
                      onPressed: () => setState(() => _showAll = !_showAll),
                      child: Text(
                        folded
                            ? tr('عرض كل الحصص ({0})', [sessions.length])
                            : tr('عرض آخر الحصص فقط'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// «مجموع الساعات × سعر الساعة = حق الأستاذ».
class _HoursTotal extends StatelessWidget {
  const _HoursTotal({required this.hours});

  final TeacherHours hours;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    Widget cell(String label, String value, Color color) => Expanded(
      child: Column(
        children: [
          Text(label, style: text.bodySmall, textAlign: TextAlign.center),
          const SizedBox(height: ClaySpacing.xs),
          // بخط كبير يصغر العدد ليبقى في سطره.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: text.titleMedium!.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
    Widget sign(String value) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: ClaySpacing.xs),
      child: Text(value, style: text.titleMedium!.copyWith(color: p.textMuted)),
    );
    return Row(
      key: const ValueKey('course-hours-total'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        cell(
          tr('مجموع الساعات'),
          PayoutLine.durationLabel(hours.minutes),
          p.text,
        ),
        sign('×'),
        cell(tr('سعر الساعة'), Money.format(hours.hourlyRate), p.text),
        sign('='),
        cell(tr('حق الأستاذ'), Money.format(hours.amount), p.status.info),
      ],
    );
  }
}

/// سطر حصة: يومها ووقتها، ومدتها وهل سُجّل وقتها، ومبلغها.
class _SessionLine extends StatelessWidget {
  const _SessionLine({required this.session, this.onTap, super.key});

  final SessionHours session;

  /// `null` لمن لا يملك تعديل الأفواج: السطر للعرض فقط.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ClayRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: ClaySpacing.minTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // بخط كبير ينزل الوقت كله إلى سطر، ولا ينكسر في وسطه.
                      Wrap(
                        spacing: ClaySpacing.sm,
                        children: [
                          Text(_dayText(session.date), style: text.bodyMedium),
                          Text(
                            _range(session.start, session.end),
                            softWrap: false,
                            style: text.titleSmall,
                          ),
                        ],
                      ),
                      Text(
                        [
                          PayoutLine.durationLabel(session.minutes),
                          if (!session.counted)
                            tr('تُحسب حين تنتهي الحصة')
                          else if (session.recorded)
                            tr('وقت مسجَّل')
                          else
                            tr('كما بُرمجت'),
                        ].join(' · '),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: ClaySpacing.sm),
                Text(
                  session.counted ? Money.format(session.amount) : '—',
                  style: text.titleSmall,
                ),
                if (onTap != null) ...[
                  const SizedBox(width: ClaySpacing.sm),
                  ClayIcon(ClayIcons.edit, size: 18, color: p.textMuted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// نافذة وقت الحصة: بدايتها ونهايتها الفعليتان. تُعيد `true` إن حُفظ وقت، و`false` إن عادت كما بُرمجت.
class SessionTimeDialog extends ConsumerStatefulWidget {
  const SessionTimeDialog({
    required this.session,
    required this.hourlyRate,
    super.key,
  });

  final SessionHours session;
  final int hourlyRate;

  @override
  ConsumerState<SessionTimeDialog> createState() => _SessionTimeDialogState();
}

class _SessionTimeDialogState extends ConsumerState<SessionTimeDialog> {
  late int _start = widget.session.start;
  late int _end = widget.session.end;
  bool _busy = false;
  String? _error;

  Future<void> _pick({required bool start}) async {
    final picked = await showClayTimePicker(
      context,
      title: start ? tr('وقت بداية الحصة') : tr('وقت نهاية الحصة'),
      initial: start ? _start : _end,
      minuteStep: 1,
    );
    if (picked == null || !mounted) return;
    _set(start: start, minutes: picked);
  }

  void _set({required bool start, required int minutes}) => setState(() {
    _error = null;
    if (start) {
      _start = minutes;
    } else {
      _end = minutes;
    }
  });

  Future<void> _save({required bool programmed}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(sessionTimeServiceProvider)
          .setActual(
            widget.session.sessionId,
            start: programmed ? null : _start,
            end: programmed ? null : _end,
          );
      if (mounted) Navigator.of(context).pop(!programmed);
    } on ValidationException catch (e) {
      if (mounted) {
        setState(
          () => _error = tr(e.errors.values.firstOrNull ?? 'تعذّر الحفظ'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final session = widget.session;
    // «الآن» وقت من يوم الحصة وحده.
    final today = session.date == DateKey.of(DateTime.now());
    final valid = _end > _start;
    Widget time(String label, int minutes, {required bool start}) => Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.bodyMedium),
          const SizedBox(height: ClaySpacing.xs),
          Row(
            children: [
              Expanded(
                child: ClayButton(
                  key: ValueKey(start ? 'session-start' : 'session-end'),
                  label: DateKey.formatMinutes(minutes),
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => _pick(start: start),
                ),
              ),
              if (today) ...[
                const SizedBox(width: ClaySpacing.md),
                ClayButton(
                  key: ValueKey(
                    start ? 'session-start-now' : 'session-end-now',
                  ),
                  label: tr('الآن'),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _set(
                    start: start,
                    minutes: DateKey.minutesOf(DateTime.now()),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
    return ClayDialog(
      title: tr('وقت الحصة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('{0} · مبرمجة {1}', [
              _dayText(session.date),
              _range(session.programmedStart, session.programmedEnd),
            ]),
            style: text.bodyMedium!.copyWith(color: p.textMuted),
          ),
          time(tr('بدأت'), _start, start: true),
          time(tr('انتهت'), _end, start: false),
          const SizedBox(height: ClaySpacing.md),
          Text(
            valid
                ? tr('المدة {0} · حق الأستاذ {1}', [
                    PayoutLine.durationLabel(_end - _start),
                    Money.format(
                      PayoutLine.session(
                        sessionId: session.sessionId,
                        date: session.date,
                        start: _start,
                        end: _end,
                        hourlyRate: widget.hourlyRate,
                      ).earned,
                    ),
                  ])
                : tr('وقت النهاية يجب أن يكون بعد وقت البداية'),
            key: const ValueKey('session-time-preview'),
            style: text.bodyMedium!.copyWith(
              color: valid ? p.text : p.status.danger,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: ClaySpacing.sm),
            Text(
              _error!,
              key: const ValueKey('session-time-error'),
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          ],
        ],
      ),
      actions: [
        ClayButton(
          key: const ValueKey('session-time-save'),
          label: tr('حفظ الوقت'),
          loading: _busy,
          onPressed: valid ? () => _save(programmed: false) : null,
        ),
        if (session.recorded)
          ClayButton(
            key: const ValueKey('session-time-programmed'),
            label: tr('كما هو مبرمج'),
            kind: ClayButtonKind.secondary,
            onPressed: _busy ? null : () => _save(programmed: true),
          ),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
