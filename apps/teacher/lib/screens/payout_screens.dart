import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'classes_screens.dart';

/// «2026-11-14 10:30» من وقت بالمللي ثانية.
String _dateText(int millis) {
  final t = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toLocal();
  return '${DateKey.of(t)} '
      '${DateKey.formatMinutes(DateKey.minutesOf(t))}';
}

/// «دُفع منه 2 400 دج من 4 800 دج» لخلاص سُلِّم جزء منه.
String _partlySettled(PayoutItem item) => tr('دُفع منه {0} من {1}', [
  Money.format(item.settled),
  Money.format(item.amount),
]);

/// خلاصي: ما يستحقه الأستاذ من نصيبه عن دوراته المكتملة وما سُلِّم له وما
/// بقي معلّقاً حتى يسدّد التلاميذ، مع قائمة خلاصاته وتفصيلها.
class TeacherPayoutScreen extends ConsumerStatefulWidget {
  const TeacherPayoutScreen({super.key});

  @override
  ConsumerState<TeacherPayoutScreen> createState() =>
      _TeacherPayoutScreenState();
}

class _TeacherPayoutScreenState extends ConsumerState<TeacherPayoutScreen> {
  /// `true` لـ«أقسامي»؛ `null` حتى يختار (الافتراضي حسب أنواع الدراسة).
  bool? _classes;

  @override
  Widget build(BuildContext context) {
    final flags = ref.watch(featureFlagsProvider);
    final classes = flags.privateClasses && (_classes ?? !flags.supportGroups);
    final body = classes ? const MyClassPayPanel() : _groupsBody(context);
    if (!flags.privateClasses || !flags.supportGroups) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ClaySpacing.screenPadding,
            ClaySpacing.sm,
            ClaySpacing.screenPadding,
            0,
          ),
          child: Wrap(
            spacing: ClaySpacing.sm,
            children: [
              ClayChip(
                key: const Key('payout-groups'),
                label: tr('أفواج الدعم'),
                selected: !classes,
                onTap: () => setState(() => _classes = false),
              ),
              ClayChip(
                key: const Key('payout-classes'),
                label: tr('أقسامي'),
                selected: classes,
                onTap: () => setState(() => _classes = true),
              ),
            ],
          ),
        ),
        Expanded(child: body),
      ],
    );
  }

  Widget _groupsBody(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final me = ref.watch(myTeacherIdProvider);
    if (me == null) return const ClayLoadingView();
    final summary = ref.watch(payoutSummaryProvider(me)).value;
    final payouts = ref.watch(
      payoutsProvider((status: PayoutStatus.all, teacherId: me)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (summary != null)
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: ClayCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('يُسلَّم لي'), style: text.bodyMedium),
                  Text(
                    Money.format(summary.unpaid),
                    style: text.headlineSmall!.copyWith(
                      color: summary.unpaid > 0 ? p.status.warning : p.text,
                    ),
                  ),
                  const SizedBox(height: ClaySpacing.xs),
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
                        'المعلّق نصيب تلاميذ لم يسدّدوا بعد؛ يُضاف إلى خلاصك حين يدفعون',
                      ),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                ],
              ),
            ),
          ),
        Expanded(
          child: payouts.when(
            loading: () => const ClaySkeletonList(),
            error: (_, _) => ClayErrorView(
              message: tr('تعذّرت قراءة خلاصاتك'),
              onRetry: () => ref.invalidate(payoutsProvider),
            ),
            data: (items) {
              if (items.isEmpty) {
                return ClayEmptyView(
                  title: tr('لا خلاصات بعد'),
                  message: tr('يظهر خلاصك عند اكتمال دورة فوج من أفواجك'),
                  icon: ClayIcons.payments,
                );
              }
              return ClayRows(
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                ),
                itemCount: items.length,
                itemExtent: 104,
                itemBuilder: (context, i) {
                  final item = items[i];
                  return ClayListTile(
                    title: item.groupLabel,
                    subtitle: item.settled > 0
                        ? _partlySettled(item)
                        : item.kindLabel,
                    onTap: () => context.push('/payouts/${item.id}'),
                    trailing: [
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(Money.format(item.due), style: text.titleSmall),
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
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// تفصيل خلاص الأستاذ: نصيبه من كل تلميذ (حضوره وما غطّاه دفعه) والمعلّق.
class TeacherPayoutDetailsScreen extends ConsumerWidget {
  const TeacherPayoutDetailsScreen({required this.payoutId, super.key});

  final String payoutId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final me = ref.watch(myTeacherIdProvider);
    final detail = ref.watch(payoutDetailProvider(payoutId));
    return Scaffold(
      appBar: ClayAppBar(title: tr('تفصيل الخلاص'), showBack: true),
      body: detail.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة الخلاص'),
          onRetry: () => ref.invalidate(payoutDetailProvider),
        ),
        data: (d) {
          if (d == null || d.item.payout.teacherId != me) {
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
                      Text(item.groupLabel, style: text.titleMedium),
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
                          tr('الباقي للتسليم. {0}', [_partlySettled(item)]),
                          style: text.bodyMedium,
                        ),
                      Text(
                        d.payModel == GroupPayModel.perHour
                            ? tr('أجر الساعة {0}', [Money.format(d.hourlyRate)])
                            : tr('نصيبك من التلميذ الكامل {0}', [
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
                      Text(
                        item.isPaid
                            ? tr('سُلِّم {0}', [_dateText(item.payout.paidAt!)])
                            : tr('لم يُسلَّم بعد'),
                        style: text.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ClayRows(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ClaySpacing.screenPadding,
                  ),
                  itemCount: d.lines.length,
                  itemExtent: 88,
                  itemBuilder: (context, i) {
                    final l = d.lines[i].line;
                    return ClayListTile(
                      title: l.isSession ? l.sessionWhen : d.lines[i].name,
                      subtitle: l.isSession
                          ? PayoutLine.durationLabel(l.minutes)
                          : tr('حضر {0} · غطّى دفعه {1} حصة', [
                              l.attended,
                              l.covered,
                            ]),
                      trailing: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              Money.format(l.earned),
                              style: text.titleSmall,
                            ),
                            if (l.pending > 0)
                              ClayBadge(
                                label: tr('معلّق {0}', [
                                  Money.format(l.pending),
                                ]),
                                tone: ClayTone.warning,
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
