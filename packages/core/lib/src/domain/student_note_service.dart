import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'sms_event_service.dart';

/// نوع ملاحظة الأستاذ لولي الأمر.
enum StudentNoteKind {
  study('study', 'الدراسة'),
  behavior('behavior', 'السلوك'),
  praise('praise', 'ثناء'),
  homework('homework', 'الواجبات'),
  other('other', 'أخرى');

  const StudentNoteKind(this.code, this.label);

  final String code;
  final String label;

  static StudentNoteKind of(String code) => values.firstWhere(
    (kind) => kind.code == code,
    orElse: () => StudentNoteKind.other,
  );
}

/// ملاحظة بأسماء من يخصّهم.
class StudentNoteItem {
  const StudentNoteItem({
    required this.row,
    required this.studentName,
    required this.teacherName,
    required this.context,
  });

  final StudentNoteRow row;
  final String studentName;
  final String teacherName;

  /// القسم أو المادة التي كُتبت فيها الملاحظة (قد يكون فارغاً).
  final String context;

  String get id => row.id;
  StudentNoteKind get kind => StudentNoteKind.of(row.kind);
  bool get hidden => row.hiddenAt != null;
  bool get read => row.readAt != null;
}

/// ملاحظات الأساتذة لأولياء الأمور (NEXT_PLAN §4.16): الأستاذ يكتب عن تلميذ يدرّسه فتصل فوراً
/// دون موافقة، والإدارة تراقب بعد الإرسال وتُخفي ما لا يصلح. الخادم يفرض القيود نفسها (RLS والحارس).
class StudentNoteService {
  StudentNoteService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const maxLength = 500;
  static const dailyLimit = 25;

  static const _select =
      'SELECT n.*, s.first_name || \' \' || s.last_name AS student_name, '
      't.name AS teacher_name, '
      "COALESCE(l.name || ' - ' || c.name, sub.name, '') AS context "
      'FROM student_notes n '
      'JOIN students s ON s.id = n.student_id '
      'JOIN teachers t ON t.id = n.teacher_id '
      'LEFT JOIN school_classes c ON c.id = n.class_id '
      'LEFT JOIN levels l ON l.id = c.level_id '
      'LEFT JOIN groups g ON g.id = n.group_id '
      'LEFT JOIN subjects sub ON sub.id = g.subject_id '
      'WHERE n.deleted_at IS NULL';

  Set<ResultSetImplementation<dynamic, dynamic>> get _reads => {
    db.studentNotes,
    db.students,
    db.teachers,
    db.schoolClasses,
    db.levels,
    db.groups,
    db.subjects,
  };

  StudentNoteItem _item(QueryRow row) => StudentNoteItem(
    row: db.studentNotes.map(row.data),
    studentName: row.read<String>('student_name'),
    teacherName: row.read<String>('teacher_name'),
    context: row.read<String>('context'),
  );

  Stream<List<StudentNoteItem>> _watch(
    String where,
    List<Variable<Object>> variables,
  ) => db
      .customSelect(
        '$_select $where ORDER BY n.created_at DESC, n.id',
        variables: variables,
        readsFrom: _reads,
      )
      .watch()
      .map((rows) => [for (final row in rows) _item(row)]);

  /// كل الملاحظات للإدارة (المخفية معها، بعلامتها).
  Stream<List<StudentNoteItem>> watchAll() => _watch('', const []);

  /// ملاحظات التلميذ التي تصل وليّه (غير المخفية).
  Stream<List<StudentNoteItem>> watchForStudent(String studentId) => _watch(
    'AND n.student_id = ? AND n.hidden_at IS NULL',
    [Variable<String>(studentId)],
  );

  /// ما كتبه الأستاذ (عن تلميذ واحد إن حُدِّد).
  Stream<List<StudentNoteItem>> watchByTeacher(
    String teacherId, {
    String? studentId,
  }) => studentId == null
      ? _watch('AND n.teacher_id = ?', [Variable<String>(teacherId)])
      : _watch('AND n.teacher_id = ? AND n.student_id = ?', [
          Variable<String>(teacherId),
          Variable<String>(studentId),
        ]);

  /// عدد ما لم يقرأه الوليّ من ملاحظات التلميذ.
  Stream<int> watchUnread(String studentId) => db
      .customSelect(
        'SELECT COUNT(*) AS c FROM student_notes WHERE deleted_at IS NULL '
        'AND hidden_at IS NULL AND read_at IS NULL AND student_id = ?',
        variables: [Variable<String>(studentId)],
        readsFrom: {db.studentNotes},
      )
      .watchSingle()
      .map((row) => row.read<int>('c'));

  /// الأستاذ يدرّس التلميذ الآن: في فوج له أو في قسم له فيه حصة.
  Future<bool> teaches(String teacherId, String studentId) async {
    final row = await db
        .customSelect(
          'SELECT EXISTS (SELECT 1 FROM group_students gs '
          'JOIN groups g ON g.id = gs.group_id WHERE gs.student_id = ? '
          'AND gs.deleted_at IS NULL AND gs.left_at IS NULL '
          'AND g.deleted_at IS NULL AND g.teacher_id = ?) '
          'OR EXISTS (SELECT 1 FROM class_students cs '
          'JOIN class_periods p ON p.class_id = cs.class_id '
          'WHERE cs.student_id = ? AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL AND p.deleted_at IS NULL '
          'AND p.teacher_id = ?) AS ok',
          variables: [
            Variable<String>(studentId),
            Variable<String>(teacherId),
            Variable<String>(studentId),
            Variable<String>(teacherId),
          ],
          readsFrom: {
            db.groupStudents,
            db.groups,
            db.classStudents,
            db.classPeriods,
          },
        )
        .getSingle();
    return row.read<bool>('ok');
  }

  /// ملاحظات الأستاذ في يوم [stamp].
  Future<int> countOnDay(String teacherId, int stamp) async {
    final day = DateTime.fromMillisecondsSinceEpoch(stamp);
    final from = DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;
    final to = DateTime(
      day.year,
      day.month,
      day.day + 1,
    ).millisecondsSinceEpoch;
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS c FROM student_notes WHERE teacher_id = ? '
          'AND created_at >= ? AND created_at < ?',
          variables: [
            Variable<String>(teacherId),
            Variable<int>(from),
            Variable<int>(to),
          ],
          readsFrom: {db.studentNotes},
        )
        .getSingle();
    return row.read<int>('c');
  }

  /// يكتب الأستاذ ملاحظة فتصل الوليّ فوراً (إشعار من الخادم، ورسالة من جهاز الإدارة).
  Future<String> add({
    required String teacherId,
    required String studentId,
    required StudentNoteKind kind,
    required String body,
    String? groupId,
    String? classId,
  }) async {
    final text = body.trim();
    final errors = <String, String>{};
    if (text.isEmpty) {
      errors['body'] = 'اكتب الملاحظة';
    } else if (text.length > maxLength) {
      errors['body'] = 'الملاحظة أطول من $maxLength حرف';
    }
    if (errors.isNotEmpty) throw ValidationException(errors);
    if (!await teaches(teacherId, studentId)) {
      throw ValidationException.field('student', 'لا تكتب إلا عن تلميذ تدرّسه');
    }
    final stamp = writer.now();
    if (await countOnDay(teacherId, stamp) >= dailyLimit) {
      throw ValidationException.field(
        'body',
        'بلغت حد الملاحظات اليومي ($dailyLimit)',
      );
    }
    final id = writer.newId();
    await writer.save(
      db.studentNotes,
      StudentNotesCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        studentId: studentId,
        teacherId: teacherId,
        groupId: Value(groupId),
        classId: Value(classId),
        kind: Value(kind.code),
        body: text,
      ),
      key: {'id': id},
    );
    return id;
  }

  /// الوليّ فتح الملاحظات: كل ما لم يُقرأ من ملاحظات التلميذ يصير مقروءاً.
  Future<int> markAllRead(String studentId) async {
    final unread =
        await (db.select(db.studentNotes)..where(
              (n) =>
                  n.studentId.equals(studentId) &
                  n.readAt.isNull() &
                  n.hiddenAt.isNull() &
                  n.deletedAt.isNull(),
            ))
            .get();
    final stamp = writer.now();
    for (final note in unread) {
      await writer.patch(
        db.studentNotes,
        key: {'id': note.id},
        values: {'read_at': stamp},
      );
    }
    return unread.length;
  }

  /// الإدارة تُخفي الملاحظة عن الوليّ، وتلغي رسالتها إن لم تُرسل بعد.
  Future<void> hide(String noteId) async {
    await writer.runUndoGroup('إخفاء ملاحظة أستاذ', () async {
      await writer.patch(
        db.studentNotes,
        key: {'id': noteId},
        values: {'hidden_at': writer.now()},
      );
    });
    await SmsEventService(db, writer).cancelTeacherNote(noteId);
  }

  /// الإدارة تحذف ملاحظة: لا يراها أستاذها ولا الوليّ، وتُلغى رسالتها إن لم تُرسل بعد.
  Future<void> remove(String noteId) async {
    await writer.runUndoGroup('حذف ملاحظة أستاذ', () async {
      await writer.softDelete(db.studentNotes, key: {'id': noteId});
    });
    await SmsEventService(db, writer).cancelTeacherNote(noteId);
  }

  /// الإدارة تُظهر ملاحظة أخفتها خطأً.
  Future<void> unhide(String noteId) =>
      writer.runUndoGroup('إظهار ملاحظة أستاذ', () async {
        await writer.patch(
          db.studentNotes,
          key: {'id': noteId},
          values: {'hidden_at': null},
        );
      });
}
