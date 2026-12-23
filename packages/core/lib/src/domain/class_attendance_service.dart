import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'attendance_service.dart';
import 'card_scan.dart';
import 'catalog_service.dart';
import 'class_payout_service.dart';
import 'class_service.dart';
import 'date_key.dart';
import 'enums.dart';
import 'group_sql.dart';
import 'sms_event_service.dart';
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

/// حصة قسم جارية (أو قادمة ضمن هامش الماسح) وجدها الماسح لتلميذ أو أستاذ.
class ClassScanSlot {
  const ClassScanSlot({
    required this.classId,
    required this.className,
    required this.subjectName,
    required this.date,
    required this.startMinutes,
    required this.endMinutes,
    required this.distance,
    this.periodId,
    this.sessionId,
    this.roomName,
    this.attended = false,
  });

  final String classId;
  final String className;
  final String subjectName;
  final String date;
  final int startMinutes;
  final int endMinutes;

  /// البعد بالدقائق بين الآن وبداية الحصة (للمفاضلة مع حصص الأفواج).
  final int distance;

  /// خانة الجدول الأسبوعي (فارغة للحصة التعويضية).
  final String? periodId;

  /// الحصة إن كانت موجودة؛ فارغة إن لم تُنشأ بعد لخانة [periodId].
  final String? sessionId;
  final String? roomName;

  /// هل سُجّل حضور صاحب الرمز فيها من قبل؟
  final bool attended;
}

/// ما سجّله الماسح في حصة قسم.
class ClassScanMark {
  const ClassScanMark({
    required this.sessionId,
    required this.alreadyPresent,
    required this.lateMinutes,
    this.created = false,
  });

  final String sessionId;
  final bool alreadyPresent;
  final int lateMinutes;

  /// هل أُنشئت الحصة عند هذا المسح؟
  final bool created;
}

/// حصة قسم أُغلقت تلقائياً ومن غُيّب فيها.
class ClosedClassSession {
  const ClosedClassSession(this.sessionId, this.absentStudentIds);

  final String sessionId;
  final List<String> absentStudentIds;
}

/// حضور تلاميذ أقسام المدرسة الخاصة حصةً حصة.
class ClassAttendanceService {
  ClassAttendanceService(this.db, this.writer)
    : sms = SmsEventService(db, writer);

  final AppDatabase db;
  final SyncWriter writer;
  final SmsEventService sms;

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

  /// يسجّل حضور تلميذ في الحصة. تصحيح غياب بعد الإغلاق يلغي تنبيه الغياب إن لم يُرسل بعد.
  Future<void> mark(
    String sessionId,
    String studentId,
    AttendanceStatus status,
  ) async {
    final id = StableId.classAttendance(sessionId, studentId);
    // القراءة قبل الكتابة: تنبيه غياب مؤجل يُلغى إن لم يعد غائباً.
    final pending = status == AttendanceStatus.absent
        ? null
        : await sms.pendingClassAbsence(
            sessionId: sessionId,
            studentId: studentId,
          );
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
    if (pending != null) await sms.cancelQueued(pending);
  }

  /// يسجّل الحالة نفسها لكل من لم يُسجَّل حضوره بعد.
  Future<int> markRest(String sessionId, AttendanceStatus status) =>
      writer.runUndoGroup('تسجيل حضور القسم', () {
        return db.transaction(() async {
          final result = await _writeMany(sessionId, [
            for (final item in await watchRoster(sessionId).first)
              if (item.status == null) item.studentId,
          ], status);
          return result.recorded;
        });
      });

  /// يسجّل الحالة نفسها لعدة تلاميذ من القسم دفعة واحدة: كلهم أو لا أحد، وتراجع واحد عنهم. حضور
  /// الأقسام بلا وقت دخول. ومن خرج من القسم بعد تحديده يُتجاوز.
  Future<BatchMarkResult> markMany(
    String sessionId,
    Iterable<String> studentIds,
    AttendanceStatus status,
  ) => writer.runUndoGroup('تسجيل حضور القسم', () {
    return db.transaction(() async {
      await _checkOpen(sessionId);
      final roster = {
        for (final item in await watchRoster(sessionId).first) item.studentId,
      };
      final wanted = studentIds.toSet();
      final result = await _writeMany(
        sessionId,
        wanted.where(roster.contains),
        status,
      );
      return BatchMarkResult(
        recorded: result.recorded,
        unchanged: result.unchanged,
        missing: wanted.difference(roster).length,
      );
    });
  });

  /// مسح بطاقة تلميذ من ورقة حضور القسم: يُسجَّل حاضراً (بلا وقت، ولا يُحسب تأخراً: الأستاذ قد يمسح
  /// بعد دخولهم). لا يُكتب شيء لمن ليس من القسم.
  Future<CardScanResult> scanCard(String sessionId, String code) async {
    final owner = await CardOwner.find(db, code);
    final studentId = owner.studentId;
    if (studentId == null) return CardScanResult(owner.outcome!);
    return writer.runUndoGroup('مسح بطاقة تلميذ', () {
      return db.transaction(() async {
        await _checkOpen(sessionId);
        final inClass = (await watchRoster(
          sessionId,
        ).first).any((item) => item.studentId == studentId);
        final result = inClass
            ? await _writeMany(
                sessionId,
                [studentId],
                AttendanceStatus.present,
                method: AttendanceMethod.qr,
              )
            : null;
        return CardScanResult(
          result == null
              ? CardScanOutcome.notInSession
              : result.recorded == 0
              ? CardScanOutcome.alreadyPresent
              : CardScanOutcome.present,
          studentId: studentId,
          name: owner.name,
        );
      });
    });
  }

  /// حصة ملغاة أو محذوفة لا يُسجَّل فيها.
  Future<void> _checkOpen(String sessionId) async {
    final session =
        await (db.select(db.classSessions)
              ..where((s) => s.id.equals(sessionId) & s.deletedAt.isNull()))
            .getSingleOrNull();
    if (session == null) {
      throw ValidationException.field('attendance', 'الحصة غير موجودة');
    }
    if (session.status == 'cancelled') {
      throw ValidationException.field('attendance', 'الحصة ملغاة');
    }
  }

  /// يكتب [status] لكل [studentIds] (وهم من القسم) داخل معاملة المستدعي، بقراءة واحدة لما سُجّل
  /// ولرسائل الغياب المؤجلة.
  Future<BatchMarkResult> _writeMany(
    String sessionId,
    Iterable<String> studentIds,
    AttendanceStatus status, {
    AttendanceMethod? method,
  }) async {
    final current = {
      for (final row
          in await (db.select(db.classAttendance)..where(
                (a) => a.sessionId.equals(sessionId) & a.deletedAt.isNull(),
              ))
              .get())
        row.id: row.status,
    };
    final markedBy = writer.actor().userId;
    final written = <String>{};
    var unchanged = 0;
    for (final studentId in studentIds) {
      final id = StableId.classAttendance(sessionId, studentId);
      if (current[id] == status.code) {
        unchanged++;
        continue;
      }
      await writer.save(
        db.classAttendance,
        ClassAttendanceCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          sessionId: sessionId,
          studentId: studentId,
          status: status.code,
          method: method == null ? const Value.absent() : Value(method.code),
          markedBy: Value(markedBy),
        ),
        key: {'id': id},
      );
      written.add(studentId);
    }
    if (written.isNotEmpty && status != AttendanceStatus.absent) {
      final keys = {
        for (final studentId in written)
          SmsEventService.classAbsentKey(sessionId, studentId),
      };
      final pending =
          await (db.select(db.smsQueue)..where(
                (m) =>
                    m.eventKey.like(
                      '${SmsEventService.classAbsentKey(sessionId, '')}%',
                    ) &
                    m.status.equals(SmsStatus.pending.code),
              ))
              .get();
      for (final message in pending) {
        if (keys.contains(message.eventKey)) await sms.cancelQueued(message);
      }
    }
    return BatchMarkResult(recorded: written.length, unchanged: unchanged);
  }

  /// يمحو تسجيل حضور تلميذ (ويُلغى تنبيه غيابه إن لم يُرسل بعد).
  Future<void> clear(String sessionId, String studentId) async {
    final pending = await sms.pendingClassAbsence(
      sessionId: sessionId,
      studentId: studentId,
    );
    await writer.softDelete(
      db.classAttendance,
      key: {'id': StableId.classAttendance(sessionId, studentId)},
    );
    if (pending != null) await sms.cancelQueued(pending);
  }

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

  // ---------------------------------------------------------------------------
  // الماسح (§4.13)
  // ---------------------------------------------------------------------------

  /// حصة القسم الجارية الآن (أو القادمة ضمن [marginMinutes]) لتلميذ في أحد أقسامه النشطة.
  ///
  /// يُفضَّل ما لم يُسجَّل حضوره فيه، ثم الأقرب بدايةً. لا يُنشئ شيئاً.
  Future<ClassScanSlot?> currentForStudent(
    String studentId,
    DateTime now, {
    required int marginMinutes,
  }) => _current(
    now,
    marginMinutes: marginMinutes,
    sessionOwner:
        'JOIN class_students cs ON cs.class_id = c.id AND cs.student_id = ? '
        'AND cs.deleted_at IS NULL AND cs.left_at IS NULL',
    periodOwner:
        'JOIN class_students cs ON cs.class_id = c.id AND cs.student_id = ? '
        'AND cs.deleted_at IS NULL AND cs.left_at IS NULL',
    attended:
        'EXISTS (SELECT 1 FROM class_attendance a WHERE a.session_id = se.id '
        "AND a.student_id = ? AND a.status = 'present' "
        'AND a.deleted_at IS NULL)',
    ownerId: studentId,
  );

  /// حصة القسم الجارية الآن لأستاذ (أستاذها أو البديل فيها).
  Future<ClassScanSlot?> currentForTeacher(
    String teacherId,
    DateTime now, {
    required int marginMinutes,
  }) => _current(
    now,
    marginMinutes: marginMinutes,
    sessionOwner: '',
    sessionWhere: ' AND COALESCE(se.substitute_teacher_id, se.teacher_id) = ?',
    periodOwner: '',
    periodWhere: ' AND p.teacher_id = ?',
    attended: "se.teacher_status IN ('present', 'late')",
    ownerId: teacherId,
  );

  Future<ClassScanSlot?> _current(
    DateTime now, {
    required int marginMinutes,
    required String sessionOwner,
    required String periodOwner,
    required String attended,
    required String ownerId,
    String sessionWhere = '',
    String periodWhere = '',
  }) async {
    final today = DateKey.of(now);
    final minutes = DateKey.minutesOf(now);
    final attendedUsesOwner = attended.contains('?');
    final rows = await db
        .customSelect(
          'SELECT se.id AS session_id, se.period_id, c.id AS class_id, '
          'c.name AS class_name, se.start_minutes, se.end_minutes, '
          '${GroupSql.subjectLabel} AS subject_name, r.name AS room_name, '
          '($attended) AS attended '
          'FROM class_sessions se '
          'JOIN school_classes c ON c.id = se.class_id '
          'AND c.deleted_at IS NULL AND c.archived_at IS NULL '
          '$sessionOwner '
          'JOIN subjects sub ON sub.id = se.subject_id '
          'LEFT JOIN class_periods p ON p.id = se.period_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(p.room_id, c.room_id) '
          'WHERE se.deleted_at IS NULL AND se.date = ? '
          "AND se.status <> 'cancelled' "
          'AND se.start_minutes - ? <= ? AND se.end_minutes >= ?$sessionWhere '
          'UNION ALL '
          'SELECT NULL, p.id, c.id, c.name, p.start_minutes, p.end_minutes, '
          '${GroupSql.subjectLabel}, r.name, 0 '
          'FROM class_periods p '
          'JOIN school_classes c ON c.id = p.class_id '
          'AND c.deleted_at IS NULL AND c.archived_at IS NULL '
          '$periodOwner '
          'JOIN subjects sub ON sub.id = p.subject_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(p.room_id, c.room_id) '
          'WHERE p.deleted_at IS NULL AND p.weekday = ? '
          'AND p.start_minutes - ? <= ? AND p.end_minutes >= ?$periodWhere '
          'AND NOT EXISTS (SELECT 1 FROM class_sessions x '
          'WHERE x.period_id = p.id AND x.date = ? AND x.deleted_at IS NULL)',
          variables: [
            if (attendedUsesOwner) Variable<String>(ownerId),
            if (sessionOwner.isNotEmpty) Variable<String>(ownerId),
            Variable<String>(today),
            Variable<int>(marginMinutes),
            Variable<int>(minutes),
            Variable<int>(minutes),
            if (sessionWhere.isNotEmpty) Variable<String>(ownerId),
            if (periodOwner.isNotEmpty) Variable<String>(ownerId),
            Variable<int>(now.weekday),
            Variable<int>(marginMinutes),
            Variable<int>(minutes),
            Variable<int>(minutes),
            if (periodWhere.isNotEmpty) Variable<String>(ownerId),
            Variable<String>(today),
          ],
          readsFrom: {
            db.classSessions,
            db.classPeriods,
            db.schoolClasses,
            db.classStudents,
            db.classAttendance,
            db.subjects,
            db.rooms,
          },
        )
        .get();
    if (rows.isEmpty) return null;
    final slots =
        [
          for (final row in rows)
            ClassScanSlot(
              classId: row.read<String>('class_id'),
              className: row.read<String>('class_name'),
              subjectName: row.read<String>('subject_name'),
              date: today,
              startMinutes: row.read<int>('start_minutes'),
              endMinutes: row.read<int>('end_minutes'),
              distance: (row.read<int>('start_minutes') - minutes).abs(),
              periodId: row.read<String?>('period_id'),
              sessionId: row.read<String?>('session_id'),
              roomName: row.read<String?>('room_name'),
              attended: row.read<int>('attended') != 0,
            ),
        ]..sort((a, b) {
          if (a.attended != b.attended) return a.attended ? 1 : -1;
          final byDistance = a.distance.compareTo(b.distance);
          if (byDistance != 0) return byDistance;
          return a.className.compareTo(b.className);
        });
    return slots.first;
  }

  Future<({String id, bool created})> _open(ClassScanSlot slot) async {
    final existing = slot.sessionId;
    if (existing != null) return (id: existing, created: false);
    final id = await sessionFor(slot.periodId!, slot.date);
    return (id: id, created: true);
  }

  static int _late(DateTime now, int start, int graceMinutes) {
    final late = DateKey.minutesOf(now) - start;
    return late > graceMinutes ? late : 0;
  }

  /// يسجّل تلميذاً حاضراً بالمسح في [slot]. المسح المكرر لا يغيّر شيئاً.
  Future<ClassScanMark> scanStudent(
    ClassScanSlot slot,
    String studentId,
    DateTime now, {
    required int graceMinutes,
  }) async {
    final session = await _open(slot);
    final id = StableId.classAttendance(session.id, studentId);
    final existing = await (db.select(
      db.classAttendance,
    )..where((a) => a.id.equals(id))).getSingleOrNull();
    final row = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(session.id))).getSingle();
    if (existing != null &&
        existing.deletedAt == null &&
        existing.status == AttendanceStatus.present.code) {
      return ClassScanMark(
        sessionId: session.id,
        alreadyPresent: true,
        lateMinutes: existing.lateMinutes,
      );
    }
    final late = _late(now, slot.startMinutes, graceMinutes);
    final pending = await sms.pendingClassAbsence(
      sessionId: session.id,
      studentId: studentId,
    );
    await writer.save(
      db.classAttendance,
      ClassAttendanceCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        sessionId: session.id,
        studentId: studentId,
        status: AttendanceStatus.present.code,
        method: Value(AttendanceMethod.qr.code),
        markedBy: Value(writer.actor().userId),
        lateMinutes: Value(late),
      ),
      key: {'id': id},
    );
    if (row.heldAt == null) {
      await writer.patch(
        db.classSessions,
        key: {'id': session.id},
        values: {'held_at': writer.now()},
      );
    }
    if (pending != null) await sms.cancelQueued(pending);
    if (late > 0) {
      await sms.classLate(
        sessionId: session.id,
        studentId: studentId,
        minutes: late,
      );
    }
    return ClassScanMark(
      sessionId: session.id,
      alreadyPresent: false,
      lateMinutes: late,
      created: session.created,
    );
  }

  /// يسجّل دخول الأستاذ إلى [slot]: حاضر أو متأخر بحسب مهلة السماح، وتُعتمد الحصة منعقدة.
  ///
  /// البديل يبقى «بديلاً». المسح بعد تسجيل حضوره لا يغيّر شيئاً.
  Future<ClassScanMark> scanTeacher(
    ClassScanSlot slot,
    String teacherId,
    DateTime now, {
    required int graceMinutes,
  }) async {
    final session = await _open(slot);
    final row = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(session.id))).getSingle();
    final marked =
        row.teacherStatus == 'present' ||
        row.teacherStatus == 'late' ||
        (row.teacherStatus == 'substitute' && row.heldAt != null);
    if (marked) {
      return ClassScanMark(
        sessionId: session.id,
        alreadyPresent: true,
        lateMinutes: row.teacherLateMinutes,
      );
    }
    final late = _late(now, slot.startMinutes, graceMinutes);
    final substitute = row.substituteTeacherId == teacherId;
    await writer.patch(
      db.classSessions,
      key: {'id': session.id},
      values: {
        if (!substitute) 'teacher_status': late > 0 ? 'late' : 'present',
        'teacher_late_minutes': late,
        'held_at': row.heldAt ?? writer.now(),
      },
    );
    return ClassScanMark(
      sessionId: session.id,
      alreadyPresent: false,
      lateMinutes: late,
      created: session.created,
    );
  }

  /// يسجّل حالة أستاذ الحصة يدوياً: حاضر، متأخر بدقائق، غائب، غائب برخصة، أو عوّضه أستاذ آخر.
  /// الحضور والتأخر والتعويض تعتمد انعقاد الحصة؛ الغياب يلغي الاعتماد إن لم يحضر تلاميذ.
  Future<void> setTeacherStatus(
    String sessionId,
    ClassTeacherStatus status, {
    int lateMinutes = 0,
    String? substituteId,
  }) async {
    final row = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(sessionId))).getSingle();
    if (status == ClassTeacherStatus.late && lateMinutes <= 0) {
      throw ValidationException.field('lateMinutes', 'اكتب دقائق التأخر');
    }
    if (status == ClassTeacherStatus.substitute &&
        (substituteId == null || substituteId == row.teacherId)) {
      throw ValidationException.field('substitute', 'اختر الأستاذ البديل');
    }
    final held =
        status == ClassTeacherStatus.present ||
        status == ClassTeacherStatus.late ||
        status == ClassTeacherStatus.substitute;
    await writer.patch(
      db.classSessions,
      key: {'id': sessionId},
      values: {
        'teacher_status': status.code,
        'teacher_late_minutes': status == ClassTeacherStatus.late
            ? lateMinutes
            : 0,
        'substitute_teacher_id': status == ClassTeacherStatus.substitute
            ? substituteId
            : null,
        if (held && row.heldAt == null) 'held_at': writer.now(),
      },
    );
  }

  /// «انعقدت الحصة»: يعتمدها لأجر الأستاذ ولو لم يحضر تلاميذ.
  Future<void> markHeld(String sessionId) => writer.patch(
    db.classSessions,
    key: {'id': sessionId},
    values: {'held_at': writer.now()},
  );

  /// يغلق حصص الأقسام المنتهية ([now] بعد نهايتها) ولم تُغلق: كل تلميذ في قائمتها بلا تسجيل
  /// يصير غائباً (`auto`)، ثم تُغلق. لا تُنشأ حصص لخانات لم يُسجَّل فيها شيء (يوم عطلة أو ماسح
  /// متوقف)، فلا يُغيَّب قسم كامل خطأً. آمن عند التكرار.
  Future<List<ClosedClassSession>> closeDueSessions(DateTime now) async {
    final today = DateKey.of(now);
    final minutes = DateKey.minutesOf(now);
    final due = await db
        .customSelect(
          'SELECT se.id FROM class_sessions se '
          'JOIN school_classes c ON c.id = se.class_id '
          'WHERE se.deleted_at IS NULL AND se.closed_at IS NULL '
          "AND se.status <> 'cancelled' AND c.deleted_at IS NULL "
          'AND (se.date < ? OR (se.date = ? AND se.end_minutes <= ?)) '
          'ORDER BY se.date, se.start_minutes, se.id',
          variables: [
            Variable<String>(today),
            Variable<String>(today),
            Variable<int>(minutes),
          ],
          readsFrom: {db.classSessions, db.schoolClasses},
        )
        .get();
    final closed = <ClosedClassSession>[];
    for (final row in due) {
      final id = row.read<String>('id');
      final absent = await db.transaction(() async {
        final session = await (db.select(
          db.classSessions,
        )..where((s) => s.id.equals(id))).getSingle();
        if (session.closedAt != null || session.status == 'cancelled') {
          return null;
        }
        final roster = await watchRoster(id).first;
        final unmarked = [
          for (final item in roster)
            if (item.status == null) item.studentId,
        ];
        for (final studentId in unmarked) {
          final attendanceId = StableId.classAttendance(id, studentId);
          await writer.save(
            db.classAttendance,
            ClassAttendanceCompanion.insert(
              id: attendanceId,
              createdAt: 0,
              updatedAt: 0,
              sessionId: id,
              studentId: studentId,
              status: AttendanceStatus.absent.code,
              method: Value(AttendanceMethod.auto.code),
            ),
            key: {'id': attendanceId},
          );
        }
        await writer.patch(
          db.classSessions,
          key: {'id': id},
          values: {'closed_at': writer.now()},
        );
        await sms.classAbsent(sessionId: id, studentIds: unmarked);
        return unmarked;
      });
      if (absent != null) closed.add(ClosedClassSession(id, absent));
    }
    return closed;
  }

  // ---------------------------------------------------------------------------
  // إلغاء الحصص والحصص التعويضية
  // ---------------------------------------------------------------------------

  /// حصة القسم وتتحدث عند تغيّرها.
  Stream<ClassSessionRow?> watchSession(String sessionId) => (db.select(
    db.classSessions,
  )..where((s) => s.id.equals(sessionId))).watchSingleOrNull();

  /// يلغي حصة القسم ليومها ويخبر الأولياء (لا تُحسب في الحضور ولا في أجر الأستاذ).
  Future<void> cancelSession(String sessionId) async {
    final row = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(sessionId))).getSingle();
    if (row.status == 'cancelled') return;
    if (row.closedAt != null) {
      throw ValidationException.field(
        'session',
        'الحصة أُغلقت بعد انعقادها، فلا تُلغى',
      );
    }
    await writer.runUndoGroup('إلغاء حصة القسم', () async {
      await writer.patch(
        db.classSessions,
        key: {'id': sessionId},
        values: {'status': 'cancelled'},
      );
      await sms.classScheduleChange(sessionId);
    });
  }

  /// يعيد حصة ملغاة كما كانت (عادية أو تعويضية) ويخبر الأولياء.
  Future<void> restoreSession(String sessionId) async {
    final row = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(sessionId))).getSingle();
    if (row.status != 'cancelled') return;
    await writer.runUndoGroup('استعادة حصة القسم', () async {
      await writer.patch(
        db.classSessions,
        key: {'id': sessionId},
        values: {'status': row.periodId == null ? 'makeup' : 'normal'},
      );
      await sms.classScheduleChange(sessionId);
    });
  }

  /// يضيف حصة تعويضية للقسم (بلا خانة أسبوعية) ويخبر الأولياء بموعدها.
  Future<String> addMakeup({
    required String classId,
    required String date,
    required int startMinutes,
    required int endMinutes,
    required String subjectId,
    required String teacherId,
  }) async {
    final errors = <String, String>{};
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      errors['date'] = 'اختر التاريخ';
    } else if (!ClassService.studyWeekdays.contains(DateKey.weekday(date))) {
      errors['date'] = 'الجمعة والسبت عطلة، اختر يوماً من الأحد إلى الخميس';
    }
    if (endMinutes <= startMinutes) errors['time'] = 'وقت النهاية بعد البداية';
    if (subjectId.isEmpty) errors['subject'] = 'اختر المادة';
    if (teacherId.isEmpty) errors['teacher'] = 'اختر الأستاذ';
    if (errors.isNotEmpty) throw ValidationException(errors);
    final id = writer.newId();
    await writer.runUndoGroup('حصة تعويضية للقسم', () async {
      await writer.save(
        db.classSessions,
        ClassSessionsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          classId: classId,
          date: date,
          startMinutes: startMinutes,
          endMinutes: endMinutes,
          subjectId: subjectId,
          teacherId: teacherId,
          status: const Value('makeup'),
        ),
        key: {'id': id},
      );
      await sms.classScheduleChange(id);
    });
    return id;
  }

  /// الحصص التعويضية والملغاة للقسم من [fromDate] فصاعداً، الأقرب أولاً.
  Stream<List<ClassSessionRow>> watchChanges(String classId, String fromDate) =>
      (db.select(db.classSessions)
            ..where(
              (s) =>
                  s.classId.equals(classId) &
                  s.deletedAt.isNull() &
                  s.date.isBiggerOrEqualValue(fromDate) &
                  s.status.isIn(const ['makeup', 'cancelled']),
            )
            ..orderBy([
              (s) => OrderingTerm(expression: s.date),
              (s) => OrderingTerm(expression: s.startMinutes),
            ]))
          .watch();
}
