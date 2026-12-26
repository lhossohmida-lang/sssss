import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';

class UndoOperation {
  const UndoOperation({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.changeCount,
    this.removesMoney = false,
  });

  final String id;
  final String label;
  final int createdAt;
  final int changeCount;

  /// التراجع عنها يمحو دفعاً أو مصروفاً أو يغيّره: يُطلب له كلمة السر كحذفه.
  final bool removesMoney;
}

class UndoResult {
  const UndoResult({required this.status, this.label, this.reason});

  final UndoWriteStatus status;
  final String? label;
  final String? reason;

  bool get undone => status == UndoWriteStatus.undone;
}

/// آخر عملية للمستخدم الحالي؛ تبقى محلية على الجهاز ولا تخلط حسابات المدرسة.
class UndoService {
  UndoService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String _money =
      "'payments', 'teacher_payments', 'class_fee_payments', "
      "'class_teacher_payments', 'event_payments', 'event_expenses', "
      "'expenses', 'staff_debts'";

  /// آخر عملية قابلة للتراجع وعدد تغييراتها.
  ///
  /// يُعرض زر التراجع في شريط كل شاشة، فيُعاد هذا الاستعلام بعد كل كتابة.
  /// كان يقرأ كل سجل التراجع (بنسختي كل سجل قبل وبعد) ليأخذ أوله، فيبطؤ كل
  /// حفظ كلما طال استعمال الجهاز. صار يقرأ أحدث سطر من الفهرس ويعدّ أسطر
  /// عمليته فقط، بالنتيجة نفسها.
  Stream<UndoOperation?> watchLatest() {
    final userId = writer.actor().userId;
    return db
        .customSelect(
          'SELECT latest.operation_id AS operation_id, latest.label AS label, '
          'latest.created_at AS created_at, '
          '(SELECT COUNT(*) FROM undo_entries same '
          'WHERE same.operation_id = latest.operation_id '
          'AND same.user_id = latest.user_id '
          'AND same.undone_at IS NULL AND same.blocked_at IS NULL) AS changes, '
          'EXISTS (SELECT 1 FROM undo_entries same '
          'WHERE same.operation_id = latest.operation_id '
          'AND same.user_id = latest.user_id '
          'AND same.undone_at IS NULL AND same.blocked_at IS NULL '
          "AND ((same.entity IN ($_money) AND same.action NOT IN ('delete', 'purge')) "
          "OR same.action = 'pay_teacher')) AS money "
          'FROM (SELECT operation_id, label, created_at, user_id '
          'FROM undo_entries WHERE user_id = ? AND undone_at IS NULL '
          'AND blocked_at IS NULL ORDER BY created_at DESC, seq DESC LIMIT 1) '
          'AS latest',
          variables: [Variable<String>(userId)],
          readsFrom: {db.undoEntries},
        )
        .watch()
        .map((rows) {
          if (rows.isEmpty) return null;
          final row = rows.single;
          return UndoOperation(
            id: row.read<String>('operation_id'),
            label: row.read<String>('label'),
            createdAt: row.read<int>('created_at'),
            changeCount: row.read<int>('changes'),
            removesMoney: row.read<bool>('money'),
          );
        });
  }

  Future<UndoResult> undoLatest() async {
    final rows =
        await (db.select(db.undoEntries)
              ..where(
                (row) =>
                    row.userId.equals(writer.actor().userId) &
                    row.undoneAt.isNull() &
                    row.blockedAt.isNull(),
              )
              ..orderBy([
                (row) => OrderingTerm.desc(row.createdAt),
                (row) => OrderingTerm.desc(row.seq),
              ])
              ..limit(1))
            .get();
    if (rows.isEmpty) {
      return const UndoResult(status: UndoWriteStatus.empty);
    }
    final result = await writer.undoOperation(rows.single.operationId);
    return UndoResult(
      status: result.status,
      label: result.label ?? rows.single.label,
      reason: result.reason,
    );
  }
}
