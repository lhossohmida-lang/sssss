import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'date_key.dart';
import 'enums.dart';
import 'stable_id.dart';

/// تلميذ في قائمة حضور حصة قسم.
class ClassAttendanceItem {
  const ClassAttendanceItem({
    required this.studentId,
    required this.name,
    this.status,
  });

  final String studentId;
  final String name;

  /// `null` ما دام الحضور لم يُسجَّل.
  final AttendanceStatus? status;
}

/// حضور تلاميذ أقسام المدرسة الخاصة حصةً حصة.
class ClassAttendanceService {
  ClassAttendanceService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  /// حصة القسم لخانة [periodId] في يوم [date]، تُنشأ أول مرة بمعرّف ثابت
  /// فلا يُنشئ جهازان حصتين لليوم نفسه.
  Future<String> sessionFor(String periodId, String date) async {
    final period =
        await (db.select(db.classPeriods)
              ..where((p) => p.id.equals(periodId) & p.deletedAt.isNull()))
            .getSingleOrNull();
    if (period == null) {
      throw ValidationException.field('period', 'الحصة غير موجودة');
    }
    if (DateKey.weekday(date) != period.weekday) {
      throw ValidationException.field('date', 'هذا التاريخ ليس يوم هذه الحصة');
    }
    final id = StableId.classSession(periodId, date);
    final existing = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(id) & s.deletedAt.isNull())).getSingleOrNull();
    if (existing != null) return id;
    await writer.save(
      db.classSessions,
      ClassSessionsCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        periodId: Value(periodId),
        classId: period.classId,
        date: date,
        startMinutes: period.startMinutes,
        endMinutes: period.endMinutes,
        subjectId: period.subjectId,
        teacherId: period.teacherId,
      ),
      key: {'id': id},
    );
    return id;
  }

  /// تلاميذ القسم في يوم الحصة (من انتسب قبلها ولم يغادر قبلها) مع حضورهم.
  Stream<List<ClassAttendanceItem>> watchRoster(String sessionId) {
    return db
        .customSelect(
          'SELECT st.id, st.first_name, st.last_name, a.status '
          'FROM class_sessions se '
          'JOIN class_students cs ON cs.class_id = se.class_id '
          'AND cs.deleted_at IS NULL '
          'JOIN students st ON st.id = cs.student_id AND st.deleted_at IS NULL '
          'LEFT JOIN class_attendance a ON a.session_id = se.id '
          'AND a.student_id = st.id AND a.deleted_at IS NULL '
          'WHERE se.id = ? AND (cs.left_at IS NULL OR '
          "date(cs.left_at / 1000, 'unixepoch', 'localtime') > se.date) "
          "AND date(cs.joined_at / 1000, 'unixepoch', 'localtime') <= se.date "
          'ORDER BY st.last_name, st.first_name',
          variables: [Variable<String>(sessionId)],
          readsFrom: {
            db.classSessions,
            db.classStudents,
            db.students,
            db.classAttendance,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassAttendanceItem(
                studentId: row.read<String>('id'),
                name:
                    '${row.read<String>('first_name')} '
                    '${row.read<String>('last_name')}',
                status: switch (row.read<String?>('status')) {
                  null => null,
                  final code => AttendanceStatus.fromCode(code),
                },
              ),
          ],
        );
  }

  /// يسجّل حضور تلميذ في الحصة.
  Future<void> mark(
    String sessionId,
    String studentId,
    AttendanceStatus status,
  ) async {
    final id = StableId.classAttendance(sessionId, studentId);
    await writer.save(
      db.classAttendance,
      ClassAttendanceCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        sessionId: sessionId,
        studentId: studentId,
        status: status.code,
        markedBy: Value(writer.actor().userId),
      ),
      key: {'id': id},
    );
  }

  /// يسجّل الحالة نفسها لكل من لم يُسجَّل حضوره بعد.
  Future<int> markRest(String sessionId, AttendanceStatus status) async {
    final roster = await watchRoster(sessionId).first;
    final rest = [
      for (final item in roster)
        if (item.status == null) item.studentId,
    ];
    if (rest.isEmpty) return 0;
    await writer.runUndoGroup('تسجيل حضور القسم', () async {
      for (final studentId in rest) {
        await mark(sessionId, studentId, status);
      }
    });
    return rest.length;
  }

  /// يمحو تسجيل حضور تلميذ.
  Future<void> clear(String sessionId, String studentId) => writer.softDelete(
    db.classAttendance,
    key: {'id': StableId.classAttendance(sessionId, studentId)},
  );

  /// عدد غيابات كل تلميذ في القسم (غائب أو غائب برخصة).
  Stream<Map<String, int>> watchAbsenceCounts(String classId) {
    return db
        .customSelect(
          'SELECT a.student_id, COUNT(*) AS n FROM class_attendance a '
          'JOIN class_sessions se ON se.id = a.session_id '
          'AND se.deleted_at IS NULL '
          'WHERE se.class_id = ? AND a.deleted_at IS NULL '
          "AND a.status IN ('absent', 'excused') GROUP BY a.student_id",
          variables: [Variable<String>(classId)],
          readsFrom: {db.classAttendance, db.classSessions},
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('student_id'): row.read<int>('n'),
          },
        );
  }
}
