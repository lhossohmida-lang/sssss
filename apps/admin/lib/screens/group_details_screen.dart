import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'course_hours_card.dart';
import 'group_student_sheet.dart';
import 'group_students_panel.dart';
import 'guests_panel.dart';
import 'past_sessions_screen.dart';
import 'payment_receipt.dart';
import 'permanent_delete.dart';
import 'sheet_import_screen.dart';
import 'teacher_pay_dialog.dart';

/// تفاصيل المجموعة: أستاذها وجدولها وقاعتها، وشبكة حضور الدورة (صفوف
/// التلاميذ وأعمدة الحصص) مع التنقل بين الدورات.
class GroupDetailsScreen extends ConsumerWidget {
  const GroupDetailsScreen({
    required this.groupId,
    this.initialPastDate,
    super.key,
  });

  final String groupId;
  final String? initialPastDate;

  /// تُسجّل الحصص الماضية من صفحة الفوج نفسها داخل نافذة كاملة، دون شاشة أو مسار منفصل.
  Future<void> _openPastSessions(BuildContext context) async {
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => Dialog.fullscreen(
        child: PastSessionsScreen(groupId: groupId, firstDate: initialPastDate),
      ),
    );
  }

  /// ورقة حضور حصة فوج المراجعة (حصته الوحيدة): تُفتح بعد الإنشاء مرة، ومنها يُعاد إليها كل حين.
  Future<void> _openRoster(BuildContext context, WidgetRef ref) async {
    final sessionId = await ref
        .read(groupServiceProvider)
        .firstSessionId(groupId);
    if (!context.mounted) return;
    if (sessionId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('لا حصة لهذا الفوج'))));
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
        SnackBar(
          content: Text(tr('لا حصة قادمة في هذا الفوج لإضافة تلميذ إليها')),
        ),
      );
      return;
    }
    final sessionId = sessions.length == 1
        ? sessions.first.id
        : await showClayBottomSheet<String>(
            context,
            title: tr('اختر الحصة'),
            builder: (sheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr(
                    'يُضاف التلميذ إلى حصة واحدة فقط ويدفع ثمنها وحدها، في أي وقت من عمر الفوج ولو بعد بدء دورته.',
                  ),
                  style: Theme.of(sheet).textTheme.bodySmall,
                ),
                const SizedBox(height: ClaySpacing.md),
                for (final s in sessions.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title: '${trWeekday(DateKey.weekday(s.date))} ${s.date}',
                      subtitle:
                          '${DateKey.formatMinutes(s.startMinutes)}–${DateKey.formatMinutes(s.endMinutes)}'
                          '${s.sessionNumber == null ? '' : tr(' · الحصة {0}', [s.sessionNumber])}',
                      onTap: () => Navigator.of(sheet).pop(s.id),
                    ),
                  ),
              ],
            ),
          );
    if (sessionId == null || !context.mounted) return;
    await showClayBottomSheet<void>(
      context,
      title: tr('ضيوف الحصة'),
      builder: (_) => GuestsSheet(sessionId: sessionId, canAdd: true),
    );
  }

  /// يعيد قراءة الشبكة فور كل تغيير: تلوّن الخانة (أزرق/عادي) لحظياً دون انتظار إشعار القاعدة، ولا
  /// يبقى لونها القديم حتى الخروج والدخول.
  static void _refreshGrid(WidgetRef ref) => ref.invalidate(groupGridProvider);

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
    const timeThis = 'time';
    final enteredAt = student.enteredAt[session.id];
    final entered = enteredAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(enteredAt);
    final canPay =
        ref.can(PermissionModule.receiveMoney, PermissionAction.use) &&
        student.coveredSessions != null;
    final canUnpay = ref.can(
      PermissionModule.payments,
      PermissionAction.delete,
    );
    final paid = student.paidSessionIds?.contains(session.id) ?? false;
    final credit = student.creditSessionIds?.contains(session.id) ?? false;
    final choice = await showClayBottomSheet<Object>(
      context,
      title: student.name,
      // تُمرَّر على هاتف صغير أو بخط كبير.
      builder: (sheet) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${trWeekday(DateKey.weekday(session.date))} '
              '${session.date} · '
              '${DateKey.formatMinutes(session.startMinutes)}'
              '${session.sessionNumber == null ? '' : tr(' · الحصة {0}', [session.sessionNumber])}',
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
                      ClayBadge(label: tr('الحالي'), tone: ClayTone.info),
                  ],
                  onTap: () => Navigator.of(sheet).pop(option),
                ),
              ),
            // وقت دخول الحاضر: يُصحَّح، أو يُكتب لحصة مضت لم يُسجَّل وقتها.
            if (current == AttendanceStatus.present)
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                child: ClayListTile(
                  title: tr('وقت الدخول'),
                  trailing: [
                    ClayBadge(
                      label: entered == null
                          ? tr('لم يُسجَّل')
                          : DateKey.formatMinutes(DateKey.minutesOf(entered)),
                      tone: entered == null ? ClayTone.neutral : ClayTone.info,
                    ),
                  ],
                  onTap: () => Navigator.of(sheet).pop(timeThis),
                ),
              ),
            if (current != null)
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                child: ClayListTile(
                  title: tr('بلا تسجيل (حذف حضوره كأنه لم يكن)'),
                  onTap: () => Navigator.of(sheet).pop(clearThis),
                ),
              ),
            if (canPay && credit)
              Text(
                tr('مدفوعة من رصيد الشهر السابق'),
                style: Theme.of(sheet).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            // كل خانة زرقاء يُلغى دفعها، ولو في شهر قادم أو من رصيد الشهر السابق.
            if (canPay && (!paid || canUnpay)) ...[
              const SizedBox(height: ClaySpacing.sm),
              ClayButton(
                label: paid ? tr('إلغاء دفع هذه الحصة') : tr('دفع هذه الحصة'),
                icon: paid ? ClayIcons.close : ClayIcons.check,
                kind: paid ? ClayButtonKind.danger : ClayButtonKind.secondary,
                expand: true,
                onPressed: () =>
                    Navigator.of(sheet).pop(paid ? unpayThis : payThis),
              ),
            ],
          ],
        ),
      ),
    );
    if (choice == null || choice == current || !context.mounted) return;
    if (choice == clearThis || choice == unpayThis) {
      final sure = await confirmPermanentDelete(
        context,
        title: choice == clearThis ? tr('حذف الحضور') : tr('إلغاء دفع الحصة'),
        message: choice == clearThis
            ? tr('حضور {0} في حصة {1}.', [student.name, session.date])
            : credit
            ? tr(
                'رصيد {0} من الشهر السابق ينقص ثمن حصة: تعود آخر حصة منه مستحقةً عليه.',
                [student.name],
              )
            : tr('دفع {0} لحصة {1}: تعود مستحقةً عليه.', [
                student.name,
                session.date,
              ]),
      );
      if (!sure || !context.mounted) return;
    }
    DateTime? enteredNow;
    if (choice == timeThis) {
      final minutes = await showClayTimePicker(
        context,
        title: tr('وقت الدخول'),
        initial: entered == null
            ? session.startMinutes
            : DateKey.minutesOf(entered),
        minuteStep: 1,
      );
      if (minutes == null || !context.mounted) return;
      // في يوم الحصة؛ ومن حضرها في فوج آخر يبقى يومه.
      final day = entered ?? DateKey.parse(session.date);
      enteredNow = DateTime(day.year, day.month, day.day, 0, minutes);
    }
    final messenger = ScaffoldMessenger.of(context);
    // شهر لم يبدأ: حصصه تُكتب عند أول تسجيل فيه (R26).
    await ref
        .read(cycleServiceProvider)
        .materializeThrough(session.groupId, session.cycleNumber);
    if (choice == clearThis) {
      await ref
          .read(attendanceServiceProvider)
          .clearStudent(session.id, student.studentId);
      _refreshGrid(ref);
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('{0}: حُذف حضوره في هذه الحصة', [student.name])),
        ),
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
          _refreshGrid(ref);
          messenger.showSnackBar(
            SnackBar(
              content: Text(tr('{0}: أُلغي دفع هذه الحصة', [student.name])),
            ),
          );
          return;
        }
        final paid = await payments.paySession(
          studentId: student.studentId,
          sessionId: session.id,
        );
        _refreshGrid(ref);
        if (context.mounted) {
          announcePayments(
            context,
            [paid],
            message: tr('{0}: دُفعت حصة ({1})', [
              student.name,
              Money.format(paid.amount),
            ]),
          );
        }
      } on ValidationException catch (e) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              e.errors.values.isEmpty
                  ? tr('تعذّر الدفع')
                  : e.errors.values.first,
            ),
          ),
        );
      }
      return;
    }
    final status = choice == timeThis
        ? AttendanceStatus.present
        : choice as AttendanceStatus;
    try {
      await ref
          .read(attendanceServiceProvider)
          .mark(
            sessionId: session.id,
            studentId: student.studentId,
            status: status,
            canExcuse: true,
            enteredAt: enteredNow,
          );
      _refreshGrid(ref);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            enteredNow == null
                ? '${student.name}: ${status.label}'
                : tr('{0}: دخل {1}', [
                    student.name,
                    DateKey.formatMinutes(DateKey.minutesOf(enteredNow)),
                  ]),
          ),
        ),
      );
    } on ValidationException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.errors.values.isEmpty
                ? tr('تعذّر التغيير')
                : e.errors.values.first,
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
      helpText: tr(title),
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
                    ? tr('تتغيّر هذه الحصة وحدها:')
                    : tr('تتحرك معها الحصص التي بعدها حسب أيام الفوج:'),
              ),
              const SizedBox(height: ClaySpacing.sm),
              for (final shift in plan.changed)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.xs),
                  child: Text(
                    tr('الحصة {0} (الدورة {1}): {2} ← {3}{4}{5}', [
                      shift.session.sessionNumber ?? '',
                      shift.session.cycleNumber,
                      short(shift.session.date),
                      short(shift.date),
                      shift.startMinutes != shift.session.startMinutes
                          ? ' ${DateKey.formatMinutes(shift.startMinutes)}'
                          : '',
                      shift.hasAttendance ? ' · فيها حضور يبقى معها' : '',
                    ]),
                    key: ValueKey('shift-${shift.session.id}'),
                  ),
                ),
              if (plan.changed.any(
                (s) =>
                    s.session.closedAt == null && s.date.compareTo(today) < 0,
              )) ...[
                const SizedBox(height: ClaySpacing.sm),
                Text(
                  tr(
                    'ما صار قبل اليوم يُغلق دون تسجيل غياب ولا رسائل، ويُسجَّل حضوره من الشبكة.',
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(tr('تغيير التاريخ')),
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
              ? tr('غُيّر تاريخ الحصة إلى {0}', [short(toDate)])
              : tr('غُيّرت تواريخ {0} حصص', [plan.changed.length]),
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
          .showSnackBar(SnackBar(content: Text(tr('لا حصص لهذا الفوج بعد'))));
      return;
    }
    await changeSessionDate(
      context,
      ref,
      first,
      title: tr('تاريخ أول حصة للفوج'),
    );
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
    final sheetImportOn = ref
        .watch(schoolFeatureSwitchesProvider)
        .isOn(SchoolFeatureKeys.sheetImport);
    final canSeePayouts = ref.can(
      PermissionModule.payouts,
      PermissionAction.view,
    );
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
    // فوج مؤرشف (دورة انتهت): سجله يُصحَّح ويُدفع عنه ويُطبع، ولا يُضاف إليه تلميذ ولا يتغيّر جدوله.
    final archived = item?.group.archivedAt != null;
    return Scaffold(
      appBar: ClayAppBar(
        title: item == null ? tr('الفوج') : tr('الفوج {0}', [item.number]),
        showBack: true,
        actions: [
          if (canEdit && item != null && !archived)
            IconButton(
              tooltip: tr('تعديل الفوج'),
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
        onDateTap: canEdit && !archived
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
                  if (canSeePayouts && grid.group.isCourse)
                    CourseHoursCard(grid: grid),
                  if (canSeePayouts) TeacherPayButton(grid: grid),
                  if (canSeePayouts) PrintAttendanceButton(grid: grid),
                  if (canPast && !archived)
                    ClearGroupAttendanceButton(grid: grid),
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
                      tr('{0} · {1} · {2} تلميذ', [
                        item.teacherName,
                        item.roomName ?? 'بلا قاعة',
                        item.studentCount,
                      ]),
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
                            if (item.group.monthlyPrice > 0 &&
                                item.group.isCourse)
                              tr(
                                'فوج دورة من {0} حصة: يدفع التلميذ {1} مرة واحدة',
                                [
                                  item.group.sessionsPerCycle,
                                  Money.format(item.group.monthlyPrice),
                                ],
                              )
                            else if (item.group.monthlyPrice > 0)
                              tr('سعر الشهر للتلميذ: {0}', [
                                Money.format(item.group.monthlyPrice),
                              ]),
                            if (canSeePayouts &&
                                GroupPayModel.of(item.group.payModel) ==
                                    GroupPayModel.perHour)
                              tr('أجر الأستاذ للساعة: {0}', [
                                Money.format(item.group.hourlyRate ?? 0),
                              ])
                            else if (canSeePayouts &&
                                item.group.ratePerStudent != null)
                              tr('نصيب الأستاذ لكل تلميذ: {0}', [
                                Money.format(item.group.ratePerStudent!),
                              ]),
                          ].join(' · '),
                          style: text.bodyMedium,
                        ),
                      ),
                    if (archived) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayBadge(
                        label: item.group.isCourse
                            ? tr('دورة انتهت')
                            : tr('فوج مؤرشف'),
                        tone: ClayTone.info,
                      ),
                      const SizedBox(height: ClaySpacing.xs),
                      Text(
                        tr(
                          'يبقى تصحيح حضوره ودفع ما بقي والطباعة. لا يُضاف إليه تلميذ ولا يتغيّر جدوله.',
                        ),
                        key: const ValueKey('group-archived'),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                    ],
                    if (waiting != null) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayBadge(
                        label: tr('فوج منتظِر: {0} من {1}{2}', [
                          waiting.studentCount,
                          waiting.target,
                          waiting.isReady
                              ? ' — اكتمل العدد، حدّد تاريخ أول حصة'
                              : ' (ينقص ${waiting.missing})',
                        ]),
                        tone: waiting.isReady
                            ? ClayTone.success
                            : ClayTone.info,
                      ),
                      if (canEdit) ...[
                        const SizedBox(height: ClaySpacing.sm),
                        ClayButton(
                          label: tr('تحديد تاريخ أول حصة'),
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
                      ClayBadge(
                        label: tr(
                          'حصة مراجعة: حصة واحدة يحضرها ضيوف يدفعون ثمنها',
                        ),
                        tone: ClayTone.info,
                      ),
                      // ورقة الحضور تُفتح بعد الإنشاء مرة واحدة؛ هذا الزر يعيد إليها (حضور الضيوف وإضافتهم).
                      if (canRoster) ...[
                        const SizedBox(height: ClaySpacing.md),
                        ClayButton(
                          label: tr('ورقة حضور الحصة والضيوف'),
                          icon: ClayIcons.attendance,
                          expand: true,
                          onPressed: () => _openRoster(context, ref),
                        ),
                      ],
                    ] else if (canGuests && waiting == null && !archived) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('إضافة تلميذ لحصة واحدة'),
                        icon: ClayIcons.add,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => _addGuest(context, ref),
                      ),
                    ],
                    if (canAddStudent && !item.group.isReview && !archived) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('تلميذ جديد'),
                        icon: ClayIcons.add,
                        expand: true,
                        onPressed: () => GroupStudentActions.addNewStudent(
                          context,
                          ref,
                          groupId,
                        ),
                      ),
                      // فوج فارغ: تلاميذه وحضورهم من صورة ورقة الحضور الورقية.
                      if (canPast &&
                          sheetImportOn &&
                          waiting == null &&
                          item.studentCount == 0) ...[
                        const SizedBox(height: ClaySpacing.sm),
                        ClayButton(
                          label: tr('إدخال من صورة ورقة الحضور'),
                          icon: ClayIcons.camera,
                          kind: ClayButtonKind.secondary,
                          expand: true,
                          onPressed: () => openSheetImport(context, groupId),
                        ),
                      ],
                      const SizedBox(height: ClaySpacing.sm),
                      ClayButton(
                        label: tr('إضافة تلاميذ مسجَّلين'),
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
                    if (canEdit &&
                        waiting == null &&
                        !item.group.isReview &&
                        !archived) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('تاريخ أول حصة'),
                        icon: ClayIcons.schedule,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => _changeFirstDate(context, ref),
                      ),
                    ],
                    if (canPast &&
                        waiting == null &&
                        !item.group.isReview &&
                        !archived) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('تسجيل الحصص الماضية'),
                        icon: ClayIcons.attendance,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => _openPastSessions(context),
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

/// مال الفوج في الدورة المعروضة: ما دفعه التلاميذ، وحق الأستاذ، وحق المدرسة (الأول ناقص الثاني)،
/// ثم حق كل منهما عن كل تلميذ. يتحدث مع كل دفعة أو حضور (الشبكة تُعاد بنائها فيُعاد الحساب).
class GroupMoneyCard extends ConsumerStatefulWidget {
  const GroupMoneyCard({required this.grid, super.key});

  final GroupGrid grid;

  @override
  ConsumerState<GroupMoneyCard> createState() => _GroupMoneyCardState();
}

class _GroupMoneyCardState extends ConsumerState<GroupMoneyCard> {
  late Future<(GroupMoney, GroupSheetData, TeacherAccount?)> _money = _load();

  /// يُحسب مع كل شبكة جديدة (حضور، دفع تلميذ، دفع للأستاذ يبطل الشبكة)، لا من مزوّد مخزَّن كي لا
  /// يبقى رصيد الأستاذ قديماً بعد تغيّر الحضور.
  Future<(GroupMoney, GroupSheetData, TeacherAccount?)> _load() async {
    final payouts = ref.read(payoutServiceProvider);
    final money = await payouts.groupMoney(
      widget.grid.group.id,
      widget.grid.cycleNumber,
    );
    final sheet = await collectGroupSheet(ref, widget.grid);
    final account = canPayTeachers(ref)
        ? await payouts.teacherAccount(widget.grid.group.id)
        : null;
    return (money, sheet, account);
  }

  @override
  void didUpdateWidget(GroupMoneyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.grid, widget.grid)) _money = _load();
  }

  /// نموذج التأكيد نفسه الذي في نافذة «دفع الأستاذ»، في ورقة سفلية؛ وبعد الدفع يُعاين الوصل.
  Future<void> _confirmTeacherPay(TeacherAccount account) async {
    final item = ref.read(groupItemProvider(widget.grid.group.id));
    final payment = await showClayBottomSheet<TeacherPaymentRow>(
      context,
      title: tr('تأكيد دفع الأستاذ'),
      builder: (sheet) => TeacherPayForm(
        grid: widget.grid,
        account: account,
        teacherName: item?.teacherName,
        onPaid: (payment) => Navigator.of(sheet).pop(payment),
      ),
    );
    if (payment == null || !mounted) return;
    await printTeacherReceipt(context, ref, widget.grid, payment);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return FutureBuilder<(GroupMoney, GroupSheetData, TeacherAccount?)>(
      future: _money,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        if (loaded == null) return const SizedBox.shrink();
        final (money, sheet, account) = loaded;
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
                  tr('مال الفوج في الدورة {0}', [widget.grid.cycleNumber]),
                  style: text.titleSmall,
                ),
                const SizedBox(height: ClaySpacing.sm),
                Row(
                  children: [
                    cell(tr('دفع التلاميذ'), money.paid, p.text),
                    cell(tr('حق الأستاذ'), money.teacher, p.status.info),
                    cell(
                      tr('حق المدرسة'),
                      money.admin,
                      money.admin < 0 ? p.status.danger : p.status.success,
                    ),
                  ],
                ),
                if (money.teacherPending > 0) ...[
                  const SizedBox(height: ClaySpacing.sm),
                  Text(
                    tr('وللأستاذ {0} معلّقة حتى يدفع التلاميذ حصصهم.', [
                      Money.format(money.teacherPending),
                    ]),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                ],
                if (account != null) ...[
                  const SizedBox(height: ClaySpacing.sm),
                  // ما دُفع للأستاذ وما بقي له عن الفوج كله (البند 1 من NEXT_PLAN)، وتأكيد الدفع من هنا.
                  // في صف واحد كي لا تنزل الشبكة تحت البطاقة.
                  Row(
                    key: const ValueKey('group-money-teacher-balance'),
                    children: [
                      cell(tr('دُفع للأستاذ'), account.paid, p.text),
                      cell(
                        tr('الباقي للأستاذ'),
                        account.remaining,
                        account.remaining > 0 ? p.status.warning : p.textMuted,
                      ),
                      Expanded(
                        child: account.remaining > 0
                            ? ClayButton(
                                key: const ValueKey('group-money-pay-teacher'),
                                label: tr('تأكيد دفع الأستاذ'),
                                icon: ClayIcons.payments,
                                kind: ClayButtonKind.secondary,
                                expand: true,
                                onPressed: () => _confirmTeacherPay(account),
                              )
                            : Text(
                                tr('دُفع للأستاذ كل ما يستحقه حتى الآن'),
                                key: const ValueKey(
                                  'group-money-teacher-paid-all',
                                ),
                                style: text.bodySmall!.copyWith(
                                  color: p.textMuted,
                                ),
                                textAlign: TextAlign.center,
                              ),
                      ),
                    ],
                  ),
                ],
                if (sheet.rows.isNotEmpty)
                  // مطويّة كي لا تدفع الشبكة إلى أسفل الشاشة في فوج كثير التلاميذ.
                  Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      key: const ValueKey('group-money-details'),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: Text(
                        tr('حق الأستاذ وحق المدرسة عن كل تلميذ'),
                        style: text.titleSmall,
                      ),
                      children: [
                        Column(
                          key: const ValueKey('group-money-per-student'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final row in sheet.rows)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  tr(
                                    '{0}: للأستاذ {1} · للمدرسة {2} (دفع {3})',
                                    [
                                      row.name,
                                      Money.format(row.teacherAmount),
                                      Money.format(row.adminAmount),
                                      Money.format(row.paid),
                                    ],
                                  ),
                                  style: text.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ],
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
          label: tr('حذف حضور الفوج'),
          icon: ClayIcons.delete,
          kind: ClayButtonKind.secondary,
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final scope = await showClayDialog<String>(
              context,
              title: tr('حذف حضور الفوج كأنه لم يكن؟'),
              content: Text(
                tr(
                  'تعود الحصص بلا تسجيل لكل التلاميذ (ولو كانت مغلقة)، وتُحذف أرصدة الغياب برخصة. الحصص والمدفوعات لا تتغير.',
                ),
              ),
              actions: [
                Builder(
                  builder: (context) => ClayButton(
                    label: tr('هذه الدورة ({0})', [grid.cycleNumber]),
                    kind: ClayButtonKind.danger,
                    onPressed: () => Navigator.of(context).pop('cycle'),
                  ),
                ),
                Builder(
                  builder: (context) => ClayButton(
                    label: tr('كل الدورات'),
                    kind: ClayButtonKind.danger,
                    onPressed: () => Navigator.of(context).pop('all'),
                  ),
                ),
                Builder(
                  builder: (context) => ClayButton(
                    label: tr('إلغاء'),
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
              SnackBar(
                content: Text(tr('حُذف {0} تسجيل حضور من الفوج', [count])),
              ),
            );
          },
        ),
      ),
    );
  }
}
