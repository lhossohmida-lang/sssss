import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'permanent_delete.dart';

/// حساب أستاذ الفوج: ما يستحقه وما دُفع له والباقي ودفعاته.
final teacherAccountProvider = FutureProvider.autoDispose
    .family<TeacherAccount, String>(
      (ref, groupId) =>
          ref.watch(payoutServiceProvider).teacherAccount(groupId),
    );

/// مال الفوج في دورة: ما دفعه التلاميذ، وحق الأستاذ منه، وما يبقى للمدير (كما في ورقة الفوج).
final groupMoneyProvider = FutureProvider.autoDispose
    .family<GroupMoney, (String, int)>(
      (ref, key) => ref.watch(payoutServiceProvider).groupMoney(key.$1, key.$2),
    );

/// «دفع الأستاذ» تحت مال الفوج (R12؛ كان «طباعة ورقة الفوج»): يعرض ما يحسبه التطبيق مستحقاً للأستاذ
/// عن هذا الفوج، ويُختار كم يُدفع الآن، ويُسجَّل الدفع بوصل يُعاين ثم يُطبع (R13)، والباقي يبقى مستحقاً.
/// وورقة الفوج للطباعة رابط داخل النافذة.
class TeacherPayButton extends ConsumerWidget {
  const TeacherPayButton({required this.grid, super.key});

  final GroupGrid grid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayButton(
        label: 'دفع الأستاذ',
        icon: ClayIcons.payments,
        kind: ClayButtonKind.secondary,
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => TeacherPayDialog(pageContext: context, grid: grid),
        ),
      ),
    );
  }
}

class TeacherPayDialog extends ConsumerStatefulWidget {
  const TeacherPayDialog({
    required this.pageContext,
    required this.grid,
    super.key,
  });

  /// صفحة الفوج: منها تُفتح المعاينة بعد إغلاق النافذة.
  final BuildContext pageContext;
  final GroupGrid grid;

  @override
  ConsumerState<TeacherPayDialog> createState() => _TeacherPayDialogState();
}

class _TeacherPayDialogState extends ConsumerState<TeacherPayDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _filled = false;
  bool _busy = false;
  String? _error;

  /// حق الأستاذ عن كل تلميذ في الدورة المعروضة (كما في ورقة الفوج).
  late final Future<GroupSheetData> _sheet = collectGroupSheet(
    ref,
    widget.grid,
  );

  String get _groupId => widget.grid.group.id;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prefix = await ref
          .read(paymentServiceProvider)
          .device
          .receiptPrefix();
      final payment = await ref
          .read(payoutServiceProvider)
          .payTeacher(
            groupId: _groupId,
            amount: Num.tryParse(_amount.text) ?? 0,
            receiptPrefix: prefix,
            note: _note.text,
          );
      ref.invalidate(teacherAccountProvider(_groupId));
      if (!mounted) return;
      Navigator.of(context).pop();
      final page = widget.pageContext;
      if (page.mounted) {
        unawaited(printTeacherReceipt(page, ref, widget.grid, payment));
      }
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() => _error = e.errors.values.firstOrNull ?? 'تعذّر الدفع');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(TeacherPaymentRow payment) async {
    final service = ref.read(payoutServiceProvider);
    final sure = await confirmPermanentDelete(
      context,
      title: 'حذف دفعة الأستاذ',
      message:
          'دفعة ${Money.format(payment.amount)} (وصل ${payment.receiptNumber}). '
          'يعود المبلغ مستحقاً للأستاذ.',
    );
    if (!sure) return;
    await service.deleteTeacherPayment(payment.id);
    if (mounted) ref.invalidate(teacherAccountProvider(_groupId));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final item = ref.watch(groupItemProvider(_groupId));
    final account = ref.watch(teacherAccountProvider(_groupId));
    final money = ref.watch(
      groupMoneyProvider((_groupId, widget.grid.cycleNumber)),
    );
    // A payment inserts teacher_payments and may update an existing payout row.
    // The server therefore requires both add and edit, matching the UI gate.
    final canPay =
        ref.can(PermissionModule.payouts, PermissionAction.add) &&
        ref.can(PermissionModule.payouts, PermissionAction.edit);
    return AlertDialog(
      title: Text(
        item == null ? 'دفع الأستاذ' : 'دفع الأستاذ — ${item.teacherName}',
      ),
      content: SizedBox(
        width: 420,
        child: account.when(
          loading: () => const SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => const Text('تعذّر حساب ما يستحقه الأستاذ'),
          data: (a) {
            if (!_filled) {
              _filled = true;
              _amount.text = a.remaining > 0 ? '${a.remaining}' : '';
            }
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    item == null
                        ? 'عن هذا الفوج'
                        : 'عن ${item.subjectName} · الفوج ${item.number}',
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                  const SizedBox(height: ClaySpacing.sm),
                  Text(
                    'يستحق حتى الآن: ${Money.format(a.earned)}',
                    key: const ValueKey('teacher-earned'),
                    style: text.bodyMedium,
                  ),
                  Text(
                    'دُفع له: ${Money.format(a.paid)}',
                    key: const ValueKey('teacher-paid'),
                    style: text.bodyMedium,
                  ),
                  Text(
                    'الباقي له: ${Money.format(a.remaining)}',
                    key: const ValueKey('teacher-remaining'),
                    style: text.titleMedium,
                  ),
                  if (a.earnedByCycle.length > 1) ...[
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      [
                        for (final e in a.earnedByCycle.entries)
                          'الدورة ${e.key}: ${Money.format(e.value)}',
                      ].join(' · '),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                  ],
                  Text(
                    'يُحسب له عن كل حصة دُفعت وحضرها التلميذ أو غاب عنها دون رخصة.',
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                  if (money case AsyncData(value: final m)) ...[
                    const SizedBox(height: ClaySpacing.md),
                    Text(
                      'الدورة ${widget.grid.cycleNumber} (كما في ورقة الفوج)',
                      style: text.titleSmall,
                    ),
                    Text(
                      'دفع التلاميذ: ${Money.format(m.paid)}',
                      key: const ValueKey('group-students-paid'),
                      style: text.bodyMedium,
                    ),
                    Text(
                      'يأخذ الأستاذ: ${Money.format(m.teacher)}',
                      key: const ValueKey('group-teacher-share'),
                      style: text.bodyMedium,
                    ),
                    Text(
                      'أخذه المدير: ${Money.format(m.admin)}',
                      key: const ValueKey('group-admin-share'),
                      style: text.bodyMedium,
                    ),
                  ],
                  FutureBuilder<GroupSheetData>(
                    future: _sheet,
                    builder: (context, snapshot) {
                      final rows = snapshot.data?.rows ?? const [];
                      if (rows.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: ClaySpacing.sm),
                        child: Column(
                          key: const ValueKey('teacher-per-student'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'حق الأستاذ عن كل تلميذ',
                              style: text.titleSmall,
                            ),
                            for (final row in rows)
                              Text(
                                '${row.name}: ${Money.format(row.teacherAmount)}'
                                ' (دفع ${Money.format(row.paid)}، للمدير '
                                '${Money.format(row.adminAmount)})',
                                style: text.bodySmall,
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (canPay && a.remaining > 0) ...[
                    const SizedBox(height: ClaySpacing.md),
                    ClayTextField(
                      controller: _amount,
                      label: 'المبلغ المدفوع الآن (دج)',
                      keyboardType: TextInputType.number,
                      textDirection: TextDirection.ltr,
                      error: _error,
                      helper: 'الباقي يبقى مستحقاً له',
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    ClayTextField(controller: _note, label: 'ملاحظة (اختياري)'),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: 'دفع وطباعة الوصل',
                      icon: ClayIcons.payments,
                      expand: true,
                      loading: _busy,
                      onPressed: _pay,
                    ),
                  ],
                  const SizedBox(height: ClaySpacing.sm),
                  ClayButton(
                    label: 'ورقة الفوج (طباعة)',
                    icon: ClayIcons.print,
                    kind: ClayButtonKind.secondary,
                    expand: true,
                    onPressed: () =>
                        unawaited(printGroupSheet(context, ref, widget.grid)),
                  ),
                  if (a.payments.isNotEmpty) ...[
                    const SizedBox(height: ClaySpacing.md),
                    Text('دفعاته عن الفوج', style: text.titleSmall),
                    for (final payment in a.payments)
                      ClayListTile(
                        key: ValueKey('teacher-payment-${payment.id}'),
                        title: Money.format(payment.amount),
                        subtitle:
                            '${paymentDateText(payment.paidAt)} · '
                            'وصل ${payment.receiptNumber}',
                        trailing: [
                          IconButton(
                            tooltip: 'طباعة الوصل',
                            icon: const Icon(Icons.print_outlined),
                            onPressed: () => unawaited(
                              printTeacherReceipt(
                                context,
                                ref,
                                widget.grid,
                                payment,
                              ),
                            ),
                          ),
                          if (ref.can(
                                PermissionModule.payouts,
                                PermissionAction.delete,
                              ) &&
                              ref.can(
                                PermissionModule.payouts,
                                PermissionAction.edit,
                              ))
                            IconButton(
                              tooltip: 'حذف دفعة الأستاذ نهائياً',
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () => unawaited(_delete(payment)),
                            ),
                        ],
                      ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إغلاق'),
        ),
      ],
    );
  }
}

/// وصل دفع الأستاذ: يُعرض في صفحة المعاينة ومنها يُطبع (R13).
Future<void> printTeacherReceipt(
  BuildContext context,
  WidgetRef ref,
  GroupGrid grid,
  TeacherPaymentRow payment,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = await container.read(settingsServiceProvider).load();
  final logoFile = await container.read(logoServiceProvider).resolve();
  final item = container.read(groupItemProvider(grid.group.id));
  final payerName = await container
      .read(payoutServiceProvider)
      .userName(payment.paidBy);
  final data = ReceiptData.teacher(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    schoolAddress: settings.schoolAddress,
    schoolPhone: settings.schoolPhone,
    receiptNumber: payment.receiptNumber,
    dateText: paymentDateText(payment.paidAt),
    teacherName: item?.teacherName ?? '',
    description: item == null
        ? 'الفوج ${grid.group.number}'
        : '${item.subjectName} · الفوج ${item.number}',
    amount: payment.amount,
    remainingAfter: payment.dueBefore - payment.amount < 0
        ? 0
        : payment.dueBefore - payment.amount,
    paidByName: payerName,
    note: payment.note,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
    statement: TeacherStatement.tryParse(payment.details),
  );
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await ReceiptPdf.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  );
  if (!context.mounted) return;
  await container
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'teacher-receipt-${payment.receiptNumber}.pdf',
        title: 'وصل ${payment.receiptNumber}',
      );
}

/// ورقة الفوج A4 للطباعة (الحضور وما يأخذه الأستاذ عن كل تلميذ ومجموعه).
Future<void> printGroupSheet(
  BuildContext context,
  WidgetRef ref,
  GroupGrid grid,
) async {
  final data = await collectGroupSheet(ref, grid);
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await GroupSheetPdf.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  );
  if (!context.mounted) return;
  await ref
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'group-${grid.group.number}-cycle-${grid.cycleNumber}.pdf',
        title: 'ورقة ${data.title}',
      );
}

/// يجمع بيانات ورقة الفوج من الشبكة والمستحقات والخلاص.
Future<GroupSheetData> collectGroupSheet(WidgetRef ref, GroupGrid grid) async {
  final group = grid.group;
  final cycle = grid.cycleNumber;
  final item = ref.read(groupItemProvider(group.id));
  final settings = await ref.read(settingsServiceProvider).load();
  final payout = await ref.read(payoutServiceProvider).compute(group.id, cycle);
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
  // الحضور في فوج آخر يُكتب معه رقمه (R25).
  String visit(GridStudent student, String sessionId) =>
      student.otherGroups.containsKey(sessionId)
      ? ' ف${student.otherGroups[sessionId] ?? '؟'}'
      : '';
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
        marks: [
          for (final s in sessions)
            '${mark(student.cells[s.id])}${visit(student, s.id)}',
        ],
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
    subtitle: item == null ? '' : '${item.teacherName} · ${item.scheduleText}',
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

/// «طباعة الحضور» للشهر المعروض مع ما أخذه المدير (R23): معاينة أولاً ومنها الطباعة.
class PrintAttendanceButton extends ConsumerWidget {
  const PrintAttendanceButton({required this.grid, super.key});

  final GroupGrid grid;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
    child: ClayButton(
      label: 'طباعة الحضور',
      icon: ClayIcons.print,
      kind: ClayButtonKind.secondary,
      expand: true,
      onPressed: grid.sessions.isEmpty
          ? null
          : () => unawaited(printGroupSheet(context, ref, grid)),
    ),
  );
}
