import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'permanent_delete.dart';
import 'teacher_balance_card.dart';

/// حساب أستاذ الفوج: ما يستحقه وما دُفع له والباقي ودفعاته.
final teacherAccountProvider = FutureProvider.autoDispose
    .family<TeacherAccount, String>(
      (ref, groupId) =>
          ref.watch(payoutServiceProvider).teacherAccount(groupId),
    );

/// «دفع الأستاذ» تحت مال الفوج (R12؛ كان «طباعة ورقة الفوج»): يعرض ما يحسبه التطبيق مستحقاً للأستاذ
/// عن هذا الفوج، ويُختار كم يُدفع الآن، ويُسجَّل الدفع بوصل يُعاين ثم يُطبع (R13)، والباقي يبقى مستحقاً.
/// وورقة الفوج للطباعة رابط داخل النافذة. النافذة وما يُطبع منها يُعرض على الأستاذ: لا يظهر فيها ما
/// دفعه التلاميذ ولا ما أخذه المدير، بل حق الأستاذ وحده (10.68).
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
  /// حق الأستاذ عن كل تلميذ في الدورة المعروضة (كما في ورقة الفوج).
  late final Future<GroupSheetData> _sheet = collectGroupSheet(
    ref,
    widget.grid,
  );

  String get _groupId => widget.grid.group.id;

  /// بعد التأكيد: تُغلق النافذة ويُعاين الوصل من صفحة الفوج.
  void _paid(TeacherPaymentRow payment) {
    if (!mounted) return;
    Navigator.of(context).pop();
    final page = widget.pageContext;
    if (page.mounted) {
      unawaited(printTeacherReceipt(page, ref, widget.grid, payment));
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
    if (!mounted) return;
    ref.invalidate(teacherAccountProvider(_groupId));
    ref.invalidate(teacherAccountsProvider(payment.teacherId));
    ref.invalidate(groupGridProvider);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final item = ref.watch(groupItemProvider(_groupId));
    final account = ref.watch(teacherAccountProvider(_groupId));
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
                  FutureBuilder<GroupSheetData>(
                    future: _sheet,
                    builder: (context, snapshot) {
                      final sheet = snapshot.data;
                      if (sheet == null || sheet.rows.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: ClaySpacing.md),
                        child: Column(
                          key: const ValueKey('teacher-per-student'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'حق الأستاذ عن كل تلميذ · الدورة '
                              '${widget.grid.cycleNumber}',
                              style: text.titleSmall,
                            ),
                            for (final row in sheet.rows)
                              Text(
                                '${row.name}: '
                                '${Money.format(row.teacherAmount)}',
                                style: text.bodySmall,
                              ),
                            Text(
                              'يأخذ الأستاذ: '
                              '${Money.format(sheet.teacherTotal)}',
                              key: const ValueKey('group-teacher-share'),
                              style: text.bodyMedium,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: ClaySpacing.md),
                  // التأكيد دائماً بجوار ورقة الفوج (البند 1 من NEXT_PLAN).
                  TeacherPayForm(
                    grid: widget.grid,
                    account: a,
                    teacherName: item?.teacherName,
                    onPaid: _paid,
                  ),
                  const SizedBox(height: ClaySpacing.sm),
                  ClayButton(
                    label: 'ورقة الفوج (طباعة)',
                    icon: ClayIcons.print,
                    kind: ClayButtonKind.secondary,
                    expand: true,
                    onPressed: () => unawaited(
                      printGroupSheet(
                        context,
                        ref,
                        widget.grid,
                        forTeacher: true,
                      ),
                    ),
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

/// هل يستطيع المستخدم دفع الأساتذة؟ الدفع يُدخل صفاً في teacher_payments وقد يعدّل صف خلاص قائماً، فيشترط
/// الخادم الإضافة والتعديل معاً، والواجهة مثله.
bool canPayTeachers(WidgetRef ref) =>
    ref.can(PermissionModule.payouts, PermissionAction.add) &&
    ref.can(PermissionModule.payouts, PermissionAction.edit);

/// يُبطل كل ما يعرض رصيد الأستاذ بعد دفعة له أو حذفها: حساب الفوج، وحساباته في ملفه، وشبكة الفوج
/// (فتُعاد بطاقة مال الفوج).
void refreshTeacherBalances(WidgetRef ref, TeacherAccount account) {
  ref.invalidate(teacherAccountProvider(account.groupId));
  ref.invalidate(teacherAccountsProvider(account.teacherId));
  ref.invalidate(groupGridProvider);
}

/// تأكيد الدفع للأستاذ عن الفوج (البند 1 من NEXT_PLAN): المبلغ (الباقي له افتراضاً) وملاحظة، ثم سؤال تأكيد
/// يذكر الباقي بعد الدفع، ثم `payTeacher` فينقص رصيد الأستاذ، ثم [onPaid] بالدفعة (يفتح المضيف الوصل).
/// يُستعمل في نافذة «دفع الأستاذ» وفي بطاقة مال الفوج. إن تعذّر الدفع يُكتب السبب بدل إخفاء النموذج.
class TeacherPayForm extends ConsumerStatefulWidget {
  const TeacherPayForm({
    required this.grid,
    required this.account,
    required this.onPaid,
    this.teacherName,
    super.key,
  });

  final GroupGrid grid;
  final TeacherAccount account;
  final String? teacherName;
  final void Function(TeacherPaymentRow payment) onPaid;

  @override
  ConsumerState<TeacherPayForm> createState() => _TeacherPayFormState();
}

class _TeacherPayFormState extends ConsumerState<TeacherPayForm> {
  late final _amount = TextEditingController(
    text: widget.account.remaining > 0 ? '${widget.account.remaining}' : '',
  );
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    if (_busy) return;
    final account = widget.account;
    final amount = Num.tryParse(_amount.text) ?? 0;
    // مبلغ خارج الحدود يردّه payTeacher برسالته؛ وإلا يُسأل المستخدم أولاً لأن الدفع يغيّر رصيداً.
    if (amount > 0 && amount <= account.remaining) {
      final name = widget.teacherName;
      final after = account.remaining - amount;
      final sure = await showClayConfirm(
        context,
        title: 'تأكيد الدفع للأستاذ',
        message:
            'سيُدفع للأستاذ${name == null || name.isEmpty ? '' : ' $name'} '
            'مبلغ ${Money.format(amount)}، ويصير الباقي له ${Money.format(after)}. تأكيد؟',
        confirmLabel: 'تأكيد الدفع',
      );
      if (!sure || !mounted) return;
    }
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
            groupId: widget.grid.group.id,
            amount: amount,
            receiptPrefix: prefix,
            note: _note.text,
          );
      refreshTeacherBalances(ref, account);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('سُجّل دفع ${Money.format(payment.amount)} للأستاذ'),
        ),
      );
      widget.onPaid(payment);
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() => _error = e.errors.values.firstOrNull ?? 'تعذّر الدفع');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    if (!canPayTeachers(ref)) {
      return Text(
        'لا تملك صلاحية دفع الأساتذة (خلاص الأساتذة: إضافة + تعديل)',
        key: const ValueKey('teacher-pay-not-allowed'),
        style: text.bodySmall!.copyWith(color: p.textMuted),
      );
    }
    if (widget.account.remaining <= 0) {
      return Text(
        'دُفع للأستاذ كل ما يستحقه حتى الآن',
        key: const ValueKey('teacher-pay-nothing-left'),
        style: text.bodySmall!.copyWith(color: p.textMuted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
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
          key: const ValueKey('teacher-pay-confirm'),
          label: 'تأكيد الدفع للأستاذ وطباعة الوصل',
          icon: ClayIcons.payments,
          expand: true,
          loading: _busy,
          onPressed: _pay,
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

/// ورقة الفوج A4 للطباعة (الحضور وما يأخذه الأستاذ عن كل تلميذ ومجموعه). [forTeacher]: نسخة
/// الأستاذ بلا ما دفعه التلاميذ وما أخذه المدير (10.68).
Future<void> printGroupSheet(
  BuildContext context,
  WidgetRef ref,
  GroupGrid grid, {
  bool forTeacher = false,
}) async {
  final full = await collectGroupSheet(ref, grid);
  final data = forTeacher ? full.teacherCopy() : full;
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
