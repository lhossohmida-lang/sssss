import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'enrolment_service.dart';
import 'group_sql.dart';

/// حالات طلب التسجيل.
abstract final class JoinStatus {
  static const String pending = 'pending';
  static const String accepted = 'accepted';
  static const String rejected = 'rejected';
}

/// مصدر طلب التسجيل.
abstract final class JoinSource {
  static const String parent = 'parent';
  static const String visitor = 'visitor';
}

/// طلب تسجيل بأسمائه للعرض.
class JoinRequestItem {
  const JoinRequestItem({
    required this.request,
    required this.subjectName,
    required this.studentName,
    required this.parentName,
    required this.parentPhone,
    required this.groupNumber,
  });

  final JoinRequestRow request;
  final String subjectName;

  /// اسم الابن في طلب الوليّ، أو `null`.
  final String? studentName;
  final String? parentName;
  final String? parentPhone;

  /// رقم الفوج الذي وُضع فيه، أو `null`.
  final int? groupNumber;

  String get id => request.id;
  bool get fromVisitor => request.source == JoinSource.visitor;
  bool get isPending => request.status == JoinStatus.pending;

  /// الهاتف الذي يتصل به المدير.
  String get phone => fromVisitor ? request.phone : (parentPhone ?? '');
}

/// فوج يمكن وضع الطلب فيه: نشط، أو منتظِر لم تبدأ حصصه.
class PlacementGroup {
  const PlacementGroup({required this.option, required this.isWaiting});

  final GroupOption option;
  final bool isWaiting;
}

/// طلبات التسجيل في المواد: يرسلها الوليّ لأحد أبنائه (والزائر من الخادم مباشرة)، ويضع المدير الابن في
/// فوج نشط أو فوج منتظِر أو قائمة الانتظار.
class JoinRequestService {
  JoinRequestService(this.db, this.writer, [this._enrolments]);

  final AppDatabase db;
  final SyncWriter writer;

  /// يلزم لأفعال المدير فقط.
  final EnrolmentService? _enrolments;
  EnrolmentService get enrolments => _enrolments!;

  static const String fieldSubject = 'subject';

  /// يرسل الوليّ [parentId] طلب تسجيل ابنه [studentId] في [subjectId].
  Future<void> requestForChild({
    required String parentId,
    required String studentId,
    required String subjectId,
    String note = '',
  }) {
    return db.transaction(() async {
      final pending =
          await (db.select(db.joinRequests)
                ..where(
                  (r) =>
                      r.studentId.equals(studentId) &
                      r.subjectId.equals(subjectId) &
                      r.status.equals(JoinStatus.pending) &
                      r.deletedAt.isNull(),
                )
                ..limit(1))
              .getSingleOrNull();
      if (pending != null) {
        throw ValidationException.field(
          fieldSubject,
          'أُرسل طلب لهذه المادة من قبل وهو قيد المراجعة',
        );
      }
      final enrolled = await db
          .customSelect(
            'SELECT 1 FROM group_students gs JOIN groups g ON g.id = gs.group_id '
            'WHERE gs.student_id = ? AND g.subject_id = ? '
            'AND gs.deleted_at IS NULL AND gs.left_at IS NULL '
            'AND g.deleted_at IS NULL AND g.archived_at IS NULL LIMIT 1',
            variables: [
              Variable<String>(studentId),
              Variable<String>(subjectId),
            ],
          )
          .getSingleOrNull();
      if (enrolled != null) {
        throw ValidationException.field(
          fieldSubject,
          'ابنك مسجَّل في هذه المادة',
        );
      }
      final trimmed = note.trim();
      final id = writer.newId();
      final stamp = writer.now();
      await writer.save(
        db.joinRequests,
        JoinRequestsCompanion.insert(
          id: id,
          createdAt: stamp,
          updatedAt: stamp,
          source: JoinSource.parent,
          subjectId: subjectId,
          studentId: Value(studentId),
          parentId: Value(parentId),
          note: Value(
            trimmed.length > 300 ? trimmed.substring(0, 300) : trimmed,
          ),
          status: JoinStatus.pending,
        ),
        key: {'id': id},
      );
    });
  }

  /// آخر ما يُعرض من الطلبات التي بُتّ فيها. المعلّقة تُعرض كلها مهما كثرت.
  static const int maxHandled = 300;

  /// الطلبات: كل المعلّقة أولاً، ثم آخر [maxHandled] مما بُتّ فيه، الأحدث أولاً. [parentId] لطلبات وليّ
  /// بعينه.
  Stream<List<JoinRequestItem>> watch({String? parentId}) {
    const pending = "status = '${JoinStatus.pending}'";
    final where = parentId == null ? '' : 'AND r.parent_id = ? ';
    return db
        .customSelect(
          'SELECT r.*, ${GroupSql.subjectLabel} AS subject_label, '
          "s.first_name || ' ' || s.last_name AS student_name, "
          'p.name AS parent_name, p.phone AS parent_phone, '
          'g.number AS group_number '
          'FROM join_requests r '
          'LEFT JOIN subjects sub ON sub.id = r.subject_id '
          'LEFT JOIN students s ON s.id = r.student_id '
          'LEFT JOIN parents p ON p.id = r.parent_id '
          'LEFT JOIN groups g ON g.id = r.group_id '
          'WHERE r.deleted_at IS NULL $where'
          'AND (r.$pending OR r.id IN (SELECT id FROM join_requests '
          'WHERE deleted_at IS NULL AND NOT $pending '
          '${parentId == null ? '' : 'AND parent_id = ? '}'
          'ORDER BY created_at DESC, id LIMIT $maxHandled)) '
          'ORDER BY r.$pending DESC, r.created_at DESC, r.id',
          variables: [
            if (parentId != null) ...[
              Variable<String>(parentId),
              Variable<String>(parentId),
            ],
          ],
          readsFrom: {
            db.joinRequests,
            db.subjects,
            db.levels,
            db.students,
            db.parents,
            db.groups,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              JoinRequestItem(
                request: db.joinRequests.map(row.data),
                subjectName:
                    row.read<String?>('subject_label') ?? 'مادة محذوفة',
                studentName: row.read<String?>('student_name'),
                parentName: row.read<String?>('parent_name'),
                parentPhone: row.read<String?>('parent_phone'),
                groupNumber: row.read<int?>('group_number'),
              ),
          ],
        );
  }

  /// أفواج مادة الطلب: النشطة والمنتظِرة.
  Future<List<PlacementGroup>> groups(String subjectId) async {
    final options = await enrolments.groupsForSubject(subjectId);
    final result = <PlacementGroup>[];
    for (final option in options) {
      var waiting = option.group.waitingTarget != null;
      if (waiting) {
        final session =
            await (db.select(db.sessions)
                  ..where(
                    (s) => s.groupId.equals(option.id) & s.deletedAt.isNull(),
                  )
                  ..limit(1))
                .getSingleOrNull();
        waiting = session == null;
      }
      result.add(PlacementGroup(option: option, isWaiting: waiting));
    }
    return result;
  }

  Future<JoinRequestRow> _pending(String requestId) async {
    final request = await (db.select(
      db.joinRequests,
    )..where((r) => r.id.equals(requestId))).getSingleOrNull();
    if (request == null ||
        request.deletedAt != null ||
        request.status != JoinStatus.pending) {
      throw ValidationException.field(fieldSubject, 'عولج هذا الطلب من قبل');
    }
    return request;
  }

  Future<void> _close(String requestId, String status, {String? groupId}) =>
      writer.patch(
        db.joinRequests,
        key: {'id': requestId},
        values: {
          'status': status,
          'group_id': groupId,
          'handled_by': writer.actor().userId,
          'handled_at': writer.now(),
        },
      );

  /// يضع ابن الطلب في الفوج [groupId] (نشطاً أو منتظِراً) بسعر الفوج، ويقبل الطلب.
  Future<void> placeInGroup(String requestId, String groupId) {
    return db.transaction(() async {
      final request = await _pending(requestId);
      await enrolments.enrol(studentId: request.studentId!, groupId: groupId);
      await _close(requestId, JoinStatus.accepted, groupId: groupId);
    });
  }

  /// يضيف ابن الطلب إلى قائمة انتظار المادة (حين لا فوج يناسبه)، ويقبل الطلب.
  Future<void> placeInWaitingList(String requestId) {
    return db.transaction(() async {
      final request = await _pending(requestId);
      final subject = await (db.select(
        db.subjects,
      )..where((s) => s.id.equals(request.subjectId))).getSingle();
      await enrolments.addToWaiting(
        studentId: request.studentId!,
        subjectId: subject.id,
        levelId: subject.levelId,
      );
      await _close(requestId, JoinStatus.accepted);
    });
  }

  /// يُغلق طلب زائر بعد الاتصال به.
  Future<void> markContacted(String requestId) => db.transaction(() async {
    await _pending(requestId);
    await _close(requestId, JoinStatus.accepted);
  });

  Future<void> reject(String requestId) => db.transaction(() async {
    await _pending(requestId);
    await _close(requestId, JoinStatus.rejected);
  });

  /// يحذف من القائمة طلباً بُتّ فيه. المعلّق يُقبل أو يُرفض أولاً فلا يضيع على صاحبه.
  Future<bool> remove(String requestId) => db.transaction(() async {
    final request = await (db.select(
      db.joinRequests,
    )..where((r) => r.id.equals(requestId))).getSingleOrNull();
    if (request == null || request.status == JoinStatus.pending) return false;
    return writer.softDelete(db.joinRequests, key: {'id': requestId});
  });
}
