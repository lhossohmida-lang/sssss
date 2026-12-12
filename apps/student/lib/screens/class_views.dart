import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// دفعات فترة رسوم قسم بوصولاتها.
final _feePaymentsProvider = StreamProvider.autoDispose
    .family<List<ClassFeePaymentRow>, String>(
      (ref, feeId) => ref.watch(classFeeServiceProvider).watchPayments(feeId),
    );

/// هل التلميذ في قسم من أقسام المدرسة الخاصة (له برنامج قسم أو رسوم قسم)؟
bool childHasClass(WidgetRef ref, String studentId) {
  if (!ref.watch(featureFlagsProvider).privateClasses) return false;
  final week = ref.watch(childClassWeekProvider(studentId)).value;
  final fees = ref.watch(childClassFeesProvider(studentId)).value;
  return (week?.isNotEmpty ?? false) || (fees?.isNotEmpty ?? false);
}

/// يعرض صفحة القسم أو صفحة الأفواج: لمن في قسم فقط القسمَ، ولمن له الاثنان شريحتين للاختيار.
class ClassOrGroups extends ConsumerStatefulWidget {
  const ClassOrGroups({
    required this.studentId,
    required this.groups,
    required this.classes,
    super.key,
  });

  final String studentId;
  final Widget groups;
  final WidgetBuilder classes;

  @override
  ConsumerState<ClassOrGroups> createState() => _ClassOrGroupsState();
}

class _ClassOrGroupsState extends ConsumerState<ClassOrGroups> {
  bool _showClass = true;

  @override
  Widget build(BuildContext context) {
    if (!childHasClass(ref, widget.studentId)) return widget.groups;
    final enrolments = ref
        .watch(studentProfileProvider(widget.studentId))
        .value
        ?.enrolments;
    final hasGroups =
        ref.watch(featureFlagsProvider).supportGroups &&
        (enrolments?.isNotEmpty ?? false);
    if (!hasGroups) return widget.classes(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ClaySpacing.screenPadding,
          ),
          child: Wrap(
            spacing: ClaySpacing.sm,
            children: [
              ClayChip(
                key: const Key('view-class'),
                label: 'القسم',
                selected: _showClass,
                onTap: () => setState(() => _showClass = true),
              ),
              ClayChip(
                key: const Key('view-groups'),
                label: 'أفواج الدعم',
                selected: !_showClass,
                onTap: () => setState(() => _showClass = false),
              ),
            ],
          ),
        ),
        Expanded(child: _showClass ? widget.classes(context) : widget.groups),
      ],
    );
  }
}

/// لون حال الحضور.
ClayTone attendanceTone(AttendanceStatus status) => switch (status) {
  AttendanceStatus.present => ClayTone.success,
  AttendanceStatus.absent => ClayTone.danger,
  AttendanceStatus.excused => ClayTone.excused,
};

/// سجل حضور التلميذ في قسمه: عدّادات ثم الحصص الأحدث أولاً.
class ClassAttendanceView extends ConsumerWidget {
  const ClassAttendanceView({required this.studentId, super.key});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    return ref
        .watch(childClassAttendanceProvider(studentId))
        .when(
          loading: () => const ClaySkeletonList(),
          error: (_, _) => ClayErrorView(
            message: 'تعذّرت قراءة حضور القسم',
            onRetry: () => ref.invalidate(childClassAttendanceProvider),
          ),
          data: (records) {
            if (records.isEmpty) {
              return const ClayEmptyView(
                title: 'لا حضور مسجّل بعد',
                message: 'يظهر هنا حضوره في حصص القسم',
                icon: ClayIcons.attendance,
              );
            }
            int count(AttendanceStatus s) =>
                records.where((r) => r.status == s).length;
            final late = records.where((r) => r.lateMinutes > 0).length;
            return ListView(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              children: [
                ClayCard(
                  flat: true,
                  child: Text(
                    'حضر ${count(AttendanceStatus.present)} · '
                    'غاب ${count(AttendanceStatus.absent)} · '
                    'بعذر ${count(AttendanceStatus.excused)}'
                    '${late > 0 ? ' · تأخر $late مرة' : ''}',
                    key: const Key('class-attendance-summary'),
                    style: text.titleSmall,
                  ),
                ),
                const SizedBox(height: ClaySpacing.md),
                for (final r in records)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title: r.subjectName,
                      subtitle:
                          '${teacherDayLabel(r.date)} · '
                          '${DateKey.formatMinutes(r.startMinutes)}',
                      trailing: [
                        if (r.lateMinutes > 0)
                          ClayBadge(
                            label: 'تأخر ${r.lateMinutes} د',
                            tone: ClayTone.warning,
                          ),
                        ClayBadge(
                          label: r.status.label,
                          tone: attendanceTone(r.status),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        );
  }
}

/// رسوم القسم: ما بقي عليه وشارة «متأخر»، ثم كل فترة بما دُفع منها ووصولاتها (عرض فقط).
class ClassFeesView extends ConsumerWidget {
  const ClassFeesView({required this.studentId, super.key});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final grace = ref.watch(classFeeGraceDaysProvider);
    final service = ref.watch(classFeeServiceProvider);
    return ref
        .watch(childClassFeesProvider(studentId))
        .when(
          loading: () => const ClaySkeletonList(),
          error: (_, _) => ClayErrorView(
            message: 'تعذّرت قراءة رسوم القسم',
            onRetry: () => ref.invalidate(childClassFeesProvider),
          ),
          data: (items) {
            if (items.isEmpty) {
              return const ClayEmptyView(
                title: 'لا رسوم مسجّلة بعد',
                message: 'تظهر هنا رسوم القسم ووصولاتها',
                icon: ClayIcons.receipt,
              );
            }
            final today = DateKey.of(DateTime.now());
            final status = service.summarize(
              items,
              graceDays: grace,
              on: today,
            );
            return ListView(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              children: [
                ClayCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'المتبقي من رسوم القسم',
                              style: text.bodyMedium,
                            ),
                          ),
                          ClayBadge(
                            label: status.state.label,
                            tone: _stateTone(status.state),
                          ),
                        ],
                      ),
                      Text(
                        Money.format(status.owed),
                        key: const Key('class-fees-owed'),
                        style: text.headlineSmall!.copyWith(
                          color: status.state == ClassFeeState.late
                              ? p.status.danger
                              : p.text,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: ClaySpacing.md),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: _FeeCard(
                      item: item,
                      state: item.state(today, grace),
                    ),
                  ),
              ],
            );
          },
        );
  }

  static ClayTone _stateTone(ClassFeeState state) => switch (state) {
    ClassFeeState.paid => ClayTone.success,
    ClassFeeState.late => ClayTone.danger,
    ClassFeeState.partial || ClassFeeState.unpaid => ClayTone.warning,
    ClassFeeState.none => ClayTone.neutral,
  };
}

class _FeeCard extends ConsumerWidget {
  const _FeeCard({required this.item, required this.state});

  final ClassFeeItem item;
  final ClassFeeState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final payments =
        ref.watch(_feePaymentsProvider(item.fee.id)).value ??
        const <ClassFeePaymentRow>[];
    return ClayCard(
      flat: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.fee.note.isNotEmpty
                      ? item.fee.note
                      : '${item.fee.fromDate} ← ${item.fee.toDate}',
                  style: text.titleSmall,
                ),
              ),
              ClayBadge(
                label: state.label,
                tone: ClassFeesView._stateTone(state),
              ),
            ],
          ),
          Text(
            'المطلوب ${Money.format(item.due)} · دُفع ${Money.format(item.paid)}'
            ' · الباقي ${Money.format(item.remaining)}',
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
          for (final payment in payments)
            Text(
              'وصل ${payment.receiptNumber} · ${Money.format(payment.amount)} · '
              '${paymentDateText(payment.paidAt)}',
              style: text.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// حصص قسم الابن اليوم وتنبيه رسوم القسم المتأخرة (في الرئيسية).
class ClassTodayCard extends ConsumerWidget {
  const ClassTodayCard({required this.studentId, super.key});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!childHasClass(ref, studentId)) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final today = DateKey.of(DateTime.now());
    final day =
        ref
            .watch(childClassDayProvider((studentId: studentId, date: today)))
            .value ??
        const <ClassDayItem>[];
    final fees =
        ref.watch(childClassFeesProvider(studentId)).value ??
        const <ClassFeeItem>[];
    final status = ref
        .watch(classFeeServiceProvider)
        .summarize(
          fees,
          graceDays: ref.watch(classFeeGraceDaysProvider),
          on: today,
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (status.state == ClassFeeState.late)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
              child: ClayCard(
                key: const Key('class-fee-late'),
                flat: true,
                child: Text(
                  'رسوم القسم متأخرة: بقي ${Money.format(status.owed)}. '
                  'يُرجى تسويتها لدى الإدارة.',
                  style: text.bodyMedium!.copyWith(color: p.status.danger),
                ),
              ),
            ),
          ClayCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('حصص القسم اليوم', style: text.titleSmall),
                const SizedBox(height: ClaySpacing.xs),
                if (day.isEmpty)
                  Text(
                    'لا حصص في القسم اليوم',
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                for (final item in day)
                  Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.xs),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${item.timeText} · ${item.subjectName}'
                            '${item.teacherName.isEmpty ? '' : ' · ${item.substituteName ?? item.teacherName}'}',
                            style: text.bodyMedium,
                          ),
                        ),
                        if (item.cancelled)
                          const ClayBadge(
                            label: 'أُلغيت',
                            tone: ClayTone.danger,
                          )
                        else if (item.myStatus != null)
                          ClayBadge(
                            label: item.myStatus!.label,
                            tone: attendanceTone(item.myStatus!),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// مدخل «ملاحظات الأساتذة» بعدد غير المقروء (في الرئيسية).
class NotesEntry extends ConsumerWidget {
  const NotesEntry({required this.studentId, super.key});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(childNotesProvider(studentId)).value;
    if (notes == null || notes.isEmpty) return const SizedBox.shrink();
    final unread = ref.watch(childUnreadNotesProvider(studentId)).value ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayListTile(
        key: const Key('notes-entry'),
        title: 'ملاحظات الأساتذة',
        subtitle: unread > 0
            ? '$unread ملاحظة جديدة'
            : '${notes.length} ملاحظة',
        onTap: () => context.push('/notes'),
        trailing: [
          if (unread > 0) ClayBadge(label: '$unread', tone: ClayTone.danger),
          const Icon(Icons.chevron_left_rounded),
        ],
      ),
    );
  }
}

/// ملاحظات الأساتذة عن الابن المختار: تصير مقروءة عند فتحها.
class ChildNotesScreen extends ConsumerStatefulWidget {
  const ChildNotesScreen({super.key});

  @override
  ConsumerState<ChildNotesScreen> createState() => _ChildNotesScreenState();
}

class _ChildNotesScreenState extends ConsumerState<ChildNotesScreen> {
  final Set<String> _marked = {};

  void _markRead(String studentId) {
    if (!_marked.add(studentId)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(studentNoteServiceProvider).markAllRead(studentId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final child = ref.watch(selectedChildProvider);
    if (child != null) _markRead(child.id);
    return Scaffold(
      appBar: const ClayAppBar(title: 'ملاحظات الأساتذة', showBack: true),
      body: child == null
          ? const ClayEmptyView(title: 'لا أبناء مرتبطون بحسابك')
          : Column(
              children: [
                const ChildSwitcher(),
                Expanded(
                  child: ref
                      .watch(childNotesProvider(child.id))
                      .when(
                        loading: () => const ClaySkeletonList(),
                        error: (_, _) => ClayErrorView(
                          message: 'تعذّرت قراءة الملاحظات',
                          onRetry: () => ref.invalidate(childNotesProvider),
                        ),
                        data: (notes) {
                          if (notes.isEmpty) {
                            return const ClayEmptyView(
                              title: 'لا ملاحظات بعد',
                              message: 'تظهر هنا ملاحظات أساتذة ابنك',
                              icon: Icons.edit_note_rounded,
                            );
                          }
                          return ListView(
                            padding: const EdgeInsets.all(
                              ClaySpacing.screenPadding,
                            ),
                            children: [
                              for (final note in notes)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: ClaySpacing.sm,
                                  ),
                                  child: ClayCard(
                                    flat: true,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                note.teacherName,
                                                style: text.titleSmall,
                                              ),
                                            ),
                                            ClayBadge(
                                              label: note.kind.label,
                                              tone:
                                                  note.kind ==
                                                      StudentNoteKind.praise
                                                  ? ClayTone.success
                                                  : ClayTone.info,
                                            ),
                                          ],
                                        ),
                                        Text(
                                          [
                                            paymentDateText(note.row.createdAt),
                                            if (note.context.isNotEmpty)
                                              note.context,
                                          ].join(' · '),
                                          style: text.bodySmall!.copyWith(
                                            color: p.textMuted,
                                          ),
                                        ),
                                        const SizedBox(height: ClaySpacing.xs),
                                        Text(
                                          note.row.body,
                                          style: text.bodyMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              const SizedBox(height: ClaySpacing.sm),
                              ClayButton(
                                label: 'مراسلة الأستاذ',
                                icon: ClayIcons.chat,
                                kind: ClayButtonKind.secondary,
                                expand: true,
                                onPressed: () => context.push('/chat/new'),
                              ),
                            ],
                          );
                        },
                      ),
                ),
              ],
            ),
    );
  }
}
