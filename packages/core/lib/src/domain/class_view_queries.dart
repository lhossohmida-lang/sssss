import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import 'class_service.dart';
import 'date_key.dart';
import 'enums.dart';

/// حصة قسم في يوم: من برنامج القسم الأسبوعي أو حصة تعويضية، بحالتها وعدّادات حضورها.
class ClassDayItem {
  const ClassDayItem({
    required this.classId,
    required this.className,
    required this.date,
    required this.startMinutes,
    required this.endMinutes,
    required this.subjectName,
    required this.teacherId,
    required this.teacherName,
    required this.status,
    required this.closed,
    required this.present,
    required this.absent,
    required this.rosterSize,
    this.periodId,
    this.sessionId,
    this.roomName,
    this.substituteId,
    this.substituteName,
    this.myStatus,
    this.myLateMinutes = 0,
  });

  final String classId;

  /// «1 متوسط - أ».
  final String className;
  final String date;
  final int startMinutes;
  final int endMinutes;
  final String subjectName;
  final String teacherId;
  final String teacherName;

  /// `normal` / `cancelled` / `makeup`.
  final String status;
  final bool closed;
  final int present;
  final int absent;
  final int rosterSize;

  /// خانة البرنامج (فارغة للحصة التعويضية).
  final String? periodId;

  /// فارغة ما دامت الحصة لم تُنشأ في القاعدة بعد (لم يُسجَّل فيها شيء).
  final String? sessionId;
  final String? roomName;
  final String? substituteId;
  final String? substituteName;

  /// حال التلميذ المعني في الحصة (تطبيق الوليّ)، `null` بلا تسجيل.
  final AttendanceStatus? myStatus;
  final int myLateMinutes;

  bool get cancelled => status == 'cancelled';
  bool get makeup => status == 'makeup';
  int get unmarked {
    final rest = rosterSize - present - absent;
    return rest < 0 ? 0 : rest;
  }

  String get timeText =>
      '${DateKey.formatMinutes(startMinutes)} - '
      '${DateKey.formatMinutes(endMinutes)}';

  /// من يُدرّس فعلاً: البديل إن وُجد.
  String get actualTeacherId => substituteId ?? teacherId;
}

/// حصة من سجل حضور تلميذ في قسمه.
class ClassAttendanceRecord {
  const ClassAttendanceRecord({
    required this.date,
    required this.startMinutes,
    required this.subjectName,
    required this.status,
    required this.lateMinutes,
  });

  final String date;
  final int startMinutes;
  final String subjectName;
  final AttendanceStatus status;
  final int lateMinutes;
}

/// خانة من برنامج قسم التلميذ الأسبوعي مع اسم قسمها.
class StudentClassPeriod {
  const StudentClassPeriod({required this.className, required this.period});

  final String className;
  final ClassPeriodItem period;
}

/// قراءات تطبيقي الأستاذ والوليّ لأقسام المدرسة الخاصة (قراءة فقط؛ الكتابة في خدمات الأقسام).
class ClassViewQueries {
  ClassViewQueries(this.db);

  final AppDatabase db;

  /// حصص أقسام الأستاذ في يوم [date] (أصيلاً كان أو بديلاً)، مرتبة بالوقت.
  Stream<List<ClassDayItem>> watchTeacherDay(String teacherId, String date) =>
      _watchDay(
        date,
        filter: 'AND (d.teacher_id = ? OR d.substitute_teacher_id = ?) ',
        variables: [Variable<String>(teacherId), Variable<String>(teacherId)],
      );

  /// حصص قسم التلميذ في يوم [date] بحاله فيها، مرتبة بالوقت.
  Stream<List<ClassDayItem>> watchStudentDay(String studentId, String date) =>
      _watchDay(
        date,
        filter:
            'AND EXISTS (SELECT 1 FROM class_students cs '
            'WHERE cs.class_id = d.class_id AND cs.student_id = ? '
            'AND cs.deleted_at IS NULL AND cs.left_at IS NULL) ',
        variables: [Variable<String>(studentId)],
        studentId: studentId,
      );

  /// برنامج قسم التلميذ الأسبوعي (الأحد ← الخميس ثم الوقت).
  Stream<List<StudentClassPeriod>> watchStudentWeek(String studentId) {
    return db
        .customSelect(
          'SELECT p.*, l.name AS level_name, c.name AS class_name, '
          's.name AS subject_name, t.name AS teacher_name, r.name AS room_name '
          'FROM class_students cs '
          'JOIN school_classes c ON c.id = cs.class_id AND c.deleted_at IS NULL '
          'AND c.archived_at IS NULL '
          'JOIN levels l ON l.id = c.level_id '
          'JOIN class_periods p ON p.class_id = c.id AND p.deleted_at IS NULL '
          'LEFT JOIN subjects s ON s.id = p.subject_id '
          'LEFT JOIN teachers t ON t.id = p.teacher_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(p.room_id, c.room_id) '
          'WHERE cs.student_id = ? AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL '
          'ORDER BY ((p.weekday % 7)), p.start_minutes',
          variables: [Variable<String>(studentId)],
          readsFrom: {
            db.classStudents,
            db.schoolClasses,
            db.levels,
            db.classPeriods,
            db.subjects,
            db.teachers,
            db.rooms,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              StudentClassPeriod(
                className:
                    '${row.read<String>('level_name')} - '
                    '${row.read<String>('class_name')}',
                period: ClassPeriodItem(
                  row: db.classPeriods.map(row.data),
                  subjectName: row.read<String?>('subject_name') ?? '',
                  teacherName: row.read<String?>('teacher_name') ?? '',
                  roomName: row.read<String?>('room_name'),
                ),
              ),
          ],
        );
  }

  /// سجل حضور التلميذ في حصص أقسامه، الأحدث أولاً.
  Stream<List<ClassAttendanceRecord>> watchStudentAttendance(
    String studentId, {
    int limit = 200,
  }) {
    return db
        .customSelect(
          'SELECT se.date, se.start_minutes, s.name AS subject_name, '
          'a.status, a.late_minutes '
          'FROM class_attendance a '
          'JOIN class_sessions se ON se.id = a.session_id '
          'AND se.deleted_at IS NULL '
          'LEFT JOIN subjects s ON s.id = se.subject_id '
          'WHERE a.student_id = ? AND a.deleted_at IS NULL '
          'ORDER BY se.date DESC, se.start_minutes DESC LIMIT ?',
          variables: [Variable<String>(studentId), Variable<int>(limit)],
          readsFrom: {db.classAttendance, db.classSessions, db.subjects},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassAttendanceRecord(
                date: row.read<String>('date'),
                startMinutes: row.read<int>('start_minutes'),
                subjectName: row.read<String?>('subject_name') ?? '',
                status: AttendanceStatus.fromCode(row.read<String>('status')),
                lateMinutes: row.read<int>('late_minutes'),
              ),
          ],
        );
  }

  Stream<List<ClassDayItem>> _watchDay(
    String date, {
    required String filter,
    required List<Variable<Object>> variables,
    String? studentId,
  }) {
    final weekday = DateKey.weekday(date);
    return db
        .customSelect(
          'WITH d AS ('
          'SELECT p.class_id, p.id AS period_id, se.id AS session_id, '
          'COALESCE(se.start_minutes, p.start_minutes) AS start_minutes, '
          'COALESCE(se.end_minutes, p.end_minutes) AS end_minutes, '
          'COALESCE(se.subject_id, p.subject_id) AS subject_id, '
          'COALESCE(se.teacher_id, p.teacher_id) AS teacher_id, '
          'se.substitute_teacher_id, COALESCE(se.status, \'normal\') AS status, '
          'se.closed_at, p.room_id '
          'FROM class_periods p '
          'LEFT JOIN class_sessions se ON se.period_id = p.id AND se.date = ? '
          'AND se.deleted_at IS NULL '
          'WHERE p.deleted_at IS NULL AND p.weekday = ? '
          'UNION ALL '
          'SELECT se.class_id, NULL, se.id, se.start_minutes, se.end_minutes, '
          'se.subject_id, se.teacher_id, se.substitute_teacher_id, se.status, '
          'se.closed_at, NULL '
          'FROM class_sessions se WHERE se.period_id IS NULL AND se.date = ? '
          'AND se.deleted_at IS NULL) '
          'SELECT d.*, l.name AS level_name, c.name AS class_name, '
          's.name AS subject_name, t.name AS teacher_name, '
          'sub.name AS substitute_name, r.name AS room_name, '
          '(SELECT COUNT(*) FROM class_attendance a WHERE a.session_id = '
          "d.session_id AND a.deleted_at IS NULL AND a.status = 'present') "
          'AS present, '
          '(SELECT COUNT(*) FROM class_attendance a WHERE a.session_id = '
          "d.session_id AND a.deleted_at IS NULL AND a.status <> 'present') "
          'AS absent, '
          '(SELECT COUNT(*) FROM class_students cs WHERE cs.class_id = '
          'd.class_id AND cs.deleted_at IS NULL AND (cs.left_at IS NULL OR '
          "date(cs.left_at / 1000, 'unixepoch', 'localtime') > ?) AND "
          "date(cs.joined_at / 1000, 'unixepoch', 'localtime') <= ?) "
          'AS roster_size, '
          '${studentId == null ? 'NULL AS my_status, 0 AS my_late ' : '(SELECT a.status FROM class_attendance a WHERE a.session_id = d.session_id AND a.student_id = ? AND a.deleted_at IS NULL) AS my_status, (SELECT a.late_minutes FROM class_attendance a WHERE a.session_id = d.session_id AND a.student_id = ? AND a.deleted_at IS NULL) AS my_late '}'
          'FROM d JOIN school_classes c ON c.id = d.class_id '
          'AND c.deleted_at IS NULL AND c.archived_at IS NULL '
          'JOIN levels l ON l.id = c.level_id '
          'LEFT JOIN subjects s ON s.id = d.subject_id '
          'LEFT JOIN teachers t ON t.id = d.teacher_id '
          'LEFT JOIN teachers sub ON sub.id = d.substitute_teacher_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(d.room_id, c.room_id) '
          'WHERE 1 = 1 $filter'
          'ORDER BY d.start_minutes, l.sort_order, c.sort_order',
          variables: [
            Variable<String>(date),
            Variable<int>(weekday),
            Variable<String>(date),
            Variable<String>(date),
            Variable<String>(date),
            if (studentId != null) ...[
              Variable<String>(studentId),
              Variable<String>(studentId),
            ],
            ...variables,
          ],
          readsFrom: {
            db.classPeriods,
            db.classSessions,
            db.schoolClasses,
            db.levels,
            db.subjects,
            db.teachers,
            db.rooms,
            db.classAttendance,
            db.classStudents,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassDayItem(
                classId: row.read<String>('class_id'),
                className:
                    '${row.read<String>('level_name')} - '
                    '${row.read<String>('class_name')}',
                date: date,
                startMinutes: row.read<int>('start_minutes'),
                endMinutes: row.read<int>('end_minutes'),
                subjectName: row.read<String?>('subject_name') ?? '',
                teacherId: row.read<String>('teacher_id'),
                teacherName: row.read<String?>('teacher_name') ?? '',
                status: row.read<String>('status'),
                closed: row.read<int?>('closed_at') != null,
                present: row.read<int>('present'),
                absent: row.read<int>('absent'),
                rosterSize: row.read<int>('roster_size'),
                periodId: row.read<String?>('period_id'),
                sessionId: row.read<String?>('session_id'),
                roomName: row.read<String?>('room_name'),
                substituteId: row.read<String?>('substitute_teacher_id'),
                substituteName: row.read<String?>('substitute_name'),
                myStatus: switch (row.read<String?>('my_status')) {
                  null => null,
                  final code => AttendanceStatus.fromCode(code),
                },
                myLateMinutes: row.read<int?>('my_late') ?? 0,
              ),
          ],
        );
  }
}
