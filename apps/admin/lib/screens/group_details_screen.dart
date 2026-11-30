import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'group_student_sheet.dart';
import 'group_students_panel.dart';
import 'guests_panel.dart';
import 'payment_receipt.dart';

/// تفاصيل المجموعة: أستاذها وجدولها وقاعتها، وشبكة حضور الدورة (صفوف
/// التلاميذ وأعمدة الحصص) مع التنقل بين الدورات.
class GroupDetailsScreen extends ConsumerWidget {
  const GroupDetailsScreen({required this.groupId, super.key});

  final String groupId;

  /// ورقة حضور حصة فوج المراجعة (حصته الوحيدة): تُفتح بعد الإنشاء مرة، ومنها يُعاد إليها كل حين.
  Future<void> _openRoster(BuildContext context, WidgetRef ref) async {
    final sessionId = await ref
        .read(groupServiceProvider)
        .firstSessionId(groupId);
    if (!context.mounted) return;
    if (sessionId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('لا حصة لهذا الفوج')));
      return;
    }
    await context.push('/attendance/$sessionId');
  }

  /// إضافة تلميذ لحصة واحدة (لمرة واحدة، أو مسجَّل في فوج آخر) إلى حصة قادمة من هذا الفوج: يختار المدير
  /// الحصة (والتالية أولاً) ثم تُفتح قائمة ضيوفها.
  Future<void> _addGuest(BuildContext context, WidgetRef ref) async {
    final sessions = await ref
        .read(guestServiceProvider)
        .openSessions(groupId, today: DateKey.of(DateTime.now()));
    if (!context.mounted) return;
    if (sessions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا حصة قادمة في هذا الفوج لإضافة تلميذ إليها'),
        ),
      );
      return;
    }
    final sessionId = sessions.length == 1
        ? sessions.first.id
        : await showClayBottomSheet<String>(
            context,
            title: 'اختر الحصة',
            builder: (sheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'يُضاف التلميذ إلى حصة واحدة فقط ويدفع ثمنها وحدها، في أي وقت من عمر الفوج ولو بعد بدء دورته.',
                  style: Theme.of(sheet).textTheme.bodySmall,
                ),
                const SizedBox(height: ClaySpacing.md),
                for (final s in sessions.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title:
                          '${GroupService.weekdayName(DateKey.weekday(s.date))} ${s.date}',
                      subtitle:
                          '${DateKey.formatMinutes(s.startMinutes)}–${DateKey.formatMinutes(s.endMinutes)}'
                          '${s.sessionNumber == null ? '' : ' · الحصة ${s.sessionNumber}'}',
                      onTap: () => Navigator.of(sheet).pop(s.id),
                    ),
                  ),
              ],
            ),
          );
    if (sessionId == null || !context.mounted) return;
    await showClayBottomSheet<void>(
      context,
      title: 'ضيوف الحصة',
      builder: (_) => GuestsSheet(sessionId: sessionId, canAdd: true),
    );
  }

  /// يغيّر حضور تلميذ في حصة مضت أو حصة اليوم من شبكة الدورة، ولو أُغلقت الحصة (المدير ومن يملك
  /// تعديل الحضور). لا رسالة غياب: يُلغى ما ينتظر منها إن صار حاضراً أو برخصة.
  Future<void> _editCell(
    BuildContext context,
    WidgetRef ref,
    SessionRow session,
    GridStudent student,
  ) async {
    final current = student.cells[session.id];
    // ما يُختار: حالة حضور، أو حذف حضوره، أو «دفع هذه الحصة» / إلغاء دفعها (الضغط الثاني).
    const payThis = 'pay';
    const unpayThis = 'unpay';
    const clearThis = 'clear';
    final canPay =
        ref.can(PermissionModule.receiveMoney, PermissionAction.use) &&
        student.coveredSessions != null;
    final paid = student.paidSessionIds?.contains(session.id) ?? false;
    final credit = student.creditSessionIds?.contains(session.id) ?? false;
    final choice = await showClayBottomSheet<Object>(
      context,
      title: student.name,
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${GroupService.weekdayName(DateKey.weekday(session.date))} '
            '${session.date} · '
            '${DateKey.formatMinutes(session.startMinutes)}'
            '${session.sessionNumber == null ? '' : ' · الحصة ${session.sessionNumber}'}',
            style: Theme.of(sheet).textTheme.bodySmall,
          ),
          const SizedBox(height: ClaySpacing.md),
          for (final option in AttendanceStatus.values)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
              child: ClayListTile(
                title: option.label,
                trailing: [
                  if (option == current)
                    const ClayBadge(label: 'الحالي', tone: ClayTone.info),
                ],
                onTap: () => Navigator.of(sheet).pop(option),
              ),
            ),
          if (current != null)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
              child: ClayListTile(
                title: 'بلا تسجيل (حذف حضوره كأنه لم يكن)',
                onTap: () => Navigator.of(sheet).pop(clearThis),
              ),
            ),
          if (canPay && credit)
            Text(
              'مدفوعة من رصيد الشهر السابق',
              style: Theme.of(sheet).textTheme.bodySmall,
              textAlign: TextAlign.center,
            )
          else if (canPay) ...[
            const SizedBox(height: ClaySpacing.sm),
            ClayButton(
              label: paid ? 'إلغاء دفع هذه الحصة' : 'دفع هذه الحصة',
              icon: paid ? ClayIcons.close : ClayIcons.check,
              kind: paid ? ClayButtonKind.danger : ClayButtonKind.secondary,
              expand: true,
              onPressed: () =>
                  Navigator.of(sheet).pop(paid ? unpayThis : payThis),
            ),
          ],
        ],
      ),
    );
    if (choice == null || choice == current || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (choice == clearThis) {
      await ref
          .read(attendanceServiceProvider)
          .clearStudent(session.id, student.studentId);
      messenger.showSnackBar(
        SnackBar(content: Text('${student.name}: حُذف حضوره في هذه الحصة')),
      );
      return;
    }
    if (choice == payThis || choice == unpayThis) {
      try {
        final payments = ref.read(paymentServiceProvider);
        if (choice == unpayThis) {
          await payments.unpaySession(
            studentId: student.studentId,
            sessionId: session.id,
          );
          messenger.showSnackBar(
            SnackBar(content: Text('${student.name}: أُلغي دفع هذه الحصة')),
          );
          return;
        }
        final paid = await payments.paySession(
          studentId: student.studentId,
          sessionId: session.id,
        );
        if (context.mounted) {
          announcePayments(
            context,
            [paid],
            message:
                '${student.name}: دُفعت حصة (${Money.format(paid.amount)})',
          );
        }
      } on ValidationException catch (e) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              e.errors.values.isEmpty ? 'تعذّر الدفع' : e.errors.values.first,
            ),
          ),
        );
      }
      return;
    }
    final status = choice as AttendanceStatus;
    try {
      await ref
          .read(attendanceServiceProvider)
          .mark(
            sessionId: session.id,
            studentId: student.studentId,
            status: status,
            canExcuse: true,
          );
      messenger.showSnackBar(
        SnackBar(content: Text('${student.name}: ${status.label}')),
      );
    } on ValidationException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.errors.values.isEmpty ? 'تعذّر التغيير' : e.errors.values.first,
          ),
        ),
      );
    }
  }

  /// تغيير تاريخ حصة من عنوان عمودها (R2)، أو أول حصة للفوج (R4): يُختار اليوم، وتُعرض الحصص التي
  /// تتحرك معها حسب أيام الفوج (R3)، ثم تُطبَّق بعد التأكيد.
  static Future<void> changeSessionDate(
    BuildContext context,
    WidgetRef ref,
    SessionRow session, {
    String title = 'تغيير تاريخ الحصة',
  }) async {
    final service = ref.read(sessionRescheduleServiceProvider);
    final current = DateKey.parse(session.date);
    final picked = await showDatePicker(
      context: context,
      helpText: title,
      initialDate: current,
      firstDate: current.subtract(const Duration(days: 730)),
      lastDate: current.add(const Duration(days: 365)),
    );
    if (picked == null || !context.mounted) return;
    final toDate = DateKey.of(picked);
    if (toDate == session.date) return;
    final ReschedulePlan plan;
    try {
      plan = await service.plan(session.id, toDate: toDate);
    } on StateError catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message.toString())));
      return;
    }
    if (!context.mounted || plan.changed.isEmpty) return;
    final today = DateKey.of(DateTime.now());
    String short(String key) => SessionRescheduleService.shortDate(key);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                plan.changed.length == 1
                    ? 'تتغيّر هذه الحصة وحدها:'
                    : 'تتحرك معها الحصص التي بعدها حسب أيام الفوج:',
              ),
              const SizedBox(height: ClaySpacing.sm),
              for (final shift in plan.changed)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.xs),
                  child: Text(
                    'الحصة ${shift.session.sessionNumber ?? ''} '
                    '(الدورة ${shift.session.cycleNumber}): '
                    '${short(shift.session.date)} ← ${short(shift.date)}'
                    '${shift.startMinutes != shift.session.startMinutes ? ' ${DateKey.formatMinutes(shift.startMinutes)}' : ''}'
                    '${shift.hasAttendance ? ' · فيها حضور يبقى معها' : ''}',
                    key: ValueKey('shift-${shift.session.id}'),
                  ),
                ),
              if (plan.changed.any(
                (s) =>
                    s.session.closedAt == null && s.date.compareTo(today) < 0,
              )) ...[
                const SizedBox(height: ClaySpacing.sm),
                const Text(
                  'ما صار قبل اليوم يُغلق دون تسجيل غياب ولا رسائل، ويُسجَّل حضوره من الشبكة.',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('تغيير التاريخ'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await service.apply(session.id, toDate: toDate, now: DateTime.now());
    } on StateError catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message.toString())));
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          plan.changed.length == 1
              ? 'غُيّر تاريخ الحصة إلى ${short(toDate)}'
              : 'غُيّرت تواريخ ${plan.changed.length} حصص',
        ),
      ),
    );
  }

  /// تاريخ أول حصة للفوج (R4).
  Future<void> _changeFirstDate(BuildContext context, WidgetRef ref) async {
    final first = await ref
        .read(sessionRescheduleServiceProvider)
        .firstSession(groupId);
    if (!context.mounted) return;
    if (first == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('لا حصص لهذا الفوج بعد')));
      return;
    }
    await changeSessionDate(context, ref, first, title: 'تاريخ أول حصة للفوج');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final item = ref.watch(groupItemProvider(groupId));
    final canEdit = ref.can(PermissionModule.groups, PermissionAction.edit);
    final canAddStudent = ref.can(
      PermissionModule.students,
      PermissionAction.add,
    );
    final canStudent =
        ref.can(PermissionModule.students, PermissionAction.view) ||
        ref.can(PermissionModule.receiveMoney, PermissionAction.use);
    final canPast = ref.can(PermissionModule.attendance, PermissionAction.edit);
    final canSeePayouts = ref.can(
      PermissionModule.payouts,
      PermissionAction.view,
    );
    final canSetup =
        ref.can(PermissionModule.students, PermissionAction.add) ||
        ref.can(PermissionModule.receiveMoney, PermissionAction.use) ||
        canPast;
    final canRoster = ref.can(
      PermissionModule.attendance,
      PermissionAction.view,
    );
    final canGuests =
        ref.can(PermissionModule.attendance, PermissionAction.add) ||
        ref.can(PermissionModule.attendance, PermissionAction.edit);
    // فوج منتظِر: لا حصص له بعد؛ المدير يحدد تاريخ أول حصة (يُنبَّه عند اكتمال العدد).
    final waiting = ref
        .watch(waitingGroupsProvider)
        .value
        ?.where((w) => w.id == groupId)
        .firstOrNull;
    return Scaffold(
      appBar: ClayAppBar(
        title: item == null ? 'الفوج' : 'الفوج ${item.number}',
        showBack: true,
        actions: [
          if (canPast && item != null)
            IconButton(
              tooltip: 'تسجيل الحضور السابق',
              icon: const Icon(ClayIcons.attendance),
              onPressed: () => context.push('/groups/${item.id}/past'),
            ),
          if (canEdit && item != null)
            IconButton(
              tooltip: 'تعديل الفوج',
              icon: const Icon(ClayIcons.edit),
              onPressed: () => context.push('/groups/${item.id}/edit'),
            ),
        ],
      ),
      body: GroupGridView(
        groupId: groupId,
        onCellTap: canPast
            ? (session, student) => _editCell(context, ref, session, student)
            : null,
        onSessionTap: canRoster
            ? (session) => context.push('/attendance/${session.id}')
            : null,
        onDateTap: canEdit
            ? (session) => changeSessionDate(context, ref, session)
            : null,
        onStudentTap: canStudent
            ? (grid, student) =>
                  unawaited(showGroupStudentSheet(context, grid, student))
            : null,
        belowCycle: canSeePayouts || canPast
            ? (grid) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (canSeePayouts) GroupMoneyCard(grid: grid),
                  if (canSeePayouts) PrintGroupSheetButton(grid: grid),
                  if (canPast) ClearGroupAttendanceButton(grid: grid),
                ],
              )
            : null,
        header: [
          if (item != null)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
              child: ClayCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.subjectName, style: text.titleLarge),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      '${item.teacherName} · ${item.roomName ?? 'بلا قاعة'} '
                      '· ${item.studentCount} تلميذ',
                      style: text.bodyMedium,
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      item.scheduleText,
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                    // سعر الفوج ونصيب أستاذه كما كُتبا عند إنشائه (لا يتغيّران بعد ربط التلاميذ).
                    if (item.group.monthlyPrice > 0 ||
                        (canSeePayouts && item.group.ratePerStudent != null))
                      Padding(
                        padding: const EdgeInsets.only(top: ClaySpacing.xs),
                        child: Text(
                          [
                            if (item.group.monthlyPrice > 0)
                              'سعر الشهر للتلميذ: '
                                  '${Money.format(item.group.monthlyPrice)}',
                            if (canSeePayouts &&
                                item.group.ratePerStudent != null)
                              'نصيب الأستاذ لكل تلميذ: '
                                  '${Money.format(item.group.ratePerStudent!)}',
                          ].join(' · '),
                          style: text.bodyMedium,
                        ),
                      ),
                    if (waiting != null) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayBadge(
                        label:
                            'فوج منتظِر: ${waiting.studentCount} من ${waiting.target}'
                            '${waiting.isReady ? ' — اكتمل العدد، حدّد تاريخ أول حصة' : ' (ينقص ${waiting.missing})'}',
                        tone: waiting.isReady
                            ? ClayTone.success
                            : ClayTone.info,
                      ),
                      if (canEdit) ...[
                        const SizedBox(height: ClaySpacing.sm),
                        ClayButton(
                          label: 'تحديد تاريخ أول حصة',
                          icon: ClayIcons.schedule,
                          expand: true,
                          kind: waiting.isReady
                              ? ClayButtonKind.primary
                              : ClayButtonKind.secondary,
                          onPressed: () =>
                              context.push('/groups/${item.id}/start'),
                        ),
                      ],
                    ],
                    if (item.group.isReview) ...[
                      const SizedBox(height: ClaySpacing.md),
                      const ClayBadge(
                        label: 'حصة مراجعة: حصة واحدة يحضرها ضيوف يدفعون ثمنها',
                        tone: ClayTone.info,
                      ),
                      // ورقة الحضور تُفتح بعد الإنشاء مرة واحدة؛ هذا الزر يعيد إليها (حضور الضيوف وإضافتهم).
                      if (canRoster) ...[
                        const SizedBox(height: ClaySpacing.md),
                        ClayButton(
                          label: 'ورقة حضور الحصة والضيوف',
                          icon: ClayIcons.attendance,
                          expand: true,
                          onPressed: () => _openRoster(context, ref),
                        ),
                      ],
                    ] else if (canGuests && waiting == null) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: 'إضافة تلميذ لحصة واحدة',
                        icon: ClayIcons.add,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => _addGuest(context, ref),
                      ),
                    ],
                    if (canAddStudent && !item.group.isReview) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: 'تلميذ جديد',
                        icon: ClayIcons.add,
                        expand: true,
                        onPressed: () => GroupStudentActions.addNewStudent(
                          context,
                          ref,
                          groupId,
                        ),
                      ),
                      const SizedBox(height: ClaySpacing.sm),
                      ClayButton(
                        label: 'إضافة تلاميذ مسجَّلين',
                        icon: ClayIcons.students,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => GroupStudentActions.addExisting(
                          context,
                          ref,
                          groupId,
                        ),
                      ),
                    ],
                    if (canEdit && waiting == null && !item.group.isReview) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: 'تاريخ أول حصة',
                        icon: ClayIcons.schedule,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => _changeFirstDate(context, ref),
                      ),
                    ],
                    if (canSetup) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: 'إعداد الفوج: تلاميذ وحضور وتسديد',
                        icon: ClayIcons.students,
                        expand: true,
                        onPressed: () =>
                            context.push('/groups/${item.id}/setup'),
                      ),
                    ],
                    if (canPast) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: 'تسجيل الحضور السابق',
                        icon: ClayIcons.attendance,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () =>
                            context.push('/groups/${item.id}/past'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// مال الفوج في الدورة المعروضة: ما دفعه التلاميذ، وحق الأستاذ، وحق المدير (الأول ناقص الثاني).
/// يتحدث مع كل دفعة أو حضور (الشبكة تُعاد بنائها فيُعاد الحساب).
class GroupMoneyCard extends ConsumerStatefulWidget {
  const GroupMoneyCard({required this.grid, super.key});

  final GroupGrid grid;

  @override
  ConsumerState<GroupMoneyCard> createState() => _GroupMoneyCardState();
}

class _GroupMoneyCardState extends ConsumerState<GroupMoneyCard> {
  late Future<GroupMoney> _money = _load();

  Future<GroupMoney> _load() => ref
      .read(payoutServiceProvider)
      .groupMoney(widget.grid.group.id, widget.grid.cycleNumber);

  @override
  void didUpdateWidget(GroupMoneyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.grid, widget.grid)) _money = _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return FutureBuilder<GroupMoney>(
      future: _money,
      builder: (context, snapshot) {
        final money = snapshot.data;
        if (money == null) return const SizedBox.shrink();
        Widget cell(String label, int amount, Color color) => Expanded(
          child: Column(
            children: [
              Text(label, style: text.bodySmall, textAlign: TextAlign.center),
              const SizedBox(height: ClaySpacing.xs),
              Text(
                Money.format(amount),
                style: text.titleMedium!.copyWith(color: color),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: ClaySpacing.md),
          child: ClayCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'مال الفوج في الدورة ${widget.grid.cycleNumber}',
                  style: text.titleSmall,
                ),
                const SizedBox(height: ClaySpacing.sm),
                Row(
                  children: [
                    cell('دفع التلاميذ', money.paid, p.text),
                    cell('حق الأستاذ', money.teacher, p.status.info),
                    cell(
                      'حق المدير',
                      money.admin,
                      money.admin < 0 ? p.status.danger : p.status.success,
                    ),
                  ],
                ),
                if (money.teacherPending > 0) ...[
                  const SizedBox(height: ClaySpacing.sm),
                  Text(
                    'وللأستاذ ${Money.format(money.teacherPending)} معلّقة حتى يدفع '
                    'التلاميذ حصصهم.',
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// حذف حضور الفوج كأنه لم يكن: في الدورة المعروضة أو في كل الدورات، بعد التأكيد.
class ClearGroupAttendanceButton extends ConsumerWidget {
  const ClearGroupAttendanceButton({required this.grid, super.key});

  final GroupGrid grid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ClayButton(
          label: 'حذف حضور الفوج',
          icon: ClayIcons.delete,
          kind: ClayButtonKind.secondary,
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final scope = await showClayDialog<String>(
              context,
              title: 'حذف حضور الفوج كأنه لم يكن؟',
              content: const Text(
                'تعود الحصص بلا تسجيل لكل التلاميذ (ولو كانت مغلقة)، وتُحذف أرصدة الغياب برخصة. '
                'الحصص والمدفوعات لا تتغير.',
              ),
              actions: [
                Builder(
                  builder: (context) => ClayButton(
                    label: 'هذه الدورة (${grid.cycleNumber})',
                    kind: ClayButtonKind.danger,
                    onPressed: () => Navigator.of(context).pop('cycle'),
                  ),
                ),
                Builder(
                  builder: (context) => ClayButton(
                    label: 'كل الدورات',
                    kind: ClayButtonKind.danger,
                    onPressed: () => Navigator.of(context).pop('all'),
                  ),
                ),
                Builder(
                  builder: (context) => ClayButton(
                    label: 'إلغاء',
                    kind: ClayButtonKind.secondary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            );
            if (scope == null) return;
            final count = await ref
                .read(attendanceServiceProvider)
                .clearGroup(
                  grid.group.id,
                  cycleNumber: scope == 'cycle' ? grid.cycleNumber : null,
                );
            messenger.showSnackBar(
              SnackBar(content: Text('حُذف $count تسجيل حضور من الفوج')),
            );
          },
        ),
      ),
    );
  }
}

/// «طباعة ورقة الفوج»: شبكة حضور الدورة المعروضة، وما دفعه كل تلميذ، وما يأخذه الأستاذ عنه ومجموعه.
class PrintGroupSheetButton extends ConsumerStatefulWidget {
  const PrintGroupSheetButton({required this.grid, super.key});

  final GroupGrid grid;

  @override
  ConsumerState<PrintGroupSheetButton> createState() =>
      _PrintGroupSheetButtonState();
}

class _PrintGroupSheetButtonState extends ConsumerState<PrintGroupSheetButton> {
  bool _busy = false;

  /// يجمع بيانات الورقة من الشبكة والمستحقات والخلاص.
  static Future<GroupSheetData> collect(WidgetRef ref, GroupGrid grid) async {
    final group = grid.group;
    final cycle = grid.cycleNumber;
    final item = ref.read(groupItemProvider(group.id));
    final settings = await ref.read(settingsServiceProvider).load();
    final payout = await ref
        .read(payoutServiceProvider)
        .compute(group.id, cycle);
    final money = await ref
        .read(payoutServiceProvider)
        .groupMoney(group.id, cycle);
    final dues = {
      for (final due
          in await ref
              .read(duesServiceProvider)
              .cycleDues(groupId: group.id, cycleNumber: cycle))
        due.studentId: due,
    };
    final earned = {for (final l in payout.lines) l.studentId: l.earned};
    final sessions = [
      for (final s in grid.sessions)
        if (SessionStatus.fromCode(s.status).countsInCycle) s,
    ];
    String mark(AttendanceStatus? status) => switch (status) {
      AttendanceStatus.present => 'ح',
      AttendanceStatus.absent => 'غ',
      AttendanceStatus.excused => 'ر',
      null => '',
    };
    final rows = <GroupSheetRow>[
      for (final student in grid.students)
        GroupSheetRow(
          name: student.name,
          marks: [for (final s in sessions) mark(student.cells[s.id])],
          paidSessions: {
            for (var i = 0; i < sessions.length; i++)
              if (student.paidFor(sessions[i].id, i) ?? false) i,
          },
          present: student.countIn(sessions, AttendanceStatus.present),
          paid: dues[student.studentId]?.paid ?? 0,
          teacherAmount: earned[student.studentId] ?? 0,
          note: student.leftGroup
              ? 'غادر'
              : (dues[student.studentId]?.exempt ?? false)
              ? 'مجاني'
              : '',
        ),
    ];
    final now = DateTime.now();
    return GroupSheetData(
      schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
      title: item == null
          ? 'الفوج ${group.number}'
          : '${item.subjectName} · الفوج ${group.number}',
      subtitle: item == null
          ? ''
          : '${item.teacherName} · ${item.scheduleText}',
      cycleNumber: cycle,
      sessionLabels: [
        for (var i = 0; i < sessions.length; i++)
          '${i + 1}\n${sessions[i].date.substring(8)}/${sessions[i].date.substring(5, 7)}',
      ],
      rows: rows,
      paidTotal: money.paid,
      teacherTotal: money.teacher,
      teacherPending: money.teacherPending,
      dateText:
          '${DateKey.of(now)} '
          '${now.hour.toString().padLeft(2, '0')}:'
          '${now.minute.toString().padLeft(2, '0')}',
    );
  }

  Future<void> _print() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await collect(ref, widget.grid);
      final font = await rootBundle.load(
        'packages/school_ui/assets/fonts/Cairo.ttf',
      );
      final bytes = await GroupSheetPdf.build(
        data,
        fontData: font.buffer.asUint8List(
          font.offsetInBytes,
          font.lengthInBytes,
        ),
      );
      if (!mounted) return;
      await ref
          .read(pdfPresenterProvider)
          .show(
            context,
            bytes: bytes,
            fileName:
                'group-${widget.grid.group.number}-cycle-${widget.grid.cycleNumber}.pdf',
            title: 'ورقة ${data.title}',
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayButton(
        label: 'طباعة ورقة الفوج',
        icon: ClayIcons.print,
        kind: ClayButtonKind.secondary,
        loading: _busy,
        onPressed: _print,
      ),
    );
  }
}
