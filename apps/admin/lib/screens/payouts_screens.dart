import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'class_payouts_screens.dart';
import 'teacher_pay_dialog.dart';

/// خلاص الأساتذة: ما يستحقونه من نصيبهم عن الدورات المكتملة (بقدر ما سدّد
/// التلاميذ وحضروا)، وما أُفرج عنه لاحقاً حين دفع المتأخرون، مع تسليم المال.
class PayoutsScreen extends ConsumerStatefulWidget {
  const PayoutsScreen({super.key});

  @override
  ConsumerState<PayoutsScreen> createState() => _PayoutsScreenState();
}

class _PayoutsScreenState extends ConsumerState<PayoutsScreen> {
  PayoutStatus _status = PayoutStatus.unpaid;
  String? _teacherId;
  bool? _classes;

  @override
  Widget build(BuildContext context) {
    final flags = ref.watch(featureFlagsProvider);
    final showClasses = flags.privateClasses
        ? (_classes ?? !flags.supportGroups)
        : false;
    final sections = flags.privateClasses && flags.supportGroups
        ? Padding(
            padding: const EdgeInsets.fromLTRB(
              ClaySpacing.screenPadding,
              0,
              ClaySpacing.screenPadding,
              ClaySpacing.md,
            ),
            child: Wrap(
              spacing: ClaySpacing.sm,
              children: [
                ClayChip(
                  key: const Key('payouts-groups'),
                  label: tr('أفواج الدعم'),
                  selected: !showClasses,
                  onTap: () => setState(() => _classes = false),
                ),
                ClayChip(
                  key: const Key('payouts-classes'),
                  label: tr('أقسام المدرسة'),
                  selected: showClasses,
                  onTap: () => setState(() => _classes = true),
                ),
              ],
            ),
          )
        : null;
    if (showClasses) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('خلاص الأساتذة'), showBack: true),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?sections,
            const Expanded(child: ClassPayoutsPanel()),
          ],
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final teachers =
        ref.watch(teacherOptionsProvider).value ?? const <TeacherRow>[];
    final summary = ref.watch(payoutSummaryProvider(_teacherId)).value;
    final payouts = ref.watch(
      payoutsProvider((status: _status, teacherId: _teacherId)),
    );

    return Scaffold(
      appBar: ClayAppBar(title: tr('خلاص الأساتذة'), showBack: true),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?sections,
          if (summary != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.screenPadding,
              ),
              child: ClayCard(
                flat: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('يُسلَّم للأساتذة {0}', [
                        Money.format(summary.unpaid),
                      ]),
                      style: text.titleSmall!.copyWith(
                        color: summary.unpaid > 0 ? p.status.warning : p.text,
                      ),
                    ),
                    Text(
                      tr('سُلِّم {0} · معلّق {1}', [
                        Money.format(summary.paid),
                        Money.format(summary.pending),
                      ]),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                    if (summary.pending > 0)
                      Text(
                        tr(
                          'المعلّق ينتظر تسديد تلاميذ لم يدفعوا، ويُفرج عنه تلقائياً حين يدفعون',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                  ],
                ),
              ),
            ),
          ClayFilterRow(
            children: [
              ClayDropdown<String?>(
                label: tr('الأستاذ'),
                value: _teacherId,
                options: [
                  ClayOption(value: null, label: tr('كل الأساتذة')),
                  for (final t in teachers)
                    ClayOption(value: t.id, label: t.name),
                ],
                onChanged: (value) => setState(() => _teacherId = value),
              ),
              Wrap(
                spacing: ClaySpacing.sm,
                children: [
                  for (final status in PayoutStatus.values)
                    ClayChip(
                      label: status.label,
                      selected: _status == status,
                      onTap: () => setState(() => _status = status),
                    ),
                ],
              ),
            ],
          ),
          Expanded(
            child: payouts.when(
              loading: () => const ClaySkeletonList(),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة الخلاصات'),
                onRetry: () => ref.invalidate(payoutsProvider),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return ClayEmptyView(
                    title: _status == PayoutStatus.unpaid
                        ? tr('لا خلاص ينتظر التسليم')
                        : tr('لا خلاصات'),
                    message: tr('يظهر خلاص الأستاذ عند اكتمال دورة فوجه'),
                    icon: ClayIcons.payments,
                  );
                }
                return ClayRows(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ClaySpacing.screenPadding,
                  ),
                  itemCount: items.length,
                  itemExtent: 104,
                  itemBuilder: (context, i) => _PayoutTile(item: items[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// «دُفع منه 2 400 دج من 4 800 دج» لخلاص غطّت دفعات «دفع الأستاذ» جزءاً منه.
String partlySettledText(PayoutItem item) => tr('دُفع منه {0} من {1}', [
  Money.format(item.settled),
  Money.format(item.amount),
]);

class _PayoutTile extends StatelessWidget {
  const _PayoutTile({required this.item});

  final PayoutItem item;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ClayListTile(
      title: item.teacherName,
      subtitle:
          '${item.groupLabel}\n'
          '${item.settled > 0 ? partlySettledText(item) : item.kindLabel}',
      subtitleLines: 2,
      onTap: () => context.push('/payouts/${item.id}'),
      trailing: [
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(Money.format(item.due), style: text.titleSmall),
            item.isPaid
                ? ClayBadge(label: tr('مسلَّم'), tone: ClayTone.success)
                : ClayBadge(label: tr('غير مسلَّم'), tone: ClayTone.warning),
          ],
        ),
      ],
    );
  }
}

/// تفصيل خلاص: نصيب الأستاذ من كل تلميذ (حضوره وما غطّاه دفعه)، والنصيب
/// المعلّق، وزر تسليم المال للأستاذ.
class PayoutDetailsScreen extends ConsumerStatefulWidget {
  const PayoutDetailsScreen({required this.payoutId, super.key});

  final String payoutId;

  @override
  ConsumerState<PayoutDetailsScreen> createState() =>
      _PayoutDetailsScreenState();
}

class _PayoutDetailsScreenState extends ConsumerState<PayoutDetailsScreen> {
  bool _saving = false;
  String? _error;

  /// صفحة الفوج، ولو انتهت دورته وأُرشف: منها أوقات الحصص والدفع الجزئي والطباعة. وما تغيّر فيها يغيّر الباقي.
  Future<void> _openGroup(String groupId) async {
    await context.push<void>('/groups/$groupId');
    if (mounted) ref.invalidate(payoutDetailProvider(widget.payoutId));
  }

  Future<void> _deliver(PayoutDetail detail) async {
    final item = detail.item;
    final ok = await showClayConfirm(
      context,
      title: tr('تسليم المبلغ للأستاذ'),
      message: [
        tr('تأكيد تسليم {0} إلى {1} عن {2}؟ لا يمكن التراجع عن التسليم.', [
          Money.format(item.due),
          item.teacherName,
          item.groupLabel,
        ]),
        if (item.settled > 0)
          tr('{0}، وهذا هو الباقي.', [partlySettledText(item)]),
      ].join('\n'),
      confirmLabel: tr('تسليم'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final userId = ref.read(sessionProvider).value?.accountId;
      if (userId != null) {
        // باقي خلاص دُفع جزء منه يُسجَّل دفعةً بوصل، ولا يقبلها الخادم ممن لا يملك الإضافة.
        final prefix = canPayTeachers(ref)
            ? await ref.read(paymentServiceProvider).device.receiptPrefix()
            : null;
        await ref
            .read(payoutServiceProvider)
            .markPaid(
              item.id,
              paidBy: userId,
              receiptPrefix: prefix,
              confirmed: item.due,
            );
      }
    } on ValidationException catch (e) {
      if (mounted) {
        setState(
          () => _error = tr(e.errors.values.firstOrNull ?? 'تعذّر التسليم'),
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(payoutDetailProvider(widget.payoutId));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final detail = ref.watch(payoutDetailProvider(widget.payoutId));
    final canDeliver = ref.can(PermissionModule.payouts, PermissionAction.edit);
    final canOpenGroup =
        ref.can(PermissionModule.groups, PermissionAction.view) &&
        ref.watch(featureFlagsProvider).supportGroups;
    return Scaffold(
      appBar: ClayAppBar(title: tr('تفصيل الخلاص'), showBack: true),
      body: detail.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة الخلاص'),
          onRetry: () => ref.invalidate(payoutDetailProvider),
        ),
        data: (d) {
          if (d == null) {
            return ClayEmptyView(title: tr('هذا الخلاص غير موجود'));
          }
          final item = d.item;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                child: ClayCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.teacherName,
                              style: text.titleMedium,
                            ),
                          ),
                          item.isPaid
                              ? ClayBadge(
                                  label: tr('مسلَّم'),
                                  tone: ClayTone.success,
                                )
                              : ClayBadge(
                                  label: tr('غير مسلَّم'),
                                  tone: ClayTone.warning,
                                ),
                        ],
                      ),
                      Text(item.groupLabel, style: text.bodyMedium),
                      Text(
                        item.kindLabel,
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      const SizedBox(height: ClaySpacing.sm),
                      Text(
                        Money.format(item.due),
                        style: text.headlineSmall!.copyWith(color: p.accent),
                      ),
                      if (item.settled > 0)
                        Text(
                          tr('الباقي للتسليم. {0}', [partlySettledText(item)]),
                          style: text.bodyMedium,
                        ),
                      Text(
                        d.payModel == GroupPayModel.perHour
                            ? tr('أجر الساعة {0}', [Money.format(d.hourlyRate)])
                            : tr('نصيبه من التلميذ الكامل {0}', [
                                Money.format(d.ratePerStudent),
                              ]),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      if (d.pending > 0)
                        Text(
                          tr('معلّق حتى يدفع التلاميذ: {0}', [
                            Money.format(d.pending),
                          ]),
                          style: text.bodyMedium!.copyWith(
                            color: p.status.warning,
                          ),
                        ),
                      if (item.isPaid)
                        Text(
                          tr('سُلِّم {0} — {1}', [
                            paymentDateText(item.payout.paidAt!),
                            d.paidByName ?? '',
                          ]),
                          style: text.bodyMedium,
                        ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: ClaySpacing.sm),
                          child: Text(
                            _error!,
                            key: const ValueKey('payout-error'),
                            style: text.bodyMedium!.copyWith(
                              color: p.status.danger,
                            ),
                          ),
                        ),
                      if (!item.isPaid &&
                          canDeliver &&
                          item.settled > 0 &&
                          !canPayTeachers(ref))
                        Padding(
                          padding: const EdgeInsets.only(top: ClaySpacing.md),
                          child: Text(
                            tr(PayoutService.partlySettledNeedsAdd),
                            key: const ValueKey('payout-needs-add'),
                            style: text.bodySmall!.copyWith(color: p.textMuted),
                          ),
                        )
                      else if (!item.isPaid && canDeliver) ...[
                        const SizedBox(height: ClaySpacing.md),
                        ClayButton(
                          label: tr('تسليم المبلغ للأستاذ'),
                          icon: ClayIcons.check,
                          expand: true,
                          loading: _saving,
                          onPressed: () => _deliver(d),
                        ),
                      ],
                      if (canOpenGroup) ...[
                        const SizedBox(height: ClaySpacing.sm),
                        ClayButton(
                          label: tr('فتح الفوج'),
                          icon: ClayIcons.groups,
                          kind: ClayButtonKind.secondary,
                          expand: true,
                          onPressed: () => _openGroup(item.payout.groupId),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Expanded(
                child: d.lines.isEmpty
                    ? ClayEmptyView(
                        title: tr('لا تلاميذ في هذا الخلاص'),
                        icon: ClayIcons.students,
                      )
                    : ClayRows(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ClaySpacing.screenPadding,
                        ),
                        itemCount: d.lines.length,
                        itemExtent: 88,
                        itemBuilder: (context, i) =>
                            _LineTile(line: d.lines[i]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line});

  final PayoutDetailLine line;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final l = line.line;
    return ClayListTile(
      // المدة في سطرها: مع الموعد في سطر واحد تُقتطع على الهاتف.
      title: l.isSession ? l.sessionWhen : line.name,
      subtitle: l.isSession
          ? PayoutLine.durationLabel(l.minutes)
          : tr('حضر {0} · غطّى دفعه {1} حصة', [l.attended, l.covered]),
      trailing: [
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(Money.format(l.earned), style: text.titleSmall),
            if (l.pending > 0)
              ClayBadge(
                label: tr('معلّق {0}', [Money.format(l.pending)]),
                tone: ClayTone.warning,
              ),
          ],
        ),
      ],
    );
  }
}
