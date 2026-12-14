import 'dart:math';

import '../data/local/app_database.dart';

/// حالة الفعالية كما يضعها المدير.
enum SchoolEventStatus {
  open('open', 'مفتوحة'),
  closed('closed', 'مغلقة التسجيل'),
  finished('finished', 'منتهية'),
  cancelled('cancelled', 'ملغاة');

  const SchoolEventStatus(this.code, this.label);

  final String code;
  final String label;

  static SchoolEventStatus fromCode(String code) => values.firstWhere(
    (s) => s.code == code,
    orElse: () => SchoolEventStatus.open,
  );
}

/// حالة المشارك **الفعلية** (لا المخزَّنة وحدها): انظر [EventParticipantState.effective].
enum EventParticipantState {
  pending('pending', 'مسجّل مؤقتاً'),
  confirmed('confirmed', 'مؤكد'),
  cancelled('cancelled', 'ملغى'),
  expired('expired', 'انتهت مهلته');

  const EventParticipantState(this.code, this.label);

  final String code;
  final String label;

  static EventParticipantState fromCode(String code) => values.firstWhere(
    (s) => s.code == code,
    orElse: () => EventParticipantState.cancelled,
  );

  /// الحالة الفعلية: أي دفعة تجعل المشارك مؤكداً دائماً (ولو كُتب منتهياً قبل وصول دفعة سُجّلت دون
  /// إنترنت)، والتسجيل المؤقت الذي فاتت مهلته منتهٍ ولو لم يكنسه جهاز الإدارة بعد.
  static EventParticipantState effective({
    required String status,
    required int? expiresAt,
    required int paid,
    required int nowMs,
  }) {
    if (paid > 0) return EventParticipantState.confirmed;
    final stored = fromCode(status);
    if (stored == EventParticipantState.pending &&
        (expiresAt == null || expiresAt <= nowMs)) {
      return EventParticipantState.expired;
    }
    return stored;
  }

  /// يشغل مكاناً في الفعالية (مؤكد أو مؤقت سارٍ).
  bool get active =>
      this == EventParticipantState.confirmed ||
      this == EventParticipantState.pending;
}

/// مشارك في فعالية مع ما يلزم لعرضه.
class EventParticipantItem {
  const EventParticipantItem({
    required this.row,
    required this.studentName,
    required this.parentPhone,
    required this.paid,
    required this.state,
    this.levelName,
  });

  final EventParticipantRow row;
  final String studentName;
  final String parentPhone;
  final String? levelName;

  /// مجموع دفعاته.
  final int paid;

  /// الحالة الفعلية.
  final EventParticipantState state;

  String get id => row.id;
  String get studentId => row.studentId;
  int get feeDue => row.feeDue;

  /// ما بقي عليه من الحقوق.
  int get remaining => max(0, row.feeDue - paid);

  /// الوقت الباقي من مهلة الدفع؛ `null` لغير المؤقت.
  Duration? timeLeft(int nowMs) {
    if (state != EventParticipantState.pending) return null;
    final end = row.expiresAt;
    if (end == null) return null;
    return Duration(milliseconds: max(0, end - nowMs));
  }
}

/// فعالية في القائمة مع أرقامها.
class EventListItem {
  const EventListItem({
    required this.event,
    required this.confirmed,
    required this.pending,
    required this.collected,
    required this.expected,
    required this.expenses,
  });

  final SchoolEventRow event;

  /// المؤكدون فعلياً.
  final int confirmed;

  /// المؤقتون الساريون.
  final int pending;

  /// المحصَّل من الحقوق.
  final int collected;

  /// المتوقع: المحصَّل + ما بقي على المؤكدين والمؤقتين.
  final int expected;

  /// مجموع المصاريف.
  final int expenses;

  /// الفائدة الآن: المحصَّل − المصاريف.
  int get profit => collected - expenses;

  SchoolEventStatus get status => SchoolEventStatus.fromCode(event.status);
}

/// ملخص فعالية: عداداتها ومالها وفائدتها.
class EventSummary {
  const EventSummary({
    required this.event,
    required this.confirmed,
    required this.pendingActive,
    required this.expired,
    required this.cancelled,
    required this.collected,
    required this.outstanding,
    required this.pendingDue,
    required this.expenses,
    required this.paidFully,
    required this.paidPartly,
    required this.unpaid,
  });

  /// يحسب الملخص من المشاركين ومجموع المصاريف.
  factory EventSummary.of(
    SchoolEventRow event,
    List<EventParticipantItem> items,
    int expenses,
  ) {
    var confirmed = 0;
    var pending = 0;
    var expired = 0;
    var cancelled = 0;
    var collected = 0;
    var outstanding = 0;
    var pendingDue = 0;
    var full = 0;
    var partly = 0;
    var unpaid = 0;
    for (final item in items) {
      collected += item.paid;
      switch (item.state) {
        case EventParticipantState.confirmed:
          confirmed++;
          outstanding += item.remaining;
        case EventParticipantState.pending:
          pending++;
          pendingDue += item.remaining;
        case EventParticipantState.expired:
          expired++;
        case EventParticipantState.cancelled:
          cancelled++;
      }
      if (!item.state.active) continue;
      if (item.paid == 0 && item.feeDue > 0) {
        unpaid++;
      } else if (item.paid < item.feeDue) {
        partly++;
      } else {
        full++;
      }
    }
    return EventSummary(
      event: event,
      confirmed: confirmed,
      pendingActive: pending,
      expired: expired,
      cancelled: cancelled,
      collected: collected,
      outstanding: outstanding,
      pendingDue: pendingDue,
      expenses: expenses,
      paidFully: full,
      paidPartly: partly,
      unpaid: unpaid,
    );
  }

  final SchoolEventRow event;
  final int confirmed;
  final int pendingActive;
  final int expired;
  final int cancelled;

  /// مجموع الدفعات.
  final int collected;

  /// ما بقي على المؤكدين.
  final int outstanding;

  /// ما على المؤقتين الساريين.
  final int pendingDue;

  /// مجموع المصاريف.
  final int expenses;

  /// المشاركون الشاغلون لمكان: دفعوا كاملاً / جزءاً / لم يدفعوا شيئاً.
  final int paidFully;
  final int paidPartly;
  final int unpaid;

  int get fee => event.fee;

  /// الأماكن الباقية؛ `null` بلا حد.
  int? get seatsLeft {
    final capacity = event.capacity;
    if (capacity == null) return null;
    return max(0, capacity - confirmed - pendingActive);
  }

  /// المتوقع: المحصَّل + ما بقي على المؤكدين والمؤقتين.
  int get expectedTotal => collected + outstanding + pendingDue;

  /// الفائدة الآن.
  int get profitNow => collected - expenses;

  /// الفائدة المتوقعة إن دفع الجميع.
  int get profitExpected => expectedTotal - expenses;
}

/// ما يلزم لوصل دفعة من حقوق فعالية.
class EventPaymentReceipt {
  const EventPaymentReceipt({
    required this.payment,
    required this.studentName,
    required this.eventTitle,
    required this.eventDate,
    required this.remainingAfter,
  });

  final EventPaymentRow payment;
  final String studentName;
  final String eventTitle;
  final String eventDate;

  /// ما بقي على المشارك بعد هذه الدفعة (ودفعاته السابقة).
  final int remainingAfter;
}

/// حالة ابن في فعالية كما يراها وليّه.
class ParentEventChild {
  const ParentEventChild({
    required this.row,
    required this.paid,
    required this.state,
  });

  final EventParticipantRow row;
  final int paid;

  /// الحالة الفعلية الآن.
  final EventParticipantState state;

  int get feeDue => row.feeDue;
  int get remaining => max(0, row.feeDue - paid);
}

/// فعالية في تطبيق الوليّ مع حالة كل ابن له فيها تسجيل.
class ParentEventItem {
  const ParentEventItem({required this.event, required this.children});

  final SchoolEventRow event;

  /// معرّف الابن ← حالته؛ الابن غير المسجّل غائب.
  final Map<String, ParentEventChild> children;

  SchoolEventStatus get status => SchoolEventStatus.fromCode(event.status);
}
