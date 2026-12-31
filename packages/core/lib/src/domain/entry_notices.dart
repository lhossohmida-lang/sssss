import 'package:drift/drift.dart';

import '../auth/permissions.dart';
import '../data/local/app_database.dart';
import '../data/local/queries.dart';
import '../data/local/sync_writer.dart';
import 'enums.dart';
import 'stable_id.dart';

/// خبر دخول التلميذ في تطبيق الوليّ، بلا SMS: إشعار لكل حساب يتابعه (حسابه وحساب وليّه).
class EntryNotices {
  EntryNotices(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String kind = 'student_entry';

  /// هل يقبل الخادم إشعاراً إلى الأولياء من هذا الحساب؟ صاحب المدرسة، ومن له «تعديل» الطلبات.
  Future<bool> canPost() async {
    final row = await db
        .customSelect(
          'SELECT a.role, w.permissions FROM user_accounts a '
          'LEFT JOIN workers w ON w.id = a.entity_id AND w.deleted_at IS NULL '
          'WHERE a.id = ? AND a.deleted_at IS NULL',
          variables: [Variable<String>(writer.actor().userId)],
          readsFrom: {db.userAccounts, db.workers},
        )
        .getSingleOrNull();
    final role = row?.read<String>('role');
    return role == UserRole.owner.code ||
        role == UserRole.worker.code &&
            WorkerPermissions.decode(row!.read<String?>('permissions'))
                .can(PermissionModule.requests, PermissionAction.edit);
  }

  /// يكتب خبر الدخول [event] (نصه [body]) لكل حساب يتابع التلميذ [studentId]، مرة واحدة. يعيد هل كتب شيئاً.
  Future<bool> post({
    required String event,
    required String studentId,
    required String body,
  }) async {
    final accounts = await db
        .customSelect(
          'SELECT a.id FROM $studentOwnersSql o '
          'JOIN user_accounts a ON a.entity_id = o.owner_id AND a.role = ? '
          'AND a.deleted_at IS NULL WHERE o.student_id = ?',
          variables: [
            Variable<String>(UserRole.parent.code),
            Variable<String>(studentId),
          ],
          readsFrom: {db.userAccounts, db.students, db.guardianStudents},
        )
        .map((row) => row.read<String>('id'))
        .get();
    var posted = false;
    for (final account in accounts) {
      final id = StableId.entryNotice(event, account);
      final existing = await (db.select(
        db.notifications,
      )..where((n) => n.id.equals(id))).getSingleOrNull();
      if (existing != null) continue;
      final stamp = writer.now();
      await writer.save(
        db.notifications,
        NotificationRow(
          id: id,
          createdAt: stamp,
          updatedAt: stamp,
          userId: account,
          senderId: writer.actor().userId,
          title: 'دخول إلى المدرسة',
          body: body,
          kind: kind,
          entity: 'attendance',
          entityId: event,
        ),
        key: {'id': id},
      );
      posted = true;
    }
    return posted;
  }

  /// أحداث الدخول التي كُتب خبرها منذ [since].
  Future<Set<String>> postedSince(int since) async => {
    for (final row
        in await (db.select(db.notifications)..where(
              (n) =>
                  n.updatedAt.isBiggerOrEqualValue(since) & n.kind.equals(kind),
            ))
            .get())
      ?row.entityId,
  };
}
