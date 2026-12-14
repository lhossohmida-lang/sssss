import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// ساعة الفعاليات (تُستبدل في الاختبارات لتثبيت العدّ التنازلي وانتهاء المهل).
final Provider<DateTime Function()> eventClockProvider =
    Provider<DateTime Function()>((_) => DateTime.now);

final Provider<EventService> eventServiceProvider = Provider<EventService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return EventService(
    runtime.db,
    runtime.writer,
    clock: ref.watch(eventClockProvider),
  );
});

final Provider<EventParticipantService> eventParticipantServiceProvider =
    Provider<EventParticipantService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EventParticipantService(
        runtime.db,
        runtime.writer,
        clock: ref.watch(eventClockProvider),
      );
    });

final Provider<EventExpenseService> eventExpenseServiceProvider =
    Provider<EventExpenseService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EventExpenseService(runtime.db, runtime.writer);
    });

final Provider<EventExpiryService> eventExpiryServiceProvider =
    Provider<EventExpiryService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EventExpiryService(runtime.db, runtime.writer);
    });

/// كل الفعاليات بأرقامها (الأحدث أولاً).
final eventsListProvider = StreamProvider.autoDispose<List<EventListItem>>(
  (ref) => ref.watch(eventServiceProvider).watchAll(),
);

final eventProvider = StreamProvider.autoDispose
    .family<SchoolEventRow?, String>(
      (ref, id) => ref.watch(eventServiceProvider).watchEvent(id),
    );

final eventParticipantsProvider = StreamProvider.autoDispose
    .family<List<EventParticipantItem>, String>(
      (ref, id) =>
          ref.watch(eventParticipantServiceProvider).watchParticipants(id),
    );

final eventSummaryProvider = StreamProvider.autoDispose
    .family<EventSummary?, String>(
      (ref, id) => ref.watch(eventParticipantServiceProvider).watchSummary(id),
    );

final eventExpensesProvider = StreamProvider.autoDispose
    .family<List<EventExpenseRow>, String>(
      (ref, id) => ref.watch(eventExpenseServiceProvider).watch(id),
    );

/// الحالة الفعلية لمشارك الآن: المؤقت الذي فاتت مهلته يُعرض منتهياً ولو لم يُكنس بعد.
EventParticipantState eventStateAt(EventParticipantItem item, int nowMs) =>
    EventParticipantState.effective(
      status: item.state.code,
      expiresAt: item.row.expiresAt,
      paid: item.paid,
      nowMs: nowMs,
    );

/// «5 س 12 د» أو «12 د» أو «أقل من دقيقة» لما بقي من مهلة.
String eventTimeLeftText(Duration left) {
  if (left.inMinutes < 1) return tr('أقل من دقيقة');
  final days = left.inDays;
  final hours = left.inHours % 24;
  final minutes = left.inMinutes % 60;
  if (days > 0) return tr('{0} ي {1} س', [days, hours]);
  if (left.inHours > 0) return tr('{0} س {1} د', [left.inHours, minutes]);
  return tr('{0} د', [minutes]);
}

/// «48 ساعة» أو «3 أيام» لمدة مهلة بالساعات.
String eventHoldText(int hours) {
  if (hours % 24 != 0) return tr('{0} ساعة', [hours]);
  final days = hours ~/ 24;
  if (days == 1) return tr('24 ساعة');
  if (days == 2) return tr('48 ساعة');
  return tr('{0} أيام', [days]);
}

/// تاريخ الفعالية ووقتها ومكانها في سطر واحد.
String eventWhenText(SchoolEventRow event) {
  final parts = <String>[
    event.endDate == null
        ? event.startDate
        : tr('من {0} إلى {1}', [event.startDate, event.endDate]),
    if (event.startMinutes != null) _clockText(event.startMinutes!),
    if (event.location.isNotEmpty) event.location,
  ];
  return parts.join(' · ');
}

String _clockText(int minutes) {
  final h = (minutes ~/ 60).toString().padLeft(2, '0');
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '$h:$m';
}
