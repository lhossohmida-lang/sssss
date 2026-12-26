import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'pay_start_field.dart';
import 'payment_receipt.dart';
import 'permanent_delete.dart';
import 'student_profile_screen.dart' show EnrolmentTermsForm;

/// تلميذ في فوج لشهر معروض.
typedef StudentGroupKey = ({String studentId, String groupId, int cycle});

/// مال تلميذ في فوج: مستحق الشهر المعروض ودفعاته كلها في الفوج.
class StudentGroupMoney {
  const StudentGroupMoney({required this.due, required this.payments});

  /// `null` إن لم يكن ملزَماً بهذا الشهر (التحق بعده أو غادر قبله).
  final CycleDue? due;

  /// الأحدث أولاً.
  final List<PaymentRow> payments;
}

final studentGroupMoneyProvider = FutureProvider.autoDispose
    .family<StudentGroupMoney, StudentGroupKey>((ref, key) async {
      final dues = await ref
          .watch(duesServiceProvider)
          .cycleDues(
            studentId: key.studentId,
            groupId: key.groupId,
            cycleNumber: key.cycle,
          );
      final payments = await ref
          .watch(paymentServiceProvider)
          .forStudentInGroup(key.studentId, key.groupId);
      return StudentGroupMoney(due: dues.firstOrNull, payments: payments);
    });

/// بطاقة التلميذ في الفوج (R7/R8): يُفتح بضغط اسمه في الشبكة. [context] سياق صفحة الفوج.
Future<void> showGroupStudentSheet(
  BuildContext context,
  GroupGrid grid,
  GridStudent student,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      GroupStudentSheet(pageContext: context, grid: grid, student: student),
);

/// يدفع أم مجاني ومن يتحمّله (R7)، ومستحق الشهر المعروض وما دُفع وما بقي، والتسديد (الباقي، عدد
/// حصص، مبلغ)، وسجل دفعاته في الفوج بوصولها (R8). بعد كل تسديد يظهر زر «طباعة الوصل» (R11).
class GroupStudentSheet extends ConsumerStatefulWidget {
  const GroupStudentSheet({
    required this.pageContext,
    required this.grid,
    required this.student,
    super.key,
  });

  final BuildContext pageContext;
  final GroupGrid grid;
  final GridStudent student;

  @override
  ConsumerState<GroupStudentSheet> createState() => _GroupStudentSheetState();
}

class _GroupStudentSheetState extends ConsumerState<GroupStudentSheet> {
  final _amount = TextEditingController();
  int? _sessions;
  String? _start;
  bool _busy = false;
  String? _error;

  StudentGroupKey get _key => (
    studentId: widget.student.studentId,
    groupId: widget.grid.group.id,
    cycle: widget.grid.cycleNumber,
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _delete(PaymentRow payment) async {
    final service = ref.read(paymentServiceProvider);
    final sure = await confirmPermanentDelete(
      context,
      title: tr('حذف الدفعة'),
      message: tr('دفعة {0}: {1} (وصل {2}). تعود مستحقةً عليه.', [
        widget.student.name,
        Money.format(payment.amount),
        payment.receiptNumber,
      ]),
    );
    if (!sure) return;
    await service.deletePayment(payment.id);
    if (mounted) {
      ref
        ..invalidate(studentGroupMoneyProvider(_key))
        ..invalidate(payStartsProvider(_key))
        // الشبكة تتلوّن فور الحذف.
        ..invalidate(groupGridProvider);
    }
  }

  Future<void> _pay(CycleDue due, {bool all = false}) async {
    if (_busy) return;
    final payments = ref.read(paymentServiceProvider);
    final sessions = _sessions;
    final amount = all ? due.remaining : Num.tryParse(_amount.text) ?? 0;
    if (!all && sessions == null && amount <= 0) {
      setState(() => _error = tr('اختر عدد الحصص أو اكتب المبلغ'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final starts = await ref.read(payStartsProvider(_key).future);
      final List<PaymentRow> rows;
      if (starts.isNotEmpty) {
        // من اليوم المختار (R24)، وافتراضياً من أول حصة غير مدفوعة.
        rows = await payments.payFrom(
          studentId: widget.student.studentId,
          groupId: widget.grid.group.id,
          fromCycle: widget.grid.cycleNumber,
          startSessionId: starts.any((s) => s.sessionId == _start)
              ? _start!
              : starts.first.sessionId,
          sessions: all ? null : sessions,
          amount: all || sessions == null ? amount : null,
        );
      } else {
        final value = !all && sessions != null
            ? Pricing.sessionsValue(
                netPrice: due.netPrice,
                sessions: sessions,
                sessionsPerCycle: widget.grid.group.sessionsPerCycle,
              )
            : amount;
        rows = [
          await payments.record(
            studentId: widget.student.studentId,
            type: PaymentType.month,
            amount: value > due.remaining ? due.remaining : value,
            groupId: widget.grid.group.id,
            cycleNumber: widget.grid.cycleNumber,
          ),
        ];
      }
      ref
        ..invalidate(studentGroupMoneyProvider(_key))
        ..invalidate(groupGridProvider);
      _amount.clear();
      _sessions = null;
      _start = null;
      ref.invalidate(payStartsProvider(_key));
      final page = widget.pageContext;
      if (page.mounted) announcePayments(page, rows);
    } on ValidationException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.errors.values.firstOrNull ?? tr('تعذّر التسديد'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editTerms() async {
    final profile = ref
        .read(studentProfileProvider(widget.student.studentId))
        .value;
    final info = profile?.enrolments
        .where((e) => e.enrolment.groupId == widget.grid.group.id)
        .firstOrNull;
    if (info == null || !mounted) return;
    await showClayDialog<void>(
      context,
      title: tr('يدفع أم مجاني؟'),
      content: EnrolmentTermsForm(info: info),
    );
    ref.invalidate(studentGroupMoneyProvider(_key));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final student = widget.student;
    final grid = widget.grid;
    final canPay = ref.can(PermissionModule.receiveMoney, PermissionAction.use);
    final canTerms = ref.can(PermissionModule.students, PermissionAction.edit);
    final money = ref.watch(studentGroupMoneyProvider(_key));
    // ملف التلميذ (انتساباته) لتغيير «يدفع أو مجاني» من هنا.
    final profile = ref.watch(studentProfileProvider(student.studentId));
    // نوع المجاني الحالي من الانتساب نفسه (يتحدث بعد تغييره من هنا).
    final enrolment = profile.value?.enrolments
        .where((e) => e.enrolment.groupId == grid.group.id)
        .firstOrNull
        ?.enrolment;
    final free = enrolment == null
        ? student.free
        : FreeKind.of(enrolment.discountType, enrolment.teacherAmount);
    final perCycle = grid.group.sessionsPerCycle;
    return Padding(
      padding: EdgeInsets.only(
        left: ClaySpacing.screenPadding,
        right: ClaySpacing.screenPadding,
        bottom: MediaQuery.viewInsetsOf(context).bottom + ClaySpacing.md,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FreeKindText(
                        student.name,
                        kind: free,
                        style: text.titleLarge,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    icon: const ClayIcon(ClayIcons.students),
                    label: Text(tr('ملف التلميذ')),
                    onPressed: () {
                      Navigator.of(context).pop();
                      unawaited(
                        widget.pageContext.push(
                          '/students/${student.studentId}',
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: ClaySpacing.sm),
              // R7: يدفع أم مجاني، ومن يتحمّل المجاني، لهذا الفوج وحده.
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FreeKindText(
                        free == null ? tr('يدفع') : free.label,
                        kind: free,
                        style: text.titleSmall!.copyWith(color: p.text),
                      ),
                    ),
                  ),
                  if (canTerms && profile.value != null)
                    TextButton(
                      key: const ValueKey('student-terms'),
                      onPressed: _editTerms,
                      child: Text(tr('تغيير: يدفع أو مجاني')),
                    ),
                ],
              ),
              const Divider(),
              money.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(ClaySpacing.lg),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (_, _) => Text(tr('تعذّرت قراءة دفعاته')),
                data: (m) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      grid.isFuture
                          ? tr('الدورة {0} (لم تبدأ: دفع مسبق)', [
                              grid.cycleNumber,
                            ])
                          : tr('الدورة {0}', [grid.cycleNumber]),
                      style: text.titleSmall,
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    if (m.due == null)
                      Text(
                        tr('غير ملزَم بهذه الدورة'),
                        style: text.bodyMedium!.copyWith(color: p.textMuted),
                      )
                    else ...[
                      Text(
                        m.due!.exempt
                            ? tr('مجاني: لا يُطالَب بشيء')
                            : tr('المستحق {0} · المدفوع {1} · الباقي {2}', [
                                Money.format(m.due!.due),
                                Money.format(m.due!.paid),
                                Money.format(m.due!.remaining),
                              ]),
                        key: const ValueKey('student-due'),
                        style: text.bodyMedium,
                      ),
                      if (canPay && !m.due!.exempt && m.due!.remaining > 0) ...[
                        const SizedBox(height: ClaySpacing.md),
                        PayStartField(
                          starts: _key,
                          value: _start,
                          onChanged: (id) => setState(() => _start = id),
                        ),
                        ClayButton(
                          label: tr('تسديد الباقي ({0})', [
                            Money.format(m.due!.remaining),
                          ]),
                          icon: ClayIcons.payments,
                          expand: true,
                          loading: _busy,
                          onPressed: () => _pay(m.due!, all: true),
                        ),
                        if (perCycle > 1) ...[
                          const SizedBox(height: ClaySpacing.sm),
                          Text(tr('أو عدداً من الحصص'), style: text.bodySmall),
                          const SizedBox(height: ClaySpacing.xs),
                          Wrap(
                            spacing: ClaySpacing.sm,
                            runSpacing: ClaySpacing.xs,
                            children: [
                              for (var n = 1; n < perCycle; n++)
                                ClayChip(
                                  label: SessionCount.label(n),
                                  selected: _sessions == n,
                                  onTap: () => setState(() {
                                    _sessions = _sessions == n ? null : n;
                                    _amount.clear();
                                  }),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: ClaySpacing.sm),
                        ClayTextField(
                          controller: _amount,
                          label: tr('أو مبلغ (دج)'),
                          keyboardType: TextInputType.number,
                          textDirection: TextDirection.ltr,
                          error: _error,
                          onChanged: (_) {
                            if (_sessions != null) {
                              setState(() => _sessions = null);
                            }
                          },
                        ),
                        const SizedBox(height: ClaySpacing.sm),
                        ClayButton(
                          label: tr('تسديد'),
                          kind: ClayButtonKind.secondary,
                          expand: true,
                          loading: _busy,
                          onPressed: () => _pay(m.due!),
                        ),
                      ],
                    ],
                    const SizedBox(height: ClaySpacing.lg),
                    Text(tr('دفعاته في هذا الفوج'), style: text.titleSmall),
                    if (m.payments.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: ClaySpacing.xs),
                        child: Text(
                          tr('لا دفعات بعد'),
                          style: text.bodyMedium!.copyWith(color: p.textMuted),
                        ),
                      ),
                    for (final payment in m.payments)
                      ClayListTile(
                        key: ValueKey('student-payment-${payment.id}'),
                        title: Money.format(payment.amount),
                        subtitle: tr('{0}{1} · وصل {2}', [
                          payment.cycleNumber == null
                              ? ''
                              : 'الدورة ${payment.cycleNumber} · ',
                          paymentDateText(payment.createdAt),
                          payment.receiptNumber,
                        ]),
                        trailing: [
                          IconButton(
                            tooltip: tr('طباعة الوصل'),
                            icon: const ClayIcon(Icons.print_outlined),
                            onPressed: () => unawaited(
                              printReceipts(widget.pageContext, [payment.id]),
                            ),
                          ),
                          if (ref.can(
                            PermissionModule.payments,
                            PermissionAction.delete,
                          ))
                            IconButton(
                              tooltip: tr('حذف الدفعة نهائياً'),
                              icon: const ClayIcon(
                                Icons.delete_outline_outlined,
                              ),
                              onPressed: () => unawaited(_delete(payment)),
                            ),
                        ],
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
