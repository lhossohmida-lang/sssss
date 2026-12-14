import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'date_key.dart';
import 'event_models.dart';

/// المشاركون بمدفوع كل منهم (`paid`)؛ يُلحق به شرط `WHERE`. الحالة الفعلية تُحسب منه بـ`EventParticipantState.effective`.
const String eventParticipantStatesSql = '''
SELECT p.*,
  COALESCE((SELECT SUM(y.amount) FROM event_payments y
             WHERE y.participant_id = p.id AND y.deleted_at IS NULL), 0) AS paid
FROM event_participants p
''';

/// فعاليات المدرسة (NEXT_PLAN §2.4): الإنشاء والتعديل والحالة والقائمة بأرقامها.
class EventService {
  EventService(this.db, this.writer, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final DateTime Function() _clock;

  static const String fieldTitle = 'title';
  static const String fieldDate = 'date';
  static const String fieldFee = 'fee';
  static const String fieldCapacity = 'capacity';
  static const String fieldHold = 'hold';
  static const String fieldDeadline = 'deadline';
  static const String fieldEvent = 'event';

  static const int maxTitle = 120;
  static const int minHoldHours = 1;
  static const int maxHoldHours = 720;

  /// اختيارات المهلة الجاهزة في النموذج (بالساعات).
  static const List<int> holdPresets = [12, 24, 48, 72, 168];

  int get _nowMs => _clock().millisecondsSinceEpoch;

  /// كل الفعاليات (الأحدث تاريخاً أولاً) بعداداتها ومالها.
  Stream<List<EventListItem>> watchAll({bool includeFinished = true}) {
    final now = _nowMs;
    return db
        .customSelect(
          '''
WITH part AS (
  SELECT p.event_id, p.fee_due, p.status, p.expires_at,
    COALESCE((SELECT SUM(y.amount) FROM event_payments y
               WHERE y.participant_id = p.id AND y.deleted_at IS NULL), 0) AS paid
  FROM event_participants p WHERE p.deleted_at IS NULL
), state AS (
  SELECT event_id, fee_due, paid,
    CASE WHEN paid > 0 THEN 'confirmed'
         WHEN status = 'pending' AND COALESCE(expires_at, 0) <= ?1 THEN 'expired'
         ELSE status END AS state
  FROM part
)
SELECT e.*,
  (SELECT COUNT(*) FROM state s WHERE s.event_id = e.id AND s.state = 'confirmed') AS n_confirmed,
  (SELECT COUNT(*) FROM state s WHERE s.event_id = e.id AND s.state = 'pending') AS n_pending,
  (SELECT COALESCE(SUM(y.amount), 0) FROM event_payments y
    WHERE y.event_id = e.id AND y.deleted_at IS NULL) AS collected,
  (SELECT COALESCE(SUM(MAX(s.fee_due - s.paid, 0)), 0) FROM state s
    WHERE s.event_id = e.id AND s.state IN ('confirmed', 'pending')) AS owed,
  (SELECT COALESCE(SUM(x.amount), 0) FROM event_expenses x
    WHERE x.event_id = e.id AND x.deleted_at IS NULL) AS spent
FROM school_events e
WHERE e.deleted_at IS NULL ${includeFinished ? '' : "AND e.status IN ('open', 'closed')"}
ORDER BY e.start_date DESC, e.created_at DESC, e.id
''',
          variables: [Variable<int>(now)],
          readsFrom: {
            db.schoolEvents,
            db.eventParticipants,
            db.eventPayments,
            db.eventExpenses,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              EventListItem(
                event: db.schoolEvents.map(row.data),
                confirmed: row.read<int>('n_confirmed'),
                pending: row.read<int>('n_pending'),
                collected: row.read<int>('collected'),
                expected: row.read<int>('collected') + row.read<int>('owed'),
                expenses: row.read<int>('spent'),
              ),
          ],
        );
  }

  /// الفعاليات كما يراها وليّ [studentIds]: المنشورة المفتوحة أو المغلقة التسجيل، وكل فعالية لابنٍ فيها
  /// تسجيل (ولو أُلغيت أو انتهت)، الأقرب تاريخاً أولاً، مع حالة كل ابن الفعلية.
  Stream<List<ParentEventItem>> watchForParent(Iterable<String> studentIds) {
    final ids = studentIds.toSet().toList()..sort();
    final marks = ids.isEmpty ? "''" : List.filled(ids.length, '?').join(', ');
    return db
        .customSelect(
          '$eventParticipantStatesSql'
          'WHERE p.deleted_at IS NULL AND p.student_id IN ($marks)',
          variables: [for (final id in ids) Variable<String>(id)],
          readsFrom: {db.eventParticipants, db.eventPayments, db.schoolEvents},
        )
        .watch()
        .asyncMap((rows) async {
          final now = _nowMs;
          final byEvent = <String, Map<String, ParentEventChild>>{};
          for (final row in rows) {
            final participant = db.eventParticipants.map(row.data);
            final paid = row.read<int>('paid');
            (byEvent[participant.eventId] ??=
                {})[participant.studentId] = ParentEventChild(
              row: participant,
              paid: paid,
              state: EventParticipantState.effective(
                status: participant.status,
                expiresAt: participant.expiresAt,
                paid: paid,
                nowMs: now,
              ),
            );
          }
          final events =
              await (db.select(db.schoolEvents)
                    ..where(
                      (e) =>
                          e.deletedAt.isNull() &
                          ((e.published.equals(true) &
                                  e.status.isIn([
                                    SchoolEventStatus.open.code,
                                    SchoolEventStatus.closed.code,
                                  ])) |
                              e.id.isIn(byEvent.keys)),
                    )
                    ..orderBy([
                      (e) => OrderingTerm.asc(e.startDate),
                      (e) => OrderingTerm.asc(e.title),
                      (e) => OrderingTerm.asc(e.id),
                    ]))
                  .get();
          return [
            for (final event in events)
              ParentEventItem(
                event: event,
                children: byEvent[event.id] ?? const {},
              ),
          ];
        });
  }

  /// فعالية واحدة (المحذوفة `null`).
  Stream<SchoolEventRow?> watchEvent(String id) => (db.select(
    db.schoolEvents,
  )..where((e) => e.id.equals(id) & e.deletedAt.isNull())).watchSingleOrNull();

  Future<SchoolEventRow?> find(String id) => (db.select(
    db.schoolEvents,
  )..where((e) => e.id.equals(id) & e.deletedAt.isNull())).getSingleOrNull();

  /// المستويات المعنية بالفعالية؛ فارغة لكل المستويات.
  static List<String> levelIdsOf(SchoolEventRow event) {
    final raw = event.levelIds;
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return [for (final id in decoded) '$id'];
    } on FormatException {
      return const [];
    }
    return const [];
  }

  /// عدد من يشغلون مكاناً الآن (مؤكدون، مؤقتون ساريون، أو لهم دفعة).
  Future<int> activeCount(String eventId) async {
    final row = await db
        .customSelect(
          '''
SELECT COUNT(*) AS n FROM event_participants p
WHERE p.event_id = ? AND p.deleted_at IS NULL AND (
  p.status = 'confirmed'
  OR (p.status = 'pending' AND COALESCE(p.expires_at, 0) > ?)
  OR EXISTS (SELECT 1 FROM event_payments y
              WHERE y.participant_id = p.id AND y.deleted_at IS NULL))
''',
          variables: [Variable<String>(eventId), Variable<int>(_nowMs)],
          readsFrom: {db.eventParticipants, db.eventPayments},
        )
        .getSingle();
    return row.read<int>('n');
  }

  /// يضيف فعالية أو يعدّل [id] ويعيد معرّفها. تعديل الحقوق لا يغيّر حقوق المشاركين الحاليين.
  Future<String> save({
    String? id,
    required String title,
    String description = '',
    required String startDate,
    String? endDate,
    int? startMinutes,
    String location = '',
    required int fee,
    int? capacity,
    int holdHours = 48,
    String? registrationDeadline,
    List<String>? levelIds,
    bool published = false,
    String? image,
  }) async {
    final name = title.trim();
    final errors = <String, String>{};
    if (name.isEmpty) {
      errors[fieldTitle] = 'أدخل عنوان الفعالية';
    } else if (name.length > maxTitle) {
      errors[fieldTitle] = 'العنوان أطول من $maxTitle حرفاً';
    }
    if (!_validDate(startDate)) {
      errors[fieldDate] = 'اختر تاريخ الفعالية';
    } else if (endDate != null &&
        (!_validDate(endDate) || endDate.compareTo(startDate) < 0)) {
      errors[fieldDate] = 'آخر يوم قبل أول يوم';
    }
    if (startMinutes != null && (startMinutes < 0 || startMinutes >= 1440)) {
      errors[fieldDate] = 'ساعة الانطلاق غير صالحة';
    }
    if (fee < 0) errors[fieldFee] = 'الحقوق لا تكون سالبة';
    if (holdHours < minHoldHours || holdHours > maxHoldHours) {
      errors[fieldHold] = 'مهلة الدفع بين $minHoldHours و$maxHoldHours ساعة';
    }
    if (registrationDeadline != null &&
        (!_validDate(registrationDeadline) ||
            (_validDate(startDate) &&
                registrationDeadline.compareTo(startDate) > 0))) {
      errors[fieldDeadline] = 'آخر يوم للتسجيل بعد يوم الفعالية';
    }
    if (capacity != null) {
      if (capacity < 1) {
        errors[fieldCapacity] = 'عدد الأماكن 1 على الأقل';
      } else if (id != null) {
        final taken = await activeCount(id);
        if (capacity < taken) {
          errors[fieldCapacity] = 'في الفعالية $taken مشاركاً الآن';
        }
      }
    }
    if (errors.isNotEmpty) throw ValidationException(errors);

    final rowId = id ?? writer.newId();
    final existing = id == null ? null : await find(id);
    if (id != null && existing == null) {
      throw ValidationException.field(fieldEvent, 'الفعالية غير موجودة');
    }
    final levels = [
      for (final level in levelIds ?? const <String>[])
        if (level.isNotEmpty) level,
    ];
    await writer.save(
      db.schoolEvents,
      SchoolEventsCompanion.insert(
        id: rowId,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: 0,
        title: name,
        description: Value(description.trim()),
        image: Value(image),
        startDate: startDate,
        endDate: Value(endDate == startDate ? null : endDate),
        startMinutes: Value(startMinutes),
        location: Value(location.trim()),
        fee: fee,
        capacity: Value(capacity),
        holdHours: Value(holdHours),
        registrationDeadline: Value(registrationDeadline),
        levelIds: Value(levels.isEmpty ? null : jsonEncode(levels)),
        published: Value(published),
        status: Value(existing?.status ?? SchoolEventStatus.open.code),
        createdBy: existing?.createdBy ?? writer.actor().userId,
      ),
      key: {'id': rowId},
    );
    return rowId;
  }

  /// يغيّر حالة الفعالية (فتح التسجيل أو إغلاقه أو إنهاؤها أو إلغاؤها).
  Future<void> setStatus(String id, SchoolEventStatus status) async {
    final changed = await writer.patch(
      db.schoolEvents,
      key: {'id': id},
      values: {'status': status.code},
    );
    if (!changed) {
      throw ValidationException.field(fieldEvent, 'الفعالية غير موجودة');
    }
  }

  /// ينشر الفعالية للأولياء أو يسحبها.
  Future<void> setPublished(String id, bool published) async {
    await writer.patch(
      db.schoolEvents,
      key: {'id': id},
      values: {'published': published ? 1 : 0},
    );
  }

  /// يحذف فعالية بلا مال. فعالية لها دفعات أو مصاريف تُلغى ولا تُحذف.
  Future<void> remove(String id) async {
    final money = await db
        .customSelect(
          '''
SELECT (SELECT COUNT(*) FROM event_payments WHERE event_id = ?1 AND deleted_at IS NULL)
     + (SELECT COUNT(*) FROM event_expenses WHERE event_id = ?1 AND deleted_at IS NULL) AS n
''',
          variables: [Variable<String>(id)],
          readsFrom: {db.eventPayments, db.eventExpenses},
        )
        .getSingle();
    if (money.read<int>('n') > 0) {
      throw ValidationException.field(
        fieldEvent,
        'للفعالية دفعات أو مصاريف: ألغِ الفعالية بدل حذفها',
      );
    }
    final participants = await (db.select(
      db.eventParticipants,
    )..where((p) => p.eventId.equals(id) & p.deletedAt.isNull())).get();
    await writer.runUndoGroup('حذف فعالية', () async {
      for (final participant in participants) {
        await writer.softDelete(
          db.eventParticipants,
          key: {'id': participant.id},
        );
      }
      await writer.softDelete(db.schoolEvents, key: {'id': id});
    });
  }

  static bool _validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    try {
      return DateKey.of(DateKey.parse(value)) == value;
    } on FormatException {
      return false;
    }
  }
}
