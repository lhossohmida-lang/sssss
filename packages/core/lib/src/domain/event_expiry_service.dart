import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'event_models.dart';

/// كنس مهل التسجيل المؤقت (NEXT_PLAN §2.4). يُشغَّل من تطبيق الإدارة وحده؛ الخادم لا يكتب `expired`
/// أبداً، والحالة الفعلية تُحسب في كل عرض قبل الكنس ([EventParticipantState.effective]).
class EventExpiryService {
  EventExpiryService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  /// (1) كل مؤقت فاتت مهلته **بلا أي دفعة** يصير منتهياً. (2) إصلاح السباق: كل منتهٍ له دفعة (سُجّلت
  /// دون إنترنت قبل الموعد ووصلت بعد الكنس) يعود مؤكداً. يعيد عدد الصفوف التي تغيّرت.
  Future<int> sweep(int nowMs) async {
    final rows = await db
        .customSelect(
          '''
SELECT p.id, p.status, p.confirmed_at,
  EXISTS (SELECT 1 FROM event_payments y
           WHERE y.participant_id = p.id AND y.deleted_at IS NULL) AS has_paid
FROM event_participants p
WHERE p.deleted_at IS NULL AND (
  (p.status = 'pending' AND COALESCE(p.expires_at, 0) <= ?)
  OR p.status = 'expired')
''',
          variables: [Variable<int>(nowMs)],
          readsFrom: {db.eventParticipants, db.eventPayments},
        )
        .get();
    final expire = <String>[];
    final repair = <({String id, int? confirmedAt})>[];
    for (final row in rows) {
      final paid = row.read<bool>('has_paid');
      final status = row.read<String>('status');
      if (status == EventParticipantState.pending.code && !paid) {
        expire.add(row.read<String>('id'));
      } else if (status == EventParticipantState.expired.code && paid) {
        repair.add((
          id: row.read<String>('id'),
          confirmedAt: row.read<int?>('confirmed_at'),
        ));
      } else if (status == EventParticipantState.pending.code && paid) {
        // دفعة وصلت لمؤقت لم يُؤكَّد بعد (جهاز آخر سجّلها): يُؤكَّد.
        repair.add((
          id: row.read<String>('id'),
          confirmedAt: row.read<int?>('confirmed_at'),
        ));
      }
    }
    if (expire.isEmpty && repair.isEmpty) return 0;
    await writer.runUndoGroup('انتهاء مهل الفعاليات', () async {
      for (final id in expire) {
        await writer.patch(
          db.eventParticipants,
          key: {'id': id},
          values: {
            'status': EventParticipantState.expired.code,
            'ended_at': nowMs,
          },
        );
      }
      for (final item in repair) {
        await writer.patch(
          db.eventParticipants,
          key: {'id': item.id},
          values: {
            'status': EventParticipantState.confirmed.code,
            'expires_at': null,
            'ended_at': null,
            'confirmed_at': item.confirmedAt ?? nowMs,
          },
        );
      }
    });
    return expire.length + repair.length;
  }
}
