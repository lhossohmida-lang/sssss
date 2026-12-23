import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'class_fee_service.dart';
import 'date_key.dart';
import 'dues_service.dart';
import 'existing_students.dart';
import 'schedule_service.dart';
import 'settings_service.dart';
import 'stable_id.dart';

/// قسم من أقسام المدرسة الخاصة مع ما يُعرض عنه في القوائم.
class ClassItem {
  const ClassItem({
    required this.row,
    required this.levelName,
    required this.studentCount,
    required this.periodCount,
    this.roomName,
  });

  final SchoolClassRow row;
  final String levelName;
  final String? roomName;

  /// التلاميذ المنتسبون الآن (دون من غادر).
  final int studentCount;

  /// حصص برنامج الدراسة الأسبوعي.
  final int periodCount;

  String get id => row.id;
  String get name => row.name;

  /// الاسم الكامل للعرض: «1 متوسط - أ».
  String get fullName => '$levelName - ${row.name}';
}

/// حصة أسبوعية في برنامج دراسة القسم.
class ClassPeriodItem {
  const ClassPeriodItem({
    required this.row,
    required this.subjectName,
    required this.teacherName,
    this.roomName,
  });

  final ClassPeriodRow row;
  final String subjectName;
  final String teacherName;
  final String? roomName;

  String get id => row.id;
  int get weekday => row.weekday;
  int get startMinutes => row.startMinutes;
  int get endMinutes => row.endMinutes;

  String get timeText =>
      '${DateKey.formatMinutes(row.startMinutes)} - '
      '${DateKey.formatMinutes(row.endMinutes)}';
}

/// تلميذ منتسب إلى قسم.
class ClassStudentItem {
  const ClassStudentItem({
    required this.studentId,
    required this.name,
    required this.parentPhone,
    required this.joinedAt,
  });

  final String studentId;
  final String name;
  final String parentPhone;
  final int joinedAt;
}

/// أقسام المدرسة الخاصة: السنة الدراسية (المستوى) ← القسم، وبرنامج دراسته
/// الأسبوعي، وتلاميذه.
class ClassService {
  ClassService(
    this.db,
    this.writer,
    this.schedule, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final ScheduleService schedule;
  final DateTime Function() _clock;

  /// أيام الدراسة بترتيب العرض: الأحد إلى الخميس (ترقيم `DateTime.weekday`).
  static const List<int> studyWeekdays = [7, 1, 2, 3, 4];

  /// أيام العطلة الأسبوعية: الجمعة والسبت.
  static const Set<int> offWeekdays = {5, 6};

  static const int maxNameLength = 40;

  // --------------------------------------------------------------------------
  // الأقسام

  /// الأقسام النشطة، مرتبة بالمستوى ثم بالترتيب ثم بالاسم.
  /// [levelId] يحصرها في سنة دراسية واحدة، و[teacherId] في الأقسام التي يدرّس فيها أستاذ.
  Stream<List<ClassItem>> watchAll({String? levelId, String? teacherId}) {
    return db
        .customSelect(
          'SELECT c.*, l.name AS level_name, r.name AS room_name, '
          '(SELECT COUNT(*) FROM class_students cs WHERE cs.class_id = c.id '
          'AND cs.deleted_at IS NULL AND cs.left_at IS NULL) AS student_count, '
          '(SELECT COUNT(*) FROM class_periods p WHERE p.class_id = c.id '
          'AND p.deleted_at IS NULL) AS period_count '
          'FROM school_classes c JOIN levels l ON l.id = c.level_id '
          'LEFT JOIN rooms r ON r.id = c.room_id AND r.deleted_at IS NULL '
          'WHERE c.deleted_at IS NULL AND c.archived_at IS NULL '
          '${levelId == null ? '' : 'AND c.level_id = ? '}'
          '${teacherId == null ? '' : 'AND EXISTS (SELECT 1 FROM class_periods tp WHERE tp.class_id = c.id AND tp.teacher_id = ? AND tp.deleted_at IS NULL) '}'
          'ORDER BY l.sort_order, l.name, c.sort_order, c.name',
          variables: [
            if (levelId != null) Variable<String>(levelId),
            if (teacherId != null) Variable<String>(teacherId),
          ],
          readsFrom: {
            db.schoolClasses,
            db.levels,
            db.rooms,
            db.classStudents,
            db.classPeriods,
          },
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassItem(
                row: db.schoolClasses.map(row.data),
                levelName: row.read<String>('level_name'),
                roomName: row.read<String?>('room_name'),
                studentCount: row.read<int>('student_count'),
                periodCount: row.read<int>('period_count'),
              ),
          ],
        );
  }

  /// قسم واحد بمعرّفه، أو `null` إن حُذف.
  Stream<ClassItem?> watchOne(String classId) => watchAll().map((items) {
    for (final item in items) {
      if (item.id == classId) return item;
    }
    return null;
  });

  /// ينشئ قسماً في سنة دراسية ويعيد معرّفه.
  Future<String> create({
    required String levelId,
    required String name,
    String? roomId,
    int monthlyFee = 0,
    int? registrationFee,
    ClassFeeSchedule feeSchedule = ClassFeeSchedule.monthly,
  }) async {
    final cleanName = await _checkName(levelId, name);
    _checkFee(monthlyFee);
    _checkRegistrationFee(registrationFee);
    final level =
        await (db.select(db.levels)
              ..where((l) => l.id.equals(levelId) & l.deletedAt.isNull()))
            .getSingleOrNull();
    if (level == null) {
      throw ValidationException.field('level', 'اختر السنة الدراسية');
    }
    final order = await db
        .customSelect(
          'SELECT COALESCE(MAX(sort_order), 0) AS last FROM school_classes '
          'WHERE level_id = ? AND deleted_at IS NULL',
          variables: [Variable<String>(levelId)],
          readsFrom: {db.schoolClasses},
        )
        .getSingle();
    final id = writer.newId();
    await writer.runUndoGroup('إضافة القسم $cleanName', () async {
      await writer.save(
        db.schoolClasses,
        SchoolClassesCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          levelId: levelId,
          name: cleanName,
          roomId: Value(roomId),
          sortOrder: Value(order.read<int>('last') + 1),
          monthlyFee: Value(monthlyFee),
          feeSchedule: Value(feeSchedule.code),
          registrationFee: Value(registrationFee),
        ),
        key: {'id': id},
      );
    });
    return id;
  }

  /// يعدّل اسم القسم أو قاعته أو رسومه.
  ///
  /// [registrationFee] الفارغ يعني «حقوق التسجيل المحددة في إعدادات المدرسة»،
  /// و[feeSchedule] الفارغ يُبقي الجدول كما هو.
  Future<void> update(
    String classId, {
    required String name,
    String? roomId,
    required int monthlyFee,
    int? registrationFee,
    ClassFeeSchedule? feeSchedule,
  }) async {
    final current = await _class(classId);
    final cleanName = await _checkName(
      current.levelId,
      name,
      excludeId: classId,
    );
    _checkFee(monthlyFee);
    _checkRegistrationFee(registrationFee);
    await writer.runUndoGroup('تعديل القسم $cleanName', () async {
      await writer.patch(
        db.schoolClasses,
        key: {'id': classId},
        values: {
          'name': cleanName,
          'room_id': roomId,
          'monthly_fee': monthlyFee,
          'registration_fee': registrationFee,
          'fee_schedule': (feeSchedule?.code ?? current.feeSchedule),
        },
      );
    });
  }

  /// يحذف القسم؛ يُرفض ما دام فيه تلاميذ منتسبون.
  Future<void> delete(String classId) async {
    final current = await _class(classId);
    final students = await _activeStudentCount(classId);
    if (students > 0) {
      throw ValidationException.field(
        'class',
        'في القسم $students تلميذ. انقلهم أو أخرجهم أولاً',
      );
    }
    await writer.runUndoGroup('حذف القسم ${current.name}', () async {
      final periods = await (db.select(
        db.classPeriods,
      )..where((p) => p.classId.equals(classId) & p.deletedAt.isNull())).get();
      for (final period in periods) {
        await writer.softDelete(db.classPeriods, key: {'id': period.id});
      }
      await writer.softDelete(db.schoolClasses, key: {'id': classId});
    });
  }

  // --------------------------------------------------------------------------
  // برنامج الدراسة

  /// حصص القسم الأسبوعية مرتبة باليوم (الأحد أولاً) ثم بالوقت.
  Stream<List<ClassPeriodItem>> watchPeriods(String classId) {
    return db
        .customSelect(
          'SELECT p.*, s.name AS subject_name, t.name AS teacher_name, '
          'r.name AS room_name FROM class_periods p '
          'JOIN subjects s ON s.id = p.subject_id '
          'JOIN teachers t ON t.id = p.teacher_id '
          'LEFT JOIN rooms r ON r.id = p.room_id AND r.deleted_at IS NULL '
          'WHERE p.class_id = ? AND p.deleted_at IS NULL '
          'ORDER BY (p.weekday % 7), p.start_minutes',
          variables: [Variable<String>(classId)],
          readsFrom: {db.classPeriods, db.subjects, db.teachers, db.rooms},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassPeriodItem(
                row: db.classPeriods.map(row.data),
                subjectName: row.read<String>('subject_name'),
                teacherName: row.read<String>('teacher_name'),
                roomName: row.read<String?>('room_name'),
              ),
          ],
        );
  }

  /// يضيف حصة أسبوعية للقسم بعد التحقق من اليوم والوقت والتعارضات.
  Future<String> addPeriod({
    required String classId,
    required int weekday,
    required int startMinutes,
    required int endMinutes,
    required String subjectId,
    required String teacherId,
    String? roomId,
  }) async {
    final current = await _class(classId);
    final room = roomId ?? current.roomId;
    await _checkPeriod(
      classId: classId,
      weekday: weekday,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      subjectId: subjectId,
      teacherId: teacherId,
      roomId: room,
    );
    final id = writer.newId();
    await writer.runUndoGroup('إضافة حصة للقسم ${current.name}', () async {
      await writer.save(
        db.classPeriods,
        ClassPeriodsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          classId: classId,
          weekday: weekday,
          startMinutes: startMinutes,
          endMinutes: endMinutes,
          subjectId: subjectId,
          teacherId: teacherId,
          roomId: Value(roomId),
        ),
        key: {'id': id},
      );
    });
    return id;
  }

  /// يعدّل حصة أسبوعية.
  Future<void> updatePeriod(
    String periodId, {
    required int weekday,
    required int startMinutes,
    required int endMinutes,
    required String subjectId,
    required String teacherId,
    String? roomId,
  }) async {
    final period = await _period(periodId);
    final current = await _class(period.classId);
    await _checkPeriod(
      classId: period.classId,
      weekday: weekday,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      subjectId: subjectId,
      teacherId: teacherId,
      roomId: roomId ?? current.roomId,
      excludePeriodId: periodId,
    );
    await writer.runUndoGroup('تعديل حصة القسم ${current.name}', () async {
      await writer.patch(
        db.classPeriods,
        key: {'id': periodId},
        values: {
          'weekday': weekday,
          'start_minutes': startMinutes,
          'end_minutes': endMinutes,
          'subject_id': subjectId,
          'teacher_id': teacherId,
          'room_id': roomId,
        },
      );
    });
  }

  /// يحذف حصة أسبوعية (الحصص التي سُجّل فيها حضور تبقى في السجل).
  Future<void> removePeriod(String periodId) async {
    final period = await _period(periodId);
    final current = await _class(period.classId);
    await writer.runUndoGroup('حذف حصة من القسم ${current.name}', () async {
      await writer.softDelete(db.classPeriods, key: {'id': periodId});
    });
  }

  // --------------------------------------------------------------------------
  // التلاميذ

  /// تلاميذ القسم المنتسبون الآن، مرتبون بالاسم.
  Stream<List<ClassStudentItem>> watchStudents(String classId) {
    return db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, s.parent_phone, '
          'cs.joined_at FROM class_students cs '
          'JOIN students s ON s.id = cs.student_id AND s.deleted_at IS NULL '
          'WHERE cs.class_id = ? AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL ORDER BY s.last_name, s.first_name',
          variables: [Variable<String>(classId)],
          readsFrom: {db.classStudents, db.students},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              ClassStudentItem(
                studentId: row.read<String>('id'),
                name:
                    '${row.read<String>('first_name')} '
                    '${row.read<String>('last_name')}',
                parentPhone: row.read<String>('parent_phone'),
                joinedAt: row.read<int>('joined_at'),
              ),
          ],
        );
  }

  /// القسم الحالي للتلميذ، أو `null`.
  Future<SchoolClassRow?> classOf(String studentId) async {
    final row = await db
        .customSelect(
          'SELECT c.* FROM class_students cs '
          'JOIN school_classes c ON c.id = cs.class_id AND c.deleted_at IS NULL '
          'WHERE cs.student_id = ? AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL LIMIT 1',
          variables: [Variable<String>(studentId)],
          readsFrom: {db.classStudents, db.schoolClasses},
        )
        .getSingleOrNull();
    return row == null ? null : db.schoolClasses.map(row.data);
  }

  /// يضيف تلميذاً إلى القسم. للتلميذ قسم واحد فقط في وقت واحد؛ ومن عاد إلى
  /// قسم غادره يُستأنف سطره القديم بدل سطر جديد.
  Future<void> addStudent(String classId, String studentId) async {
    final result = await addStudents(classId, [studentId]);
    final reason = result.skipped[studentId];
    if (reason != null) throw ValidationException.field('student', reason);
  }

  /// يضيف [studentIds] إلى القسم، مهما كثروا، في معاملة وعملية تراجع واحدة. من تعذّرت إضافته (في هذا
  /// القسم أو في قسم آخر، أو محذوف) لا يوقف الباقين: يأتي في [ExistingStudentsResult.skipped] بسببه.
  Future<ExistingStudentsResult> addStudents(
    String classId,
    Iterable<String> studentIds,
  ) async {
    final target = await _class(classId);
    final wanted = studentIds.toSet();
    // تُقرأ الإعدادات قبل أي كتابة.
    final settings = await SettingsService(db, writer).load();
    final feeAmount = target.registrationFee ?? settings.registrationFee;
    return writer.runUndoGroup(
      wanted.length == 1
          ? 'إضافة تلميذ إلى القسم ${target.name}'
          : 'إضافة تلاميذ إلى القسم ${target.name}',
      () => db.transaction(() async {
        final known = await liveStudents(db, wanted);
        final current = await _currentClasses(wanted);
        final added = <String>[];
        final skipped = <String, String>{};
        for (final studentId in wanted) {
          final inClass = current[studentId];
          if (!known.containsKey(studentId)) {
            skipped[studentId] = missingStudentReason;
            continue;
          }
          if (inClass != null) {
            skipped[studentId] = inClass.id == classId
                ? 'التلميذ في هذا القسم من قبل'
                : 'التلميذ في القسم ${inClass.name}. أخرجه منه أولاً';
            continue;
          }
          final id = StableId.classStudent(classId, studentId);
          await writer.save(
            db.classStudents,
            ClassStudentsCompanion.insert(
              id: id,
              createdAt: 0,
              updatedAt: 0,
              classId: classId,
              studentId: studentId,
              joinedAt: writer.now(),
              leftAt: const Value(null),
            ),
            key: {'id': id},
          );
          added.add(studentId);
        }
        // حقوق التسجيل: مبلغ القسم أو مبلغ إعدادات المدرسة، مرة واحدة في الفترة
        // (تلميذ في فوج دعم وقسم معاً لا يدفعها مرتين). الصفر لا يُنشئ شيئاً.
        if (feeAmount > 0 && added.isNotEmpty) {
          await DuesService(db, writer).ensureRegistrationFees(
            studentIds: added,
            periodKey: settings.feePeriodKey(DateKey.of(_clock())),
            amount: feeAmount,
          );
        }
        return ExistingStudentsResult(added: added, skipped: skipped);
      }),
    );
  }

  /// القسم الحالي لكل من في قسم من [studentIds]: معرّف التلميذ ← قسمه.
  Future<Map<String, ({String id, String name})>> _currentClasses(
    Set<String> studentIds,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT cs.student_id, c.id, c.name FROM class_students cs '
          'JOIN school_classes c ON c.id = cs.class_id AND c.deleted_at IS NULL '
          'WHERE cs.deleted_at IS NULL AND cs.left_at IS NULL '
          'AND cs.student_id IN (SELECT value FROM json_each(?))',
          variables: [idList(studentIds)],
          readsFrom: {db.classStudents, db.schoolClasses},
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('student_id'): (
          id: row.read<String>('id'),
          name: row.read<String>('name'),
        ),
    };
  }

  /// يُخرج التلميذ من القسم (يبقى حضوره ورسومه في السجل).
  Future<void> removeStudent(String classId, String studentId) async {
    final target = await _class(classId);
    final row =
        await (db.select(db.classStudents)..where(
              (cs) =>
                  cs.classId.equals(classId) &
                  cs.studentId.equals(studentId) &
                  cs.deletedAt.isNull() &
                  cs.leftAt.isNull(),
            ))
            .getSingleOrNull();
    if (row == null) return;
    await writer.runUndoGroup('إخراج تلميذ من القسم ${target.name}', () async {
      await writer.patch(
        db.classStudents,
        key: {'id': row.id},
        values: {'left_at': writer.now()},
      );
    });
  }

  // --------------------------------------------------------------------------

  Future<SchoolClassRow> _class(String classId) async {
    final row =
        await (db.select(db.schoolClasses)
              ..where((c) => c.id.equals(classId) & c.deletedAt.isNull()))
            .getSingleOrNull();
    if (row == null) {
      throw ValidationException.field('class', 'القسم غير موجود');
    }
    return row;
  }

  Future<ClassPeriodRow> _period(String periodId) async {
    final row =
        await (db.select(db.classPeriods)
              ..where((p) => p.id.equals(periodId) & p.deletedAt.isNull()))
            .getSingleOrNull();
    if (row == null) {
      throw ValidationException.field('period', 'الحصة غير موجودة');
    }
    return row;
  }

  Future<int> _activeStudentCount(String classId) async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM class_students WHERE class_id = ? '
          'AND deleted_at IS NULL AND left_at IS NULL',
          variables: [Variable<String>(classId)],
          readsFrom: {db.classStudents},
        )
        .getSingle();
    return row.read<int>('n');
  }

  Future<String> _checkName(
    String levelId,
    String name, {
    String? excludeId,
  }) async {
    final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) {
      throw ValidationException.field('name', 'اكتب اسم القسم');
    }
    if (clean.length > maxNameLength) {
      throw ValidationException.field(
        'name',
        'اسم القسم أطول من $maxNameLength حرفاً',
      );
    }
    final same = await db
        .customSelect(
          'SELECT 1 FROM school_classes WHERE level_id = ? AND name = ? '
          'AND deleted_at IS NULL AND archived_at IS NULL'
          '${excludeId == null ? '' : ' AND id <> ?'} LIMIT 1',
          variables: [
            Variable<String>(levelId),
            Variable<String>(clean),
            if (excludeId != null) Variable<String>(excludeId),
          ],
          readsFrom: {db.schoolClasses},
        )
        .getSingleOrNull();
    if (same != null) {
      throw ValidationException.field(
        'name',
        'يوجد قسم بهذا الاسم في السنة نفسها',
      );
    }
    return clean;
  }

  static void _checkFee(int fee) {
    if (fee < 0) {
      throw ValidationException.field('monthlyFee', 'الرسوم لا تكون سالبة');
    }
  }

  static void _checkRegistrationFee(int? fee) {
    if (fee != null && fee < 0) {
      throw ValidationException.field(
        'registrationFee',
        'حقوق التسجيل لا تكون سالبة',
      );
    }
  }

  Future<void> _checkPeriod({
    required String classId,
    required int weekday,
    required int startMinutes,
    required int endMinutes,
    required String subjectId,
    required String teacherId,
    String? roomId,
    String? excludePeriodId,
  }) async {
    if (weekday < 1 || weekday > 7) {
      throw ValidationException.field('weekday', 'اختر يوم الحصة');
    }
    if (offWeekdays.contains(weekday)) {
      throw ValidationException.field(
        'weekday',
        'الجمعة والسبت عطلة، اختر يوماً من الأحد إلى الخميس',
      );
    }
    if (startMinutes < 0 ||
        endMinutes > 24 * 60 ||
        endMinutes <= startMinutes) {
      throw ValidationException.field(
        'time',
        'وقت نهاية الحصة يجب أن يكون بعد بدايتها',
      );
    }
    if (subjectId.isEmpty) {
      throw ValidationException.field('subject', 'اختر المادة');
    }
    if (teacherId.isEmpty) {
      throw ValidationException.field('teacher', 'اختر الأستاذ');
    }
    final conflicts = await schedule.classPeriodConflicts(
      classId: classId,
      weekday: weekday,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      teacherId: teacherId,
      roomId: roomId,
      excludePeriodId: excludePeriodId,
    );
    if (conflicts.isNotEmpty) {
      throw ValidationException.field('time', conflicts.first.message);
    }
  }
}
