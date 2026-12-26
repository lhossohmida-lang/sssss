import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'event_models.dart';
import 'event_service.dart';
import 'payment_service.dart';
import 'sms_event_service.dart';
import 'stable_id.dart';

/// مشاركو الفعالية ودفعاتهم (NEXT_PLAN §2.4): الإضافة من الإدارة، والدفع بوصل، والتأكيد والتمديد
/// والتخفيض والإلغاء. التسجيل المؤقت من تطبيق التلميذ بدالة الخادم وحدها.
class EventParticipantService {
  EventParticipantService(
    this.db,
    this.writer, {
    DeviceInfoStore? device,
    DateTime Function()? clock,
  }) : device = device ?? DeviceInfoStore(db),
       _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final DeviceInfoStore device;
  final DateTime Function() _clock;

  static const String fieldAmount = 'amount';
  static const String fieldCapacity = 'capacity';
  static const String fieldParticipant = 'participant';
  static const String fieldHours = 'hours';

  int get _nowMs => _clock().millisecondsSinceEpoch;

  /// المشاركون بحالتهم الفعلية: الشاغلون أولاً (المؤقتون ثم المؤكدون)، ثم المنتهون والملغون، وبالاسم.
  Stream<List<EventParticipantItem>> watchParticipants(String eventId) {
    return db
        .customSelect(
          '''
SELECT q.*, s.first_name || ' ' || s.last_name AS student_name,
  s.parent_phone AS parent_phone, l.name AS level_name
FROM ($eventParticipantStatesSql WHERE p.event_id = ? AND p.deleted_at IS NULL) q
JOIN students s ON s.id = q.student_id
LEFT JOIN levels l ON l.id = s.level_id
ORDER BY s.first_name, s.last_name, q.id
''',
          variables: [Variable<String>(eventId)],
          readsFrom: {
            db.eventParticipants,
            db.eventPayments,
            db.students,
            db.levels,
          },
        )
        .watch()
        .map((rows) {
          final now = _nowMs;
          final items = [for (final row in rows) _item(row, now)];
          items.sort((a, b) => _rank(a.state).compareTo(_rank(b.state)));
          return items;
        });
  }

  /// ملخص الفعالية: يُعاد حسابه عند أي تغيّر في الفعالية أو مشاركيها أو دفعاتها أو مصاريفها.
  Stream<EventSummary?> watchSummary(String eventId) {
    return db
        .customSelect(
          '$eventParticipantStatesSql WHERE p.event_id = ? AND p.deleted_at IS NULL',
          variables: [Variable<String>(eventId)],
          readsFrom: {
            db.schoolEvents,
            db.eventParticipants,
            db.eventPayments,
            db.eventExpenses,
          },
        )
        .watch()
        .asyncMap((rows) async {
          final event =
              await (db.select(db.schoolEvents)
                    ..where((e) => e.id.equals(eventId) & e.deletedAt.isNull()))
                  .getSingleOrNull();
          if (event == null) return null;
          final spent = await db
              .customSelect(
                'SELECT COALESCE(SUM(amount), 0) AS n FROM event_expenses '
                'WHERE event_id = ? AND deleted_at IS NULL',
                variables: [Variable<String>(eventId)],
                readsFrom: {db.eventExpenses},
              )
              .getSingle();
          final now = _nowMs;
          final items = [
            for (final row in rows)
              EventParticipantItem(
                row: db.eventParticipants.map(row.data),
                studentName: '',
                parentPhone: '',
                paid: row.read<int>('paid'),
                state: _state(row, now),
              ),
          ];
          return EventSummary.of(event, items, spent.read<int>('n'));
        });
  }

  /// دفعات الفعالية (الأحدث أولاً) مع اسم التلميذ.
  Stream<List<({EventPaymentRow payment, String studentName})>> watchPayments(
    String eventId,
  ) {
    return db
        .customSelect(
          '''
SELECT y.*, s.first_name || ' ' || s.last_name AS student_name
FROM event_payments y JOIN students s ON s.id = y.student_id
WHERE y.event_id = ? AND y.deleted_at IS NULL
ORDER BY y.paid_at DESC, y.id
''',
          variables: [Variable<String>(eventId)],
          readsFrom: {db.eventPayments, db.students},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              (
                payment: db.eventPayments.map(row.data),
                studentName: row.read<String>('student_name'),
              ),
          ],
        );
  }

  /// دفعات تلميذ في كل الفعاليات (لتطبيق الوليّ وكشف التلميذ)، الأحدث أولاً.
  Stream<List<({EventPaymentRow payment, String eventTitle})>>
  watchStudentPayments(String studentId) {
    return db
        .customSelect(
          '''
SELECT y.*, e.title AS event_title
FROM event_payments y JOIN school_events e ON e.id = y.event_id
WHERE y.student_id = ? AND y.deleted_at IS NULL
ORDER BY y.paid_at DESC, y.id
''',
          variables: [Variable<String>(studentId)],
          readsFrom: {db.eventPayments, db.schoolEvents},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              (
                payment: db.eventPayments.map(row.data),
                eventTitle: row.read<String>('event_title'),
              ),
          ],
        );
  }

  /// يضيف تلاميذ مؤكدين من الإدارة ويعيد عدد من أُضيف. الشاغل مكاناً يُتجاهل، والملغى أو المنتهي
  /// يعود مؤكداً بصفه نفسه (المعرّف محسوم فيلتقي بتسجيل الوليّ إن وُجد).
  Future<int> addStudents(String eventId, Iterable<String> studentIds) async {
    final event = await EventService(db, writer, clock: _clock).find(eventId);
    if (event == null) {
      throw ValidationException.field(fieldParticipant, 'الفعالية غير موجودة');
    }
    final now = _nowMs;
    final toAdd = <String, EventParticipantRow?>{};
    for (final studentId in studentIds.toSet()) {
      final id = StableId.eventParticipant(eventId, studentId);
      final existing = await _participant(id);
      if (existing != null) {
        final paid = await _paidOf(id);
        final state = EventParticipantState.effective(
          status: existing.status,
          expiresAt: existing.expiresAt,
          paid: paid,
          nowMs: now,
        );
        if (state.active && existing.deletedAt == null) continue;
      }
      toAdd[studentId] = existing;
    }
    if (toAdd.isEmpty) return 0;
    final capacity = event.capacity;
    if (capacity != null) {
      final taken = await EventService(
        db,
        writer,
        clock: _clock,
      ).activeCount(eventId);
      if (taken + toAdd.length > capacity) {
        final left = capacity - taken;
        throw ValidationException.field(
          fieldCapacity,
          left <= 0
              ? 'اكتملت أماكن الفعالية ($capacity)'
              : 'بقي في الفعالية $left مكاناً فقط',
        );
      }
    }
    await writer.runUndoGroup('إضافة تلاميذ إلى فعالية', () async {
      for (final entry in toAdd.entries) {
        final id = StableId.eventParticipant(eventId, entry.key);
        final existing = entry.value;
        await writer.save(
          db.eventParticipants,
          EventParticipantsCompanion.insert(
            id: id,
            createdAt: existing?.createdAt ?? 0,
            updatedAt: 0,
            eventId: eventId,
            studentId: entry.key,
            status: EventParticipantState.confirmed.code,
            source: existing?.source ?? 'admin',
            requestedBy: Value(existing?.requestedBy),
            expiresAt: const Value(null),
            feeDue: event.fee,
            holdCount: Value(existing?.holdCount ?? 0),
            note: Value(existing?.note ?? ''),
            confirmedAt: Value(writer.now()),
            endedAt: const Value(null),
          ),
          key: {'id': id},
        );
      }
    });
    return toAdd.length;
  }

  /// يسجّل دفعة من حقوق الفعالية ويعيد رقم الوصل. أي دفعة تؤكد المشارك وتلغي مهلته.
  ///
  /// [confirm] يكتب التأكيد في صف المشارك الآن؛ عامل بلا صلاحية «تعديل» يمرّر `false` (الخادم يرفض
  /// تعديله)، والمشارك يُعرض مؤكداً على كل حال لأن له دفعة، ويكتب الكانس التأكيد لاحقاً.
  Future<String> recordPayment(
    String participantId,
    int amount, {
    String note = '',
    bool confirm = true,
  }) async {
    final participant = await _participant(participantId);
    if (participant == null || participant.deletedAt != null) {
      throw ValidationException.field(fieldParticipant, 'المشارك غير موجود');
    }
    if (amount <= 0) {
      throw ValidationException.field(fieldAmount, 'اكتب المبلغ المدفوع');
    }
    final remaining = participant.feeDue - await _paidOf(participantId);
    if (amount > remaining) {
      throw ValidationException.field(
        fieldAmount,
        remaining <= 0
            ? 'دفع المشارك حقوقه كاملة'
            : 'المبلغ أكبر من الباقي $remaining دج',
      );
    }
    final receipt = await nextReceiptNumber();
    final id = writer.newId();
    await writer.runUndoGroup('دفع حقوق الفعالية $receipt', () async {
      await writer.save(
        db.eventPayments,
        EventPaymentsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          eventId: participant.eventId,
          participantId: participantId,
          studentId: participant.studentId,
          amount: amount,
          receiptNumber: receipt,
          paidAt: writer.now(),
          paidBy: writer.actor().userId,
          note: Value(note.trim()),
        ),
        key: {'id': id},
      );
      if (confirm) await _confirm(participant);
      final payment = await (db.select(
        db.eventPayments,
      )..where((p) => p.id.equals(id))).getSingle();
      await SmsEventService(db, writer).eventPaymentReceipt(payment);
    });
    return receipt;
  }

  /// يلغي دفعة (يبقى رقم وصلها محجوزاً). المشارك يبقى مؤكداً.
  Future<void> deletePayment(String paymentId) async {
    await writer.runUndoGroup('حذف دفعة فعالية', () async {
      await writer.softDelete(db.eventPayments, key: {'id': paymentId});
    });
  }

  /// يؤكد مشاركاً دون دفع (يُلغي مهلته).
  Future<void> confirmWithoutPayment(String participantId) async {
    final participant = await _require(participantId);
    await writer.runUndoGroup('تأكيد مشارك دون دفع', () async {
      await _confirm(participant);
    });
  }

  /// يمدّد مهلة تسجيل مؤقت (أو يعيد حجز منتهٍ) [hours] ساعة من الآن. للإدارة وحدها.
  Future<void> extendHold(String participantId, int hours) async {
    if (hours < EventService.minHoldHours ||
        hours > EventService.maxHoldHours) {
      throw ValidationException.field(
        fieldHours,
        'المهلة بين ${EventService.minHoldHours} و${EventService.maxHoldHours} ساعة',
      );
    }
    final participant = await _require(participantId);
    final paid = await _paidOf(participantId);
    final state = EventParticipantState.effective(
      status: participant.status,
      expiresAt: participant.expiresAt,
      paid: paid,
      nowMs: _nowMs,
    );
    if (state == EventParticipantState.confirmed) {
      throw ValidationException.field(fieldParticipant, 'المشارك مؤكد');
    }
    await writer.runUndoGroup('تمديد مهلة الدفع', () async {
      await writer.patch(
        db.eventParticipants,
        key: {'id': participantId},
        values: {
          'status': EventParticipantState.pending.code,
          'expires_at': _nowMs + hours * Duration.millisecondsPerHour,
          'ended_at': null,
        },
      );
    });
  }

  /// يغيّر حقوق مشارك (تخفيض أو إعفاء)؛ لا تقل عن ما دفعه.
  Future<void> setFeeDue(String participantId, int amount) async {
    await _require(participantId);
    final paid = await _paidOf(participantId);
    if (amount < 0) {
      throw ValidationException.field(fieldAmount, 'المبلغ لا يكون سالباً');
    }
    if (amount < paid) {
      throw ValidationException.field(
        fieldAmount,
        'دفع المشارك $paid دج: لا تقل الحقوق عنه',
      );
    }
    await writer.runUndoGroup('تعديل حقوق مشارك', () async {
      await writer.patch(
        db.eventParticipants,
        key: {'id': participantId},
        values: {'fee_due': amount},
      );
    });
  }

  /// يلغي مشاركاً (يبقى سجله ودفعاته).
  Future<void> cancel(String participantId) async {
    await _require(participantId);
    await writer.runUndoGroup('إلغاء مشارك في فعالية', () async {
      await writer.patch(
        db.eventParticipants,
        key: {'id': participantId},
        values: {
          'status': EventParticipantState.cancelled.code,
          'expires_at': null,
          'ended_at': writer.now(),
        },
      );
    });
  }

  /// بيانات وصل الدفعة [receiptNumber]؛ `null` إن لم توجد.
  Future<EventPaymentReceipt?> receiptOf(String receiptNumber) async {
    final row = await db
        .customSelect(
          '''
SELECT y.*, s.first_name || ' ' || s.last_name AS student_name,
  e.title AS event_title, e.start_date AS event_date, p.fee_due AS fee_due,
  (SELECT COALESCE(SUM(z.amount), 0) FROM event_payments z
   WHERE z.participant_id = y.participant_id AND z.deleted_at IS NULL
     AND (z.paid_at < y.paid_at OR (z.paid_at = y.paid_at AND z.id <= y.id))) AS paid_until
FROM event_payments y
JOIN students s ON s.id = y.student_id
JOIN school_events e ON e.id = y.event_id
JOIN event_participants p ON p.id = y.participant_id
WHERE y.receipt_number = ?
''',
          variables: [Variable<String>(receiptNumber)],
          readsFrom: {
            db.eventPayments,
            db.students,
            db.schoolEvents,
            db.eventParticipants,
          },
        )
        .getSingleOrNull();
    if (row == null) return null;
    return EventPaymentReceipt(
      payment: db.eventPayments.map(row.data),
      studentName: row.read<String>('student_name'),
      eventTitle: row.read<String>('event_title'),
      eventDate: row.read<String>('event_date'),
      remainingAfter: max(
        0,
        row.read<int>('fee_due') - row.read<int>('paid_until'),
      ),
    );
  }

  /// رقم الوصل التالي لحقوق الفعاليات على هذا الجهاز: «ABC-E000001». الأرقام المحذوفة تبقى محسوبة.
  Future<String> nextReceiptNumber() async {
    final prefix = '${await device.receiptPrefix()}-E';
    final row = await db
        .customSelect(
          'SELECT MAX(CAST(substr(receipt_number, ?) AS INTEGER)) AS last '
          'FROM event_payments WHERE receipt_number LIKE ?',
          variables: [
            Variable<int>(prefix.length + 1),
            Variable<String>('$prefix%'),
          ],
          readsFrom: {db.eventPayments},
        )
        .getSingle();
    final next = (row.read<int?>('last') ?? 0) + 1;
    return '$prefix${next.toString().padLeft(6, '0')}';
  }

  // --------------------------------------------------------------------------

  Future<void> _confirm(EventParticipantRow participant) => writer.patch(
    db.eventParticipants,
    key: {'id': participant.id},
    values: {
      'status': EventParticipantState.confirmed.code,
      'expires_at': null,
      'ended_at': null,
      'confirmed_at': participant.confirmedAt ?? writer.now(),
    },
  );

  Future<EventParticipantRow?> _participant(String id) => (db.select(
    db.eventParticipants,
  )..where((p) => p.id.equals(id))).getSingleOrNull();

  Future<EventParticipantRow> _require(String id) async {
    final row = await _participant(id);
    if (row == null || row.deletedAt != null) {
      throw ValidationException.field(fieldParticipant, 'المشارك غير موجود');
    }
    return row;
  }

  Future<int> _paidOf(String participantId) async {
    final row = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount), 0) AS n FROM event_payments '
          'WHERE participant_id = ? AND deleted_at IS NULL',
          variables: [Variable<String>(participantId)],
          readsFrom: {db.eventPayments},
        )
        .getSingle();
    return row.read<int>('n');
  }

  EventParticipantState _state(QueryRow row, int now) =>
      EventParticipantState.effective(
        status: row.read<String>('status'),
        expiresAt: row.read<int?>('expires_at'),
        paid: row.read<int>('paid'),
        nowMs: now,
      );

  EventParticipantItem _item(QueryRow row, int now) => EventParticipantItem(
    row: db.eventParticipants.map(row.data),
    studentName: row.read<String>('student_name'),
    parentPhone: row.read<String>('parent_phone'),
    levelName: row.read<String?>('level_name'),
    paid: row.read<int>('paid'),
    state: _state(row, now),
  );

  static int _rank(EventParticipantState state) => switch (state) {
    EventParticipantState.pending => 0,
    EventParticipantState.confirmed => 1,
    EventParticipantState.expired => 2,
    EventParticipantState.cancelled => 3,
  };
}
