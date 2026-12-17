import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// ساعة صفحة الفعاليات (تُستبدل في الاختبارات).
final Provider<DateTime Function()> parentEventClockProvider =
    Provider<DateTime Function()>((_) => DateTime.now);

final Provider<EventService> parentEventServiceProvider =
    Provider<EventService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EventService(
        runtime.db,
        runtime.writer,
        clock: ref.watch(parentEventClockProvider),
      );
    });

/// تسجيل الوليّ ابنه مؤقتاً عبر خادم المدرسة (يُستبدل في الاختبارات بمصدر وهمي).
final Provider<EventHoldService> eventHoldServiceProvider =
    Provider<EventHoldService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EventHoldService.remote(
        url: runtime.config.supabaseUrl,
        apiKey: runtime.config.supabaseAnonKey,
        accessToken: () => runtime.accessToken,
        onChanged: () async {
          await runtime.sync?.syncNow();
        },
      );
    });

/// الفعاليات المنشورة وما لأبناء الوليّ فيها.
final parentEventsProvider = StreamProvider.autoDispose<List<ParentEventItem>>((
  ref,
) {
  final children = ref.watch(childrenProvider).value ?? const [];
  return ref.watch(parentEventServiceProvider).watchForParent([
    for (final child in children) child.id,
  ]);
});

/// عدد الفعاليات المفتوحة للتسجيل (شارة زر «الفعاليات» في الرئيسية).
final openEventsCountProvider = Provider.autoDispose<int>((ref) {
  final events = ref.watch(parentEventsProvider).value ?? const [];
  return events
      .where((e) => e.event.published && e.status == SchoolEventStatus.open)
      .length;
});

/// الأماكن الباقية من الخادم لفعاليات ذات سعة؛ `null` دون اتصال.
final _seatsProvider = FutureProvider.autoDispose
    .family<Map<String, int>?, String>((ref, ids) {
      if (ids.isEmpty) return const {};
      return ref.read(eventHoldServiceProvider).seatsLeft(ids.split(','));
    });

/// «الفعاليات»: رحلات المدرسة وحفلاتها، ولكل ابن حالته وزر التسجيل المؤقت.
class ParentEventsScreen extends ConsumerStatefulWidget {
  const ParentEventsScreen({super.key});

  @override
  ConsumerState<ParentEventsScreen> createState() => _ParentEventsScreenState();
}

class _ParentEventsScreenState extends ConsumerState<ParentEventsScreen> {
  Timer? _tick;

  /// الطلبات الجارية: «فعالية/ابن».
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    // العدّ التنازلي يُحسب من الساعة كل دقيقة.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _register(SchoolEventRow event, StudentRow child) async {
    final name = child.firstName;
    final ok = await showClayConfirm(
      context,
      title: tr('تسجيل مؤقت'),
      message: tr(
        'سيُحجز مكان {0} في «{1}» لمدة {2}. ادفع حقوق الفعالية ({3}) في المدرسة خلال هذه المدة، وإلا يُحذف اسمه من المجموعة تلقائياً.',
        [
          name,
          event.title,
          _holdText(event.holdHours),
          Money.format(event.fee),
        ],
      ),
      confirmLabel: tr('تسجيل مؤقت'),
    );
    if (!ok || !mounted) return;
    await _run(
      event,
      child,
      () => ref.read(eventHoldServiceProvider).register(event.id, child.id),
    );
  }

  Future<void> _cancel(SchoolEventRow event, StudentRow child) async {
    final ok = await showClayConfirm(
      context,
      title: tr('إلغاء التسجيل'),
      message: tr('إلغاء تسجيل {0} المؤقت في «{1}»؟', [
        child.firstName,
        event.title,
      ]),
      confirmLabel: tr('إلغاء التسجيل'),
      danger: true,
    );
    if (!ok || !mounted) return;
    await _run(
      event,
      child,
      () => ref.read(eventHoldServiceProvider).cancel(event.id, child.id),
    );
  }

  Future<void> _run(
    SchoolEventRow event,
    StudentRow child,
    Future<EventHoldResult> Function() action,
  ) async {
    final key = '${event.id}/${child.id}';
    setState(() => _busy.add(key));
    try {
      final result = await action();
      if (mounted) _say(tr(result.message));
      ref.invalidate(_seatsProvider);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final events = ref.watch(parentEventsProvider);
    final children = ref.watch(childrenProvider).value ?? const [];
    final now = ref.watch(parentEventClockProvider)().millisecondsSinceEpoch;
    return Scaffold(
      appBar: ClayAppBar(title: tr('الفعاليات'), showBack: true),
      body: events.when(
        loading: () => const ClaySkeletonList(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة الفعاليات'),
          onRetry: () => ref.invalidate(parentEventsProvider),
        ),
        data: (items) {
          if (items.isEmpty) {
            return ClayEmptyView(
              title: tr('لا فعاليات الآن'),
              message: tr('تظهر هنا رحلات المدرسة وحفلاتها حين تنشرها'),
              icon: Icons.celebration_outlined,
            );
          }
          final withCapacity = [
            for (final item in items)
              if (item.event.capacity != null &&
                  item.status == SchoolEventStatus.open)
                item.event.id,
          ];
          final seats =
              ref.watch(_seatsProvider(withCapacity.join(','))).value ??
              const <String, int>{};
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              for (final item in items)
                _EventCard(
                  item: item,
                  children: children,
                  seatsLeft: seats[item.event.id],
                  nowMs: now,
                  busy: _busy,
                  onRegister: (child) => _register(item.event, child),
                  onCancel: (child) => _cancel(item.event, child),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.item,
    required this.children,
    required this.seatsLeft,
    required this.nowMs,
    required this.busy,
    required this.onRegister,
    required this.onCancel,
  });

  final ParentEventItem item;
  final List<StudentRow> children;
  final int? seatsLeft;
  final int nowMs;
  final Set<String> busy;
  final ValueChanged<StudentRow> onRegister;
  final ValueChanged<StudentRow> onCancel;

  /// يقبل التسجيل الآن: منشورة مفتوحة لم يفت آخر يوم للتسجيل ولا يومها.
  bool _registrationOpen() {
    final event = item.event;
    if (!event.published || item.status != SchoolEventStatus.open) {
      return false;
    }
    final today = DateKey.of(DateTime.fromMillisecondsSinceEpoch(nowMs));
    final last = event.registrationDeadline ?? event.startDate;
    return today.compareTo(last) <= 0;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final event = item.event;
    final image = event.image;
    final levels = EventService.levelIdsOf(event);
    final open = _registrationOpen();
    // الأبناء المعنيون: من له تسجيل، أو من يطابق مستواه (أو كل الأبناء بلا شرط مستوى).
    final concerned = [
      for (final child in children)
        if (item.children.containsKey(child.id) ||
            levels.isEmpty ||
            levels.contains(child.levelId))
          child,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayCard(
        key: ValueKey('parent-event-${event.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (image != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(ClayRadius.md),
                child: Image(
                  image: encodedImage(image) ?? MemoryImage(Uint8List(0)),
                  height: 150,
                  fit: BoxFit.cover,
                  semanticLabel: event.title,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              const SizedBox(height: ClaySpacing.sm),
            ],
            Text(event.title, style: text.titleMedium),
            Text(
              _whenText(event),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: ClaySpacing.xs),
            Wrap(
              spacing: ClaySpacing.xs,
              runSpacing: ClaySpacing.xs,
              children: [
                ClayBadge(
                  label: event.fee == 0
                      ? tr('مجانية')
                      : tr('الحقوق {0}', [Money.format(event.fee)]),
                  tone: ClayTone.info,
                ),
                if (seatsLeft != null)
                  ClayBadge(
                    label: seatsLeft == 0
                        ? tr('اكتملت الأماكن')
                        : tr('الأماكن الباقية {0}', [seatsLeft]),
                    tone: seatsLeft == 0 ? ClayTone.danger : ClayTone.success,
                  ),
                if (item.status != SchoolEventStatus.open)
                  ClayBadge(
                    label: tr(item.status.label),
                    tone: item.status == SchoolEventStatus.cancelled
                        ? ClayTone.danger
                        : ClayTone.neutral,
                  ),
              ],
            ),
            if (event.registrationDeadline != null) ...[
              const SizedBox(height: ClaySpacing.xs),
              Text(
                tr('آخر يوم للتسجيل {0}', [event.registrationDeadline]),
                style: text.bodySmall,
              ),
            ],
            if (event.description.isNotEmpty) ...[
              const SizedBox(height: ClaySpacing.sm),
              Text(event.description, style: text.bodyMedium),
            ],
            if (concerned.isNotEmpty) const Divider(height: ClaySpacing.lg),
            for (final child in concerned)
              _ChildLine(
                event: event,
                child: child,
                status: item.children[child.id],
                nowMs: nowMs,
                canRegister: open,
                busy: busy.contains('${event.id}/${child.id}'),
                onRegister: () => onRegister(child),
                onCancel: () => onCancel(child),
              ),
          ],
        ),
      ),
    );
  }
}

/// سطر ابن في فعالية: حالته وزر التسجيل أو الإلغاء.
class _ChildLine extends StatelessWidget {
  const _ChildLine({
    required this.event,
    required this.child,
    required this.status,
    required this.nowMs,
    required this.canRegister,
    required this.busy,
    required this.onRegister,
    required this.onCancel,
  });

  final SchoolEventRow event;
  final StudentRow child;
  final ParentEventChild? status;
  final int nowMs;
  final bool canRegister;
  final bool busy;
  final VoidCallback onRegister;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final current = status;
    final state = current == null
        ? null
        : EventParticipantState.effective(
            status: current.row.status,
            expiresAt: current.row.expiresAt,
            paid: current.paid,
            nowMs: nowMs,
          );
    final String line;
    Color? color;
    Widget? action;
    switch (state) {
      case EventParticipantState.pending:
        final end = current!.row.expiresAt ?? nowMs;
        line = tr('مسجّل مؤقتاً — ادفع {0} في المدرسة قبل {1} (يبقى {2})', [
          Money.format(current.remaining),
          paymentDateText(end),
          _leftText(Duration(milliseconds: end - nowMs)),
        ]);
        color = p.status.warning;
        if (current.paid == 0) {
          action = ClayButton(
            key: ValueKey('cancel-${event.id}-${child.id}'),
            label: tr('إلغاء'),
            kind: ClayButtonKind.secondary,
            loading: busy,
            onPressed: onCancel,
          );
        }
      case EventParticipantState.confirmed:
        line = tr('مؤكد — دُفع {0} من {1}', [
          Money.format(current!.paid),
          Money.format(current.feeDue),
        ]);
        color = p.status.success;
      case EventParticipantState.expired:
        line = tr('انتهت المهلة فحُذف التسجيل');
        color = p.status.danger;
      case EventParticipantState.cancelled:
        line = tr('أُلغي التسجيل');
        color = p.textMuted;
      case null:
        line = tr('غير مسجّل');
    }
    final registerable =
        canRegister &&
        (state == null ||
            state == EventParticipantState.expired ||
            state == EventParticipantState.cancelled);
    if (registerable) {
      action = ClayButton(
        key: ValueKey('register-${event.id}-${child.id}'),
        label: tr('تسجيل مؤقت'),
        loading: busy,
        onPressed: onRegister,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${child.firstName} ${child.lastName}',
                  style: text.titleSmall,
                ),
                Text(line, style: text.bodySmall!.copyWith(color: color)),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: ClaySpacing.sm),
            action,
          ],
        ],
      ),
    );
  }
}

String _whenText(SchoolEventRow event) {
  final parts = <String>[
    event.endDate == null
        ? event.startDate
        : tr('من {0} إلى {1}', [event.startDate, event.endDate]),
    if (event.startMinutes != null)
      '${(event.startMinutes! ~/ 60).toString().padLeft(2, '0')}:'
          '${(event.startMinutes! % 60).toString().padLeft(2, '0')}',
    if (event.location.isNotEmpty) event.location,
  ];
  return parts.join(' · ');
}

/// «48 ساعة» أو «3 أيام».
String _holdText(int hours) {
  if (hours % 24 != 0 || hours <= 48) return tr('{0} ساعة', [hours]);
  return tr('{0} أيام', [hours ~/ 24]);
}

/// «5 س 12 د» لما بقي من مهلة.
String _leftText(Duration left) {
  if (left.inMinutes < 1) return tr('أقل من دقيقة');
  if (left.inDays > 0) {
    return tr('{0} ي {1} س', [left.inDays, left.inHours % 24]);
  }
  if (left.inHours > 0) {
    return tr('{0} س {1} د', [left.inHours, left.inMinutes % 60]);
  }
  return tr('{0} د', [left.inMinutes]);
}
