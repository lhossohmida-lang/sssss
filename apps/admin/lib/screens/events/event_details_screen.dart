import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import '../student_picker.dart';
import 'event_providers.dart';
import 'events_tab.dart';

void _say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// ينفّذ [action] ويعرض رسالة الخطأ إن رفضه التحقق.
Future<bool> _run(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
    return true;
  } on ValidationException catch (e) {
    if (context.mounted) _say(context, tr(e.toString()));
    return false;
  }
}

/// صفحة فعالية: الفائدة أعلاها، ثم المشاركون والدفعات والمصاريف.
class EventDetailsScreen extends ConsumerWidget {
  const EventDetailsScreen({required this.eventId, super.key});

  final String eventId;

  Future<void> _changeStatus(
    BuildContext context,
    WidgetRef ref,
    SchoolEventRow event,
  ) async {
    final current = SchoolEventStatus.fromCode(event.status);
    final picked = await showClayBottomSheet<SchoolEventStatus>(
      context,
      title: tr('حالة الفعالية'),
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final status in SchoolEventStatus.values)
            ClayListTile(
              title: tr(status.label),
              subtitle: switch (status) {
                SchoolEventStatus.open => tr('يقبل التسجيل والدفع'),
                SchoolEventStatus.closed => tr(
                  'لا تسجيل جديد من الأولياء، ويبقى الدفع',
                ),
                SchoolEventStatus.finished => tr('انتهت الفعالية'),
                SchoolEventStatus.cancelled => tr(
                  'أُلغيت؛ تبقى دفعاتها ومصاريفها في السجل',
                ),
              },
              trailing: [
                if (status == current)
                  const ClayIcon(ClayIcons.check, semanticLabel: ''),
              ],
              onTap: () => Navigator.of(sheet).pop(status),
            ),
        ],
      ),
    );
    if (picked == null || picked == current || !context.mounted) return;
    await _run(
      context,
      () => ref.read(eventServiceProvider).setStatus(event.id, picked),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    SchoolEventRow event,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الفعالية'),
      message: tr(
        'حذف «{0}» ومشاركيها؟ فعالية لها دفعات أو مصاريف لا تُحذف بل تُلغى.',
        [event.title],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final done = await _run(
      context,
      () => ref.read(eventServiceProvider).remove(event.id),
    );
    if (done && context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final event = ref.watch(eventProvider(eventId));
    final canEdit = ref.can(PermissionModule.events, PermissionAction.edit);
    final canDelete = ref.can(PermissionModule.events, PermissionAction.delete);
    return event.when(
      loading: () => const Scaffold(body: ClayLoadingView()),
      error: (_, _) => Scaffold(
        appBar: ClayAppBar(title: tr('الفعالية'), showBack: true),
        body: ClayErrorView(
          message: tr('تعذّرت قراءة الفعالية'),
          onRetry: () => ref.invalidate(eventProvider(eventId)),
        ),
      ),
      data: (event) {
        if (event == null) {
          return Scaffold(
            appBar: ClayAppBar(title: tr('الفعالية'), showBack: true),
            body: ClayEmptyView(title: tr('الفعالية غير موجودة')),
          );
        }
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: ClayAppBar(
              title: event.title,
              showBack: true,
              actions: [
                if (canEdit)
                  IconButton(
                    tooltip: tr('تعديل الفعالية'),
                    icon: const ClayIcon(ClayIcons.edit),
                    onPressed: () => context.push('/events/${event.id}/edit'),
                  ),
                if (canDelete)
                  IconButton(
                    tooltip: tr('حذف الفعالية'),
                    icon: const ClayIcon(ClayIcons.delete),
                    onPressed: () => _delete(context, ref, event),
                  ),
              ],
            ),
            body: NestedScrollView(
              headerSliverBuilder: (context, _) => [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      ClaySpacing.screenPadding,
                      ClaySpacing.md,
                      ClaySpacing.screenPadding,
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _EventHeader(
                          event: event,
                          canEdit: canEdit,
                          onStatus: () => _changeStatus(context, ref, event),
                        ),
                        const SizedBox(height: ClaySpacing.md),
                        _ProfitCard(eventId: event.id),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: TabBar(
                    tabs: [
                      Tab(text: tr('المشاركون')),
                      Tab(text: tr('الدفعات')),
                      Tab(text: tr('المصاريف')),
                    ],
                  ),
                ),
              ],
              body: TabBarView(
                children: [
                  _ParticipantsTab(event: event),
                  _PaymentsTab(event: event),
                  _ExpensesTab(event: event),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// سطر التاريخ والمكان وشارات الحالة والنشر، وزرّا الحالة والنشر.
class _EventHeader extends ConsumerWidget {
  const _EventHeader({
    required this.event,
    required this.canEdit,
    required this.onStatus,
  });

  final SchoolEventRow event;
  final bool canEdit;
  final VoidCallback onStatus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final status = SchoolEventStatus.fromCode(event.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eventWhenText(event),
          style: text.bodyMedium!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.xs),
        Wrap(
          spacing: ClaySpacing.xs,
          runSpacing: ClaySpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ClayBadge(
              label: event.fee == 0
                  ? tr('مجانية')
                  : tr('الحقوق {0}', [Money.format(event.fee)]),
              tone: ClayTone.info,
            ),
            ClayBadge(label: tr(status.label), tone: eventStatusTone(status)),
            ClayBadge(
              label: event.published
                  ? tr('منشورة للأولياء · مهلة {0}', [
                      eventHoldText(event.holdHours),
                    ])
                  : tr('غير منشورة للأولياء'),
              tone: event.published ? ClayTone.success : ClayTone.neutral,
            ),
          ],
        ),
        if (canEdit) ...[
          const SizedBox(height: ClaySpacing.sm),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              ClayButton(
                label: tr('تغيير الحالة'),
                kind: ClayButtonKind.secondary,
                onPressed: onStatus,
              ),
              ClayButton(
                key: const ValueKey('event-publish'),
                label: event.published
                    ? tr('إخفاء عن الأولياء')
                    : tr('نشر للأولياء'),
                kind: ClayButtonKind.secondary,
                onPressed: () => _run(
                  context,
                  () => ref
                      .read(eventServiceProvider)
                      .setPublished(event.id, !event.published),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// أعلى الصفحة: المحصَّل والمصاريف والفائدة الآن والفائدة المتوقعة.
class _ProfitCard extends ConsumerWidget {
  const _ProfitCard({required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(eventSummaryProvider(eventId)).value;
    if (summary == null) return const SizedBox(height: 120);
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final tiles = [
      _MoneyTile(
        label: tr('المحصَّل'),
        value: Money.format(summary.collected),
        icon: ClayIcons.payments,
        color: p.status.info,
      ),
      _MoneyTile(
        label: tr('المصاريف'),
        value: Money.format(summary.expenses),
        icon: ClayIcons.expenses,
        color: p.status.warning,
      ),
      _MoneyTile(
        key: const ValueKey('event-profit-now'),
        label: tr('الفائدة الآن'),
        value: Money.signed(summary.profitNow),
        icon: ClayIcons.stats,
        color: summary.profitNow < 0 ? p.status.danger : p.status.success,
        emphasis: true,
      ),
      _MoneyTile(
        key: const ValueKey('event-profit-expected'),
        label: tr('الفائدة المتوقعة'),
        value: Money.signed(summary.profitExpected),
        icon: ClayIcons.dues,
        color: summary.profitExpected < 0 ? p.status.danger : p.accent,
      ),
    ];
    final seats = summary.seatsLeft;
    final line = [
      tr('مؤكد {0}', [summary.confirmed]),
      tr('مؤقت {0}', [summary.pendingActive]),
      if (seats != null) tr('الأماكن الباقية {0}', [seats]),
      tr('الباقي على المشاركين {0}', [
        Money.format(summary.outstanding + summary.pendingDue),
      ]),
    ].join(' · ');
    return ClayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final perRow = constraints.maxWidth >= 560 ? 4 : 2;
              final width =
                  (constraints.maxWidth - ClaySpacing.sm * (perRow - 1)) /
                  perRow;
              return Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.sm,
                children: [
                  for (final tile in tiles) SizedBox(width: width, child: tile),
                ],
              );
            },
          ),
          const SizedBox(height: ClaySpacing.sm),
          Text(line, style: text.bodySmall!.copyWith(color: p.textMuted)),
        ],
      ),
    );
  }
}

class _MoneyTile extends StatelessWidget {
  const _MoneyTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.emphasis = false,
    super.key,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClayIcon(icon, size: 18, color: color),
              const SizedBox(width: ClaySpacing.xs),
              Flexible(
                child: Text(
                  label,
                  style: text.labelMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (emphasis ? text.titleLarge : text.titleMedium)!.copyWith(
              color: emphasis ? color : null,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// المشاركون

enum _ParticipantFilter { all, confirmed, pending, unpaid, partly, full }

class _ParticipantsTab extends ConsumerStatefulWidget {
  const _ParticipantsTab({required this.event});

  final SchoolEventRow event;

  @override
  ConsumerState<_ParticipantsTab> createState() => _ParticipantsTabState();
}

class _ParticipantsTabState extends ConsumerState<_ParticipantsTab> {
  _ParticipantFilter _filter = _ParticipantFilter.all;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // العدّ التنازلي ونهاية المهل تُحسب من الساعة كل دقيقة، دون انتظار الكانس.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  bool _matches(EventParticipantItem item, EventParticipantState state) {
    final fullyPaid = item.paid >= item.feeDue;
    return switch (_filter) {
      _ParticipantFilter.all => true,
      _ParticipantFilter.confirmed => state == EventParticipantState.confirmed,
      _ParticipantFilter.pending => state == EventParticipantState.pending,
      _ParticipantFilter.unpaid => item.paid == 0 && item.feeDue > 0,
      _ParticipantFilter.partly => item.paid > 0 && !fullyPaid,
      _ParticipantFilter.full => fullyPaid,
    };
  }

  Future<void> _addStudents(List<EventParticipantItem> items) async {
    final now = ref.read(eventClockProvider)().millisecondsSinceEpoch;
    final picked = await pickExistingStudents(
      context,
      exclude: {
        for (final item in items)
          if (eventStateAt(item, now).active) item.studentId,
      },
      title: 'إضافة تلاميذ إلى الفعالية',
      emptyMessage: 'كل التلاميذ المسجَّلين مشاركون أصلاً',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    var added = 0;
    final ok = await _run(context, () async {
      added = await ref.read(eventParticipantServiceProvider).addStudents(
        widget.event.id,
        [for (final s in picked) s.id],
      );
    });
    if (ok && mounted) _say(context, tr('أُضيف {0} مشاركاً', [added]));
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = ref.can(PermissionModule.events, PermissionAction.add);
    final canEdit = ref.can(PermissionModule.events, PermissionAction.edit);
    final participants = ref.watch(eventParticipantsProvider(widget.event.id));
    final now = ref.watch(eventClockProvider)().millisecondsSinceEpoch;
    return participants.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة المشاركين'),
        onRetry: () =>
            ref.invalidate(eventParticipantsProvider(widget.event.id)),
      ),
      data: (items) {
        final active = <(EventParticipantItem, EventParticipantState)>[];
        final expired = <EventParticipantItem>[];
        final cancelled = <EventParticipantItem>[];
        for (final item in items) {
          final state = eventStateAt(item, now);
          switch (state) {
            case EventParticipantState.expired:
              expired.add(item);
            case EventParticipantState.cancelled:
              cancelled.add(item);
            case EventParticipantState.pending ||
                EventParticipantState.confirmed:
              active.add((item, state));
          }
        }
        final shown = [
          for (final (item, state) in active)
            if (_matches(item, state)) (item, state),
        ];
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            if (canAdd) ...[
              ClayButton(
                key: const ValueKey('event-add-students'),
                label: tr('إضافة تلاميذ'),
                icon: ClayIcons.add,
                expand: true,
                onPressed: () => _addStudents(items),
              ),
              const SizedBox(height: ClaySpacing.md),
            ],
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                for (final filter in _ParticipantFilter.values)
                  ClayChip(
                    label: switch (filter) {
                      _ParticipantFilter.all => tr('الكل ({0})', [
                        active.length,
                      ]),
                      _ParticipantFilter.confirmed => tr('مؤكد'),
                      _ParticipantFilter.pending => tr('مؤقت'),
                      _ParticipantFilter.unpaid => tr('لم يدفع'),
                      _ParticipantFilter.partly => tr('دفع جزءاً'),
                      _ParticipantFilter.full => tr('دفع كاملاً'),
                    },
                    selected: _filter == filter,
                    onTap: () => setState(() => _filter = filter),
                  ),
              ],
            ),
            const SizedBox(height: ClaySpacing.md),
            if (shown.isEmpty)
              SizedBox(
                height: 200,
                child: ClayEmptyView(
                  title: active.isEmpty
                      ? tr('لا مشاركين بعد')
                      : tr('لا مشاركين بهذا الشرط'),
                  message: active.isEmpty
                      ? tr(
                          'أضف التلاميذ من هنا، أو يسجّلهم أولياؤهم من تطبيق التلميذ',
                        )
                      : null,
                ),
              ),
            for (final (item, state) in shown)
              _ParticipantTile(
                event: widget.event,
                item: item,
                state: state,
                nowMs: now,
              ),
            if (expired.isNotEmpty)
              _EndedSection(
                key: const ValueKey('event-expired-section'),
                title: tr('حُذفوا تلقائياً لعدم الدفع ({0})', [expired.length]),
                items: expired,
                event: widget.event,
                canRestore: canEdit,
              ),
            if (cancelled.isNotEmpty)
              _EndedSection(
                key: const ValueKey('event-cancelled-section'),
                title: tr('ملغاة ({0})', [cancelled.length]),
                items: cancelled,
                event: widget.event,
                canRestore: canEdit,
              ),
          ],
        );
      },
    );
  }
}

/// صف مشارك: اسمه ومستواه وحالته وما دفع، وأفعاله في ورقة عند الضغط.
class _ParticipantTile extends ConsumerWidget {
  const _ParticipantTile({
    required this.event,
    required this.item,
    required this.state,
    required this.nowMs,
  });

  final SchoolEventRow event;
  final EventParticipantItem item;
  final EventParticipantState state;
  final int nowMs;

  String _stateText() {
    if (state == EventParticipantState.pending) {
      final end = item.row.expiresAt ?? nowMs;
      return tr('مؤقت — يُحذف بعد {0}', [
        eventTimeLeftText(Duration(milliseconds: end - nowMs)),
      ]);
    }
    return tr(state.label);
  }

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    final canAdd = ref
        .read(sessionProvider)
        .value
        ?.can(PermissionModule.events, PermissionAction.add);
    final canEdit = ref
        .read(sessionProvider)
        .value
        ?.can(PermissionModule.events, PermissionAction.edit);
    final action = await showClayBottomSheet<String>(
      context,
      title: item.studentName,
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if ((canAdd ?? false) && item.remaining > 0)
            ClayListTile(
              title: tr('تسجيل دفع'),
              leading: const ClayIcon(ClayIcons.payments),
              onTap: () => Navigator.of(sheet).pop('pay'),
            ),
          if ((canEdit ?? false) && state == EventParticipantState.pending) ...[
            ClayListTile(
              title: tr('تأكيد دون دفع'),
              leading: const ClayIcon(ClayIcons.check),
              onTap: () => Navigator.of(sheet).pop('confirm'),
            ),
            ClayListTile(
              title: tr('تمديد المهلة'),
              leading: const ClayIcon(Icons.timer_outlined),
              onTap: () => Navigator.of(sheet).pop('extend'),
            ),
          ],
          if (canEdit ?? false) ...[
            ClayListTile(
              title: tr('تعديل الحقوق'),
              subtitle: tr('تخفيض أو إعفاء لهذا المشارك'),
              leading: const ClayIcon(ClayIcons.dues),
              onTap: () => Navigator.of(sheet).pop('fee'),
            ),
            ClayListTile(
              title: tr('إلغاء التسجيل'),
              leading: const ClayIcon(ClayIcons.close),
              onTap: () => Navigator.of(sheet).pop('cancel'),
            ),
          ],
          if (item.parentPhone.isNotEmpty)
            ClayListTile(
              title: tr('اتصال بالوليّ'),
              subtitle: item.parentPhone,
              leading: const ClayIcon(Icons.call_outlined),
              onTap: () => Navigator.of(sheet).pop('call'),
            ),
        ],
      ),
    );
    if (action == null || !context.mounted) return;
    final service = ref.read(eventParticipantServiceProvider);
    switch (action) {
      case 'pay':
        await recordEventPayment(
          context,
          ref,
          event: event,
          item: item,
          confirm: canEdit ?? false,
        );
      case 'confirm':
        await _run(context, () => service.confirmWithoutPayment(item.id));
      case 'extend':
        final hours = await showDialog<int>(
          context: context,
          builder: (_) => _ExtendDialog(initial: event.holdHours),
        );
        if (hours != null && context.mounted) {
          await _run(context, () => service.extendHold(item.id, hours));
        }
      case 'fee':
        final amount = await showDialog<int>(
          context: context,
          builder: (_) => _FeeDialog(item: item),
        );
        if (amount != null && context.mounted) {
          await _run(context, () => service.setFeeDue(item.id, amount));
        }
      case 'cancel':
        final ok = await showClayConfirm(
          context,
          title: tr('إلغاء التسجيل'),
          message: item.paid > 0
              ? tr('يبقى ما دفعه {0} ({1}) في السجل.', [
                  item.studentName,
                  Money.format(item.paid),
                ])
              : tr('إلغاء تسجيل {0} في «{1}»؟', [
                  item.studentName,
                  event.title,
                ]),
          confirmLabel: tr('إلغاء التسجيل'),
          danger: true,
        );
        if (ok && context.mounted) {
          await _run(context, () => service.cancel(item.id));
        }
      case 'call':
        unawaited(launchExternal(Uri(scheme: 'tel', path: item.parentPhone)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.events, PermissionAction.add);
    final subtitle = [
      ?item.levelName,
      _stateText(),
      tr('دفع {0} من {1}', [
        Money.format(item.paid),
        Money.format(item.feeDue),
      ]),
    ].join(' · ');
    return ClayListTile(
      key: ValueKey('participant-${item.studentId}'),
      title: item.studentName,
      subtitle: subtitle,
      subtitleLines: 2,
      leading: ClayIcon(
        state == EventParticipantState.pending
            ? Icons.hourglass_bottom_outlined
            : Icons.check_circle_outline_outlined,
        color: state == EventParticipantState.pending
            ? context.palette.status.warning
            : context.palette.status.success,
      ),
      trailing: [
        if (canAdd && item.remaining > 0)
          IconButton(
            tooltip: tr('تسجيل دفع'),
            icon: const ClayIcon(ClayIcons.payments),
            onPressed: () => recordEventPayment(
              context,
              ref,
              event: event,
              item: item,
              confirm:
                  ref
                      .read(sessionProvider)
                      .value
                      ?.can(PermissionModule.events, PermissionAction.edit) ??
                  false,
            ),
          ),
      ],
      onTap: () => _actions(context, ref),
    );
  }
}

/// قسم مطويّ لمن انتهت مهلتهم أو أُلغوا، بزر «إعادة» يعيد التلميذ مؤكداً.
class _EndedSection extends ConsumerWidget {
  const _EndedSection({
    required this.title,
    required this.items,
    required this.event,
    required this.canRestore,
    super.key,
  });

  final String title;
  final List<EventParticipantItem> items;
  final SchoolEventRow event;
  final bool canRestore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.md),
      child: ClayCard(
        flat: true,
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          title: Text(title),
          shape: const Border(),
          collapsedShape: const Border(),
          children: [
            for (final item in items)
              ListTile(
                title: Text(item.studentName),
                subtitle: Text(
                  [
                    ?item.levelName,
                    if (item.paid > 0) tr('دفع {0}', [Money.format(item.paid)]),
                  ].join(' · '),
                ),
                trailing: canRestore
                    ? TextButton(
                        onPressed: () => _run(
                          context,
                          () => ref
                              .read(eventParticipantServiceProvider)
                              .addStudents(event.id, [item.studentId]),
                        ),
                        child: Text(tr('إعادة')),
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _ExtendDialog extends StatefulWidget {
  const _ExtendDialog({required this.initial});

  final int initial;

  @override
  State<_ExtendDialog> createState() => _ExtendDialogState();
}

class _ExtendDialogState extends State<_ExtendDialog> {
  late int _hours = widget.initial;

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('تمديد المهلة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('تبدأ المهلة الجديدة من الآن.')),
          const SizedBox(height: ClaySpacing.md),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              for (final hours in {...EventService.holdPresets, widget.initial})
                ClayChip(
                  label: eventHoldText(hours),
                  selected: _hours == hours,
                  onTap: () => setState(() => _hours = hours),
                ),
            ],
          ),
        ],
      ),
      actions: [
        ClayButton(
          label: tr('تمديد'),
          onPressed: () => Navigator.of(context).pop(_hours),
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

class _FeeDialog extends StatefulWidget {
  const _FeeDialog({required this.item});

  final EventParticipantItem item;

  @override
  State<_FeeDialog> createState() => _FeeDialogState();
}

class _FeeDialogState extends State<_FeeDialog> {
  late final _amount = TextEditingController(text: '${widget.item.feeDue}');
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final value = Num.tryParse(_amount.text);
    if (value == null || value < 0) {
      setState(() => _error = tr('اكتب المبلغ بالأرقام'));
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('حقوق {0}', [widget.item.studentName]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.item.paid > 0
                ? tr('دفع {0}؛ لا تقل الحقوق عنه.', [
                    Money.format(widget.item.paid),
                  ])
                : tr('0 للإعفاء الكامل.'),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _amount,
            label: tr('الحقوق'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: _error,
            suffix: Text(tr('دج')),
            autofocus: true,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        ClayButton(label: tr('حفظ'), onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// حوار دفع حقوق فعالية: المبلغ المقترح هو الباقي، ثم زر «طباعة الوصل».
Future<void> recordEventPayment(
  BuildContext context,
  WidgetRef ref, {
  required SchoolEventRow event,
  required EventParticipantItem item,
  required bool confirm,
}) async {
  final receipt = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PaymentDialog(event: event, item: item, confirm: confirm),
  );
  if (receipt == null || !context.mounted) return;
  final durable =
      Navigator.maybeOf(context, rootNavigator: true)?.overlay?.context ??
      context;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(tr('سُجّلت الدفعة (وصل {0})', [receipt])),
        duration: const Duration(seconds: 12),
        showCloseIcon: true,
        action: SnackBarAction(
          label: tr('طباعة الوصل'),
          onPressed: () => unawaited(showEventReceipt(durable, receipt)),
        ),
      ),
    );
}

class _PaymentDialog extends ConsumerStatefulWidget {
  const _PaymentDialog({
    required this.event,
    required this.item,
    required this.confirm,
  });

  final SchoolEventRow event;
  final EventParticipantItem item;
  final bool confirm;

  @override
  ConsumerState<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<_PaymentDialog> {
  late final _amount = TextEditingController(text: '${widget.item.remaining}');
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final amount = Num.tryParse(_amount.text);
    if (amount == null) {
      setState(() => _error = tr('اكتب المبلغ بالأرقام'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final receipt = await ref
          .read(eventParticipantServiceProvider)
          .recordPayment(
            widget.item.id,
            amount,
            note: _note.text,
            confirm: widget.confirm,
          );
      if (mounted) Navigator.of(context).pop(receipt);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = tr(e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('دفع حقوق «{0}»', [widget.event.title]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('{0}: دفع {1} من {2}', [
              widget.item.studentName,
              Money.format(widget.item.paid),
              Money.format(widget.item.feeDue),
            ]),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            key: const ValueKey('event-pay-amount'),
            controller: _amount,
            label: tr('المبلغ'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: _error,
            suffix: Text(tr('دج')),
            autofocus: true,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _note,
            label: tr('ملاحظة (اختياري)'),
            maxLength: 200,
          ),
        ],
      ),
      actions: [
        ClayButton(
          key: const ValueKey('event-pay-save'),
          label: tr('تسجيل الدفع'),
          loading: _busy,
          onPressed: _save,
        ),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// الدفعات

final _eventPaymentsProvider = StreamProvider.autoDispose
    .family<List<({EventPaymentRow payment, String studentName})>, String>(
      (ref, id) => ref.watch(eventParticipantServiceProvider).watchPayments(id),
    );

class _PaymentsTab extends ConsumerWidget {
  const _PaymentsTab({required this.event});

  final SchoolEventRow event;

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    EventPaymentRow payment,
    String studentName,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الدفعة'),
      message: tr('حذف دفعة {0} ({1}، وصل {2})؟ يبقى رقم الوصل محجوزاً.', [
        studentName,
        Money.format(payment.amount),
        payment.receiptNumber,
      ]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok && context.mounted) {
      await _run(
        context,
        () =>
            ref.read(eventParticipantServiceProvider).deletePayment(payment.id),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canDelete = ref.can(PermissionModule.events, PermissionAction.delete);
    final payments = ref.watch(_eventPaymentsProvider(event.id));
    return payments.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة الدفعات'),
        onRetry: () => ref.invalidate(_eventPaymentsProvider(event.id)),
      ),
      data: (items) {
        if (items.isEmpty) {
          return ClayEmptyView(
            title: tr('لا دفعات بعد'),
            message: tr('سجّل الدفع من قائمة المشاركين'),
          );
        }
        final total = items.fold<int>(0, (sum, x) => sum + x.payment.amount);
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            Text(
              tr('{0} دفعة بمجموع {1}', [items.length, Money.format(total)]),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: ClaySpacing.sm),
            for (final (:payment, :studentName) in items)
              ClayListTile(
                key: ValueKey('event-payment-${payment.receiptNumber}'),
                title: '$studentName · ${Money.format(payment.amount)}',
                subtitle: [
                  payment.receiptNumber,
                  paymentDateText(payment.paidAt),
                  if (payment.note.isNotEmpty) payment.note,
                ].join(' · '),
                leading: const ClayIcon(ClayIcons.receipt),
                trailing: [
                  IconButton(
                    tooltip: tr('طباعة الوصل'),
                    icon: const ClayIcon(ClayIcons.print),
                    onPressed: () =>
                        showEventReceipt(context, payment.receiptNumber),
                  ),
                  if (canDelete)
                    IconButton(
                      tooltip: tr('حذف الدفعة'),
                      icon: const ClayIcon(ClayIcons.delete),
                      onPressed: () =>
                          _delete(context, ref, payment, studentName),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// المصاريف

class _ExpensesTab extends ConsumerWidget {
  const _ExpensesTab({required this.event});

  final SchoolEventRow event;

  Future<void> _edit(BuildContext context, {EventExpenseRow? expense}) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ExpenseDialog(event: event, expense: expense),
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    EventExpenseRow expense,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف المصروف'),
      message: tr('حذف «{0}» ({1})؟', [
        expense.note,
        Money.format(expense.amount),
      ]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok && context.mounted) {
      await _run(
        context,
        () => ref.read(eventExpenseServiceProvider).remove(expense.id),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.events, PermissionAction.add);
    final canEdit = ref.can(PermissionModule.events, PermissionAction.edit);
    final canDelete = ref.can(PermissionModule.events, PermissionAction.delete);
    final expenses = ref.watch(eventExpensesProvider(event.id));
    return expenses.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة المصاريف'),
        onRetry: () => ref.invalidate(eventExpensesProvider(event.id)),
      ),
      data: (items) {
        final total = items.fold<int>(0, (sum, x) => sum + x.amount);
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            if (canAdd) ...[
              ClayButton(
                key: const ValueKey('event-add-expense'),
                label: tr('إضافة مصروف'),
                icon: ClayIcons.add,
                expand: true,
                onPressed: () => _edit(context),
              ),
              const SizedBox(height: ClaySpacing.md),
            ],
            if (items.isEmpty)
              SizedBox(
                height: 200,
                child: ClayEmptyView(
                  title: tr('لا مصاريف بعد'),
                  message: tr('كراء الحافلة، تذاكر الدخول، الوجبات...'),
                ),
              )
            else ...[
              Text(
                tr('مجموع المصاريف {0}', [Money.format(total)]),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: ClaySpacing.sm),
            ],
            for (final expense in items)
              ClayListTile(
                key: ValueKey('event-expense-${expense.id}'),
                title: '${Money.format(expense.amount)} · ${expense.note}',
                subtitle: expense.date,
                subtitleLines: 1,
                leading: const ClayIcon(ClayIcons.expenses),
                onTap: canEdit ? () => _edit(context, expense: expense) : null,
                trailing: [
                  if (canDelete)
                    IconButton(
                      tooltip: tr('حذف المصروف'),
                      icon: const ClayIcon(ClayIcons.delete),
                      onPressed: () => _delete(context, ref, expense),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _ExpenseDialog extends ConsumerStatefulWidget {
  const _ExpenseDialog({required this.event, this.expense});

  final SchoolEventRow event;
  final EventExpenseRow? expense;

  @override
  ConsumerState<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends ConsumerState<_ExpenseDialog> {
  late final _amount = TextEditingController(
    text: widget.expense == null ? '' : '${widget.expense!.amount}',
  );
  late final _note = TextEditingController(text: widget.expense?.note);
  late String _date =
      widget.expense?.date ?? DateKey.of(ref.read(eventClockProvider)());
  bool _busy = false;
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final amount = Num.tryParse(_amount.text) ?? 0;
    setState(() {
      _busy = true;
      _errors = const {};
    });
    try {
      final service = ref.read(eventExpenseServiceProvider);
      final expense = widget.expense;
      if (expense == null) {
        await service.add(
          eventId: widget.event.id,
          amount: amount,
          date: _date,
          note: _note.text,
        );
      } else {
        await service.update(
          expense.id,
          amount: amount,
          date: _date,
          note: _note.text,
        );
      }
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) {
        setState(
          () => _errors = {
            for (final entry in e.errors.entries) entry.key: tr(entry.value),
          },
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: widget.expense == null ? tr('مصروف جديد') : tr('تعديل المصروف'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayTextField(
            key: const ValueKey('event-expense-amount'),
            controller: _amount,
            label: tr('المبلغ'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: _errors[EventExpenseService.fieldAmount],
            suffix: Text(tr('دج')),
            autofocus: true,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            key: const ValueKey('event-expense-note'),
            controller: _note,
            label: tr('الملاحظة'),
            hint: tr('مثال: كراء الحافلة، تذاكر الدخول، وجبات'),
            error: _errors[EventExpenseService.fieldNote],
            maxLength: EventExpenseService.maxNote,
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: tr('التاريخ: {0}', [_date]),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy
                ? null
                : () async {
                    final picked = await showClayDatePicker(
                      context,
                      title: tr('تاريخ المصروف'),
                      initial: DateTime.tryParse(_date),
                    );
                    if (picked != null && mounted) {
                      setState(() => _date = DateKey.of(picked));
                    }
                  },
          ),
          if (_errors[EventExpenseService.fieldDate] != null)
            Text(
              _errors[EventExpenseService.fieldDate]!,
              style: TextStyle(color: context.palette.status.danger),
            ),
        ],
      ),
      actions: [
        ClayButton(
          key: const ValueKey('event-expense-save'),
          label: tr('حفظ'),
          loading: _busy,
          onPressed: _save,
        ),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
