import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';

class UndoOperation {
  const UndoOperation({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.changeCount,
  });

  final String id;
  final String label;
  final int createdAt;
  final int changeCount;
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

  Stream<UndoOperation?> watchLatest() {
    final userId = writer.actor().userId;
    return (db.select(db.undoEntries)
          ..where(
            (row) =>
                row.userId.equals(userId) &
                row.undoneAt.isNull() &
                row.blockedAt.isNull(),
          )
          ..orderBy([
            (row) => OrderingTerm.desc(row.createdAt),
            (row) => OrderingTerm.desc(row.seq),
          ]))
        .watch()
        .map((rows) {
          if (rows.isEmpty) return null;
          final latest = rows.first;
          final count = rows
              .where((row) => row.operationId == latest.operationId)
              .length;
          return UndoOperation(
            id: latest.operationId,
            label: latest.label,
            createdAt: latest.createdAt,
            changeCount: count,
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
