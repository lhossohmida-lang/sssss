import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'card_scan.dart';
import 'catalog_service.dart';
import 'cycle_service.dart';
import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_sql.dart';
import 'payout_service.dart';
import 'settings_service.dart';
import 'sms_event_service.dart';
import 'stable_id.dart';

/// حصة في قائمة يوم، مع عدّادات حضورها.
class DaySession {
  const DaySession({
    required this.session,
    required this.groupNumber,
    required this.subjectName,
    required this.teacherName,
    required this.students,
    required this.present,
    required this.absent,
    required this.excused,
    this.roomName,
  });

  final SessionRow session;
  final int groupNumber;
  final String subjectName;
  final String teacherName;
  final String? roomName;

  /// عدد تلاميذ المجموعة المنتسبين لهذه الحصة.
  final int students;
  final int present;
  final int absent;
  final int excused;

  String get id => session.id;
  bool get cancelled => session.status == SessionStatus.cancelled.code;
  bool get closed => session.closedAt != null;

  /// عدد من لم يُسجَّل لهم شيء بعد.
  int get unmarked => students - present - absent - excused;
}

/// تلميذ في ورقة حضور حصة.
class RosterStudent {
  const RosterStudent({
    required this.studentId,
    required this.name,
    this.status,
    this.method,
    this.guest = false,
    this.enteredAt,
  });

  final String studentId;
  final String name;

  /// وقت دخول الحاضر (بالملي ثانية)، و`null` إن لم يُسجَّل وقت.
  final int? enteredAt;

  /// ضيف الحصة: ليس منتسباً إلى فوجها، حضرها وحدها (تلميذ لمرة واحدة أو تلميذ فوج آخر).
  final bool guest;

  /// حالته المسجَّلة، و`null` إن لم يُسجَّل شيء.
  final AttendanceStatus? status;
  final AttendanceMethod? method;
}

/// ورقة حضور حصة: بياناتها وتلاميذها بحالاتهم.
class SessionRoster {
  const SessionRoster({
    required this.session,
    required this.groupNumber,
    required this.subjectName,
    required this.teacherName,
    required this.students,
  });

  final SessionRow session;
  final int groupNumber;
  final String subjectName;
  final String teacherName;
  final List<RosterStudent> students;

  bool get cancelled => session.status == SessionStatus.cancelled.code;
  bool get closed => session.closedAt != null;

  int count(AttendanceStatus status) =>
      students.where((s) => s.status == status).length;

  int get unmarked => students.where((s) => s.status == null).length;
}

/// ما فعله تسجيل عدة تلاميذ دفعة واحدة.
class BatchMarkResult {
  const BatchMarkResult({
    this.recorded = 0,
    this.unchanged = 0,
    this.excused = 0,
    this.missing = 0,
    this.enteredAt,
  });

  /// من سُجّل له شيء الآن.
  final int recorded;

  /// من كانت حالته هي نفسها فلم يتغيّر.
  final int unchanged;

  /// من غيابه برخصة من الإدارة، فلم يُلمس.
  final int excused;

  /// من لم يعد من تلاميذ الحصة.
  final int missing;

  /// وقت الدخول الذي سُجّل به الحاضرون (بالملي ثانية)، و`null` إن سُجّلوا بلا وقت.
  final int? enteredAt;
}

/// الحضور اليدوي لتلاميذ الحصص، والتغييب التلقائي عند نهايتها.
///
/// «غائب برخصة» يمنحها المدير أو العامل المخوَّل فقط (قرار 44)؛ الخدمة
/// تشترط ذلك صراحةً بوسيط `canExcuse` حتى لا يتجاوزه تطبيق الأستاذ.
class AttendanceService {
  AttendanceService(
    this.db,
    this.writer,
    this.cycles,
    this.dues, {
    SmsEventService? sms,
  }) : sms = sms ?? SmsEventService(db, writer);

  final AppDatabase db;
  final SyncWriter writer;
  final CycleService cycles;
  final DuesService dues;
  final SmsEventService sms;

  late final PayoutService _payouts = PayoutService(db, writer, dues);

  /// نوع إشعار «لم يحضر الأستاذ حصته».
  static const String notifyTeacherAbsent = 'teacher_absent';

  // ---------------------------------------------------------------------------
  // القراءة
  // ---------------------------------------------------------------------------

  /// حصص يوم [date] (غير المحذوفة، وفيها الملغاة) بعدّاداتها، وتتحدث لحظياً.
  /// [teacherId] يحصرها في حصص مجموعات أستاذ (تطبيق الأستاذ).
  Stream<List<DaySession>> watchDay(String date, {String? teacherId}) {
    return db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            db.sessions,
            db.attendance,
            db.groups,
            db.groupStudents,
            db.subjects,
            db.levels,
            db.teachers,
            db.rooms,
          },
        )
        .watch()
        .asyncMap((_) => day(date, teacherId: teacherId));
  }

  Future<List<DaySession>> day(String date, {String? teacherId}) async {
    final rows = await db
        .customSelect(
          'SELECT se.id AS session_id, g.number, ${GroupSql.subjectLabel} AS subject, '
          't.name AS teacher, r.name AS room, '
          '(SELECT COUNT(*) FROM group_students gs WHERE gs.group_id = g.id '
          'AND gs.deleted_at IS NULL AND gs.left_at IS NULL '
          'AND gs.joined_at_cycle_number <= se.cycle_number) AS students, '
          "COALESCE(SUM(a.status = 'present'), 0) AS present, "
          "COALESCE(SUM(a.status = 'absent'), 0) AS absent, "
          "COALESCE(SUM(a.status = 'excused'), 0) AS excused "
          'FROM sessions se '
          'JOIN groups g ON g.id = se.group_id '
          'JOIN subjects sub ON sub.id = g.subject_id '
          'JOIN teachers t ON t.id = g.teacher_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(se.room_id, g.room_id) '
          'LEFT JOIN attendance a ON a.session_id = se.id '
          'AND a.deleted_at IS NULL '
          'WHERE se.date = ? AND se.deleted_at IS NULL AND g.deleted_at IS NULL '
          '${teacherId == null ? '' : 'AND g.teacher_id = ? '}'
          'GROUP BY se.id ORDER BY se.start_minutes, g.number',
          variables: [
            Variable<String>(date),
            if (teacherId != null) Variable<String>(teacherId),
          ],
          readsFrom: {
            db.sessions,
            db.attendance,
            db.groups,
            db.groupStudents,
            db.subjects,
            db.levels,
            db.teachers,
            db.rooms,
          },
        )
        .get();
    if (rows.isEmpty) return const [];
    final sessions = {
      for (final s in await (db.select(
        db.sessions,
      )..where((s) => s.date.equals(date) & s.deletedAt.isNull())).get())
        s.id: s,
    };
    return [
      for (final row in rows)
        DaySession(
          session: sessions[row.read<String>('session_id')]!,
          groupNumber: row.read<int>('number'),
          subjectName: row.read<String>('subject'),
          teacherName: row.read<String>('teacher'),
          roomName: row.read<String?>('room'),
          students: row.read<int>('students'),
          present: row.read<int>('present'),
          absent: row.read<int>('absent'),
          excused: row.read<int>('excused'),
        ),
    ];
  }

  /// ورقة حضور الحصة، وتتحدث لحظياً. `null` إن لم توجد الحصة.
  Stream<SessionRoster?> watchRoster(String sessionId) {
    return db
        .customSelect(
          // نص خاص بالورقة: drift يتشارك البث بين استعلامين بالنص نفسه، فلا يُعتدّ حينها إلا بجداول أولهما.
          'SELECT 1 AS session_roster',
          readsFrom: {
            db.sessions,
            db.attendance,
            db.groupStudents,
            db.students,
            db.groups,
            db.sessionGuests,
          },
        )
        .watch()
        .asyncMap((_) => roster(sessionId));
  }

  Future<SessionRoster?> roster(String sessionId) async {
    final session =
        await (db.select(db.sessions)
              ..where((s) => s.id.equals(sessionId) & s.deletedAt.isNull()))
            .getSingleOrNull();
    if (session == null) return null;
    final info = await db
        .customSelect(
          'SELECT g.number, ${GroupSql.subjectLabel} AS subject, t.name AS teacher '
          'FROM groups g JOIN subjects sub ON sub.id = g.subject_id '
          'JOIN teachers t ON t.id = g.teacher_id WHERE g.id = ?',
          variables: [Variable<String>(session.groupId)],
          readsFrom: {db.groups, db.subjects, db.teachers},
        )
        .getSingle();

    // المنتسبون الحاليون لهذه الدورة، ومن سُجّل له حضور فيها وإن غادر.
    final rows = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, a.status, a.method, '
          'a.scanned_at, '
          'EXISTS (SELECT 1 FROM session_guests sg WHERE sg.student_id = s.id '
          'AND sg.session_id = ? AND sg.deleted_at IS NULL) AS is_guest '
          'FROM students s '
          'LEFT JOIN attendance a ON a.student_id = s.id AND a.session_id = ? '
          'AND a.deleted_at IS NULL '
          'WHERE s.deleted_at IS NULL AND (a.id IS NOT NULL OR EXISTS ('
          'SELECT 1 FROM group_students gs WHERE gs.student_id = s.id '
          'AND gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND gs.left_at IS NULL AND gs.joined_at_cycle_number <= ?) '
          'OR EXISTS (SELECT 1 FROM session_guests sg2 '
          'WHERE sg2.student_id = s.id AND sg2.session_id = ? '
          'AND sg2.deleted_at IS NULL)) '
          'ORDER BY s.last_name, s.first_name, s.id',
          variables: [
            Variable<String>(sessionId),
            Variable<String>(sessionId),
            Variable<String>(session.groupId),
            Variable<int>(session.cycleNumber),
            Variable<String>(sessionId),
          ],
          readsFrom: {
            db.students,
            db.attendance,
            db.groupStudents,
            db.sessionGuests,
          },
        )
        .get();
    return SessionRoster(
      session: session,
      groupNumber: info.read<int>('number'),
      subjectName: info.read<String>('subject'),
      teacherName: info.read<String>('teacher'),
      students: [
        for (final row in rows)
          RosterStudent(
            studentId: row.read<String>('id'),
            name:
                '${row.read<String>('first_name')} '
                '${row.read<String>('last_name')}',
            status: row.read<String?>('status') == null
                ? null
                : AttendanceStatus.fromCode(row.read<String>('status')),
            method: row.read<String?>('method') == null
                ? null
                : AttendanceMethod.fromCode(row.read<String>('method')),
            guest: row.read<int>('is_guest') != 0,
            enteredAt:
                row.read<String?>('status') == AttendanceStatus.present.code
                ? row.read<int?>('scanned_at')
                : null,
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // الكتابة
  // ---------------------------------------------------------------------------

  /// يسجّل حالة [studentId] في [sessionId] يدوياً (أو يغيّرها).
  ///
  /// يسمح بالتصحيح بعد إغلاق الحصة (كتحويل غياب تلقائي إلى «برخصة»). رصيد
  /// الغياب برخصة يُنشأ أو يُحذف تبعاً للحالة.
  ///
  /// وقت دخول الحاضر: [enteredAt] إن أُعطي (ولو كان حاضراً من قبل: تصحيح الوقت)، وإلا فالآن إن
  /// سُجّل أثناء الحصة (من هامش المسح قبل بدايتها إلى نهايتها)، وإلا بقي كما كان: لا يُخترع وقت.
  Future<void> mark({
    required String sessionId,
    required String studentId,
    required AttendanceStatus status,
    bool canExcuse = false,
    DateTime? enteredAt,
  }) async {
    if (status == AttendanceStatus.excused && !canExcuse) {
      throw ValidationException.field(
        'attendance',
        'تسجيل «غائب برخصة» للمدير أو العامل المخوَّل فقط',
      );
    }
    await db.transaction(() async {
      final session = await _openSession(sessionId);
      if (!await _inRoster(session, studentId)) {
        throw ValidationException.field(
          'attendance',
          'التلميذ ليس في هذه الحصة',
        );
      }
      await _write(
        session,
        studentId,
        status,
        enteredAt: enteredAt,
        live: true,
      );
      // تصحيح الإدارة يغيّر ما لم يُسلَّم للأستاذ (R26). الأستاذ لا يكتب الخلاصات.
      if (canExcuse) await _payouts.syncOpenPayouts(session.groupId);
      if (status != AttendanceStatus.absent) {
        await sms.cancelPendingAbsence(
          sessionId: sessionId,
          studentId: studentId,
        );
      }
    });
  }

  /// يكتب حالة [studentId] في حصة مضت قبل استعمال النظام، دون أي رسالة أو
  /// تنبيه، ويُنشئ رصيد الغياب برخصة إن لزم. لا يتحقق من الانتساب (تتحقق
  /// خدمة الحصص السابقة قبل أن تستدعيه).
  Future<void> writeHistorical(
    SessionRow session,
    String studentId,
    AttendanceStatus status,
  ) => _write(session, studentId, status);

  /// يمسح تسجيل التلميذ في حصة (تراجعاً عن خطأ). الحصة المغلقة تُمسح فقط مع [allowClosed]
  /// (للإدارة، R26).
  Future<void> clear({
    required String sessionId,
    required String studentId,
    bool allowClosed = false,
  }) => writer.runUndoGroup('حذف حضور', () {
    return db.transaction(() async {
      final session = await _openSession(sessionId);
      if (session.closedAt != null && !allowClosed) {
        throw ValidationException.field(
          'attendance',
          'الحصة مغلقة: غيّر الحالة بدل مسحها',
        );
      }
      await writer.purge(
        db.attendance,
        key: {'id': StableId.attendance(sessionId, studentId)},
      );
      await dues.syncExcusedCredit(sessionId: sessionId, studentId: studentId);
      if (allowClosed) await _payouts.syncOpenPayouts(session.groupId);
    });
  });

  /// يحذف حضور الحصة كله (للإدارة)، ولو كانت مغلقة، فتعود بلا تسجيل. أرصدة الغياب برخصة تُحذف
  /// معه. يعيد عدد التسجيلات المحذوفة.
  Future<int> clearSession(String sessionId) =>
      writer.runUndoGroup('حذف حضور الحصة', () => _clearSession(sessionId));

  Future<int> _clearSession(String sessionId) {
    return db.transaction(() async {
      final session = await _openSession(sessionId);
      final rows =
          await (db.select(db.attendance)..where(
                (a) => a.sessionId.equals(session.id) & a.deletedAt.isNull(),
              ))
              .get();
      for (final row in rows) {
        await writer.purge(db.attendance, key: {'id': row.id});
        await dues.syncExcusedCredit(
          sessionId: session.id,
          studentId: row.studentId,
        );
      }
      if (rows.isNotEmpty) await _payouts.syncOpenPayouts(session.groupId);
      return rows.length;
    });
  }

  /// يحذف حضور تلميذ واحد في حصة (ولو مغلقة) فتعود خانته بلا تسجيل، كأنه لم يُسجَّل. يعيد `false`
  /// إن لم يكن له حضور فيها.
  Future<bool> clearStudent(String sessionId, String studentId) => writer
      .runUndoGroup('حذف حضور', () => _clearStudent(sessionId, studentId));

  Future<bool> _clearStudent(String sessionId, String studentId) {
    return db.transaction(() async {
      final rows =
          await (db.select(db.attendance)..where(
                (a) =>
                    a.sessionId.equals(sessionId) &
                    a.studentId.equals(studentId) &
                    a.deletedAt.isNull(),
              ))
              .get();
      for (final row in rows) {
        await writer.purge(db.attendance, key: {'id': row.id});
      }
      if (rows.isNotEmpty) {
        await dues.syncExcusedCredit(
          sessionId: sessionId,
          studentId: studentId,
        );
        final session = await (db.select(
          db.sessions,
        )..where((s) => s.id.equals(sessionId))).getSingle();
        await _payouts.syncOpenPayouts(session.groupId);
      }
      return rows.isNotEmpty;
    });
  }

  /// يحذف كل حضور الفوج [groupId] (في الدورة [cycleNumber] وحدها إن أُعطيت، وإلا في كل دوراته)
  /// كأنه لم يكن، مع أرصدة الغياب برخصة. الحصص والمدفوعات تبقى. يعيد عدد ما حُذف.
  Future<int> clearGroup(String groupId, {int? cycleNumber}) =>
      writer.runUndoGroup(
        'حذف حضور الفوج',
        () => _clearGroup(groupId, cycleNumber: cycleNumber),
      );

  Future<int> _clearGroup(String groupId, {int? cycleNumber}) {
    return db.transaction(() async {
      final sessions =
          await (db.select(db.sessions)..where(
                (s) =>
                    s.groupId.equals(groupId) &
                    s.deletedAt.isNull() &
                    (cycleNumber == null
                        ? const Constant(true)
                        : s.cycleNumber.equals(cycleNumber)),
              ))
              .get();
      var count = 0;
      for (final session in sessions) {
        if (session.status == SessionStatus.cancelled.code) continue;
        count += await clearSession(session.id);
      }
      return count;
    });
  }

  /// يسجّل حاضراً كل من لم يُسجَّل له شيء بعد، بوقت دخول هو الآن إن كان أثناء الحصة. يعيد عددهم.
  /// [canExcuse]: من الإدارة، فتُحدَّث خلاصة الأستاذ المفتوحة كما في [markMany].
  Future<int> markAllPresent(String sessionId, {bool canExcuse = false}) =>
      writer.runUndoGroup('تسجيل الكل حاضراً', () {
        return db.transaction(() async {
          final session = await _openSession(sessionId);
          final result = await _writeMany(
            session,
            await _unmarked(session),
            AttendanceStatus.present,
            stamp: writer.now(),
          );
          if (canExcuse && result.recorded > 0) {
            await _payouts.syncOpenPayouts(session.groupId);
          }
          return result.recorded;
        });
      });

  /// يسجّل الحالة نفسها لعدة تلاميذ دفعة واحدة: كلهم أو لا أحد، وتراجع واحد عنهم.
  ///
  /// وقت دخول الحاضرين: [enteredAt] إن اختير (ولو كانوا حاضرين من قبل)، وإلا فالآن إن سُجّلوا أثناء
  /// الحصة، وإلا فبلا وقت. الحاضر من قبل يبقى وقت دخوله الأول، ومن كان بلا وقت يأخذ وقت الآن أثناء الحصة.
  ///
  /// دون [canExcuse] (الأستاذ): من غيابه برخصة لا يُلمس، ولا تسجيل قبل يوم الحصة. ومن خرج من الحصة
  /// بعد تحديده يُتجاوز.
  Future<BatchMarkResult> markMany({
    required String sessionId,
    required Iterable<String> studentIds,
    required AttendanceStatus status,
    bool canExcuse = false,
    DateTime? enteredAt,
  }) async {
    if (status == AttendanceStatus.excused && !canExcuse) {
      throw ValidationException.field(
        'attendance',
        'تسجيل «غائب برخصة» للمدير أو العامل المخوَّل فقط',
      );
    }
    return writer.runUndoGroup('تسجيل حضور عدة تلاميذ', () {
      return db.transaction(() async {
        final session = await _openSession(sessionId);
        final stamp = writer.now();
        if (!canExcuse) _checkDay(session, stamp);
        if (enteredAt != null && DateKey.of(enteredAt) != session.date) {
          throw ValidationException.field(
            'attendance',
            'وقت الدخول في يوم الحصة نفسه',
          );
        }
        final roster = await _rosterIds(session);
        final wanted = studentIds.toSet();
        final result = await _writeMany(
          session,
          wanted.where(roster.contains),
          status,
          stamp: stamp,
          canExcuse: canExcuse,
          enteredAt: enteredAt,
        );
        if (canExcuse && result.recorded > 0) {
          await _payouts.syncOpenPayouts(session.groupId);
        }
        return BatchMarkResult(
          recorded: result.recorded,
          unchanged: result.unchanged,
          excused: result.excused,
          missing: wanted.difference(roster).length,
          enteredAt: result.enteredAt,
        );
      });
    });
  }

  /// مسح بطاقة تلميذ من ورقة الحصة: يُسجَّل حاضراً بوقت الآن (أثناء الحصة، وإلا فبلا وقت). لا يُكتب
  /// شيء لمن ليس من الحصة، ولا لمن غيابه برخصة إلا مع [canExcuse].
  Future<CardScanResult> scanCard({
    required String sessionId,
    required String code,
    bool canExcuse = false,
  }) async {
    final owner = await CardOwner.find(db, code, sessionId: sessionId);
    final studentId = owner.studentId;
    if (studentId == null) return CardScanResult(owner.outcome!);
    return writer.runUndoGroup('مسح بطاقة تلميذ', () {
      return db.transaction(() async {
        final session = await _openSession(sessionId);
        final stamp = writer.now();
        if (!canExcuse) _checkDay(session, stamp);
        CardScanResult say(
          CardScanOutcome outcome, {
          int? enteredAt,
          bool timeAdded = false,
        }) => CardScanResult(
          outcome,
          studentId: studentId,
          name: owner.name,
          enteredAt: enteredAt,
          timeAdded: timeAdded,
        );
        if (!await _inRoster(session, studentId)) {
          return say(CardScanOutcome.notInSession);
        }
        final before = await _liveRow(session.id, studentId);
        if (before?.status == AttendanceStatus.excused.code && !canExcuse) {
          return say(CardScanOutcome.excused);
        }
        final result = await _writeMany(
          session,
          [studentId],
          AttendanceStatus.present,
          stamp: stamp,
          canExcuse: canExcuse,
          method: AttendanceMethod.qr,
        );
        if (canExcuse && result.recorded > 0) {
          await _payouts.syncOpenPayouts(session.groupId);
        }
        final after = await _liveRow(session.id, studentId);
        final already = before?.status == AttendanceStatus.present.code;
        return say(
          already ? CardScanOutcome.alreadyPresent : CardScanOutcome.present,
          enteredAt: after?.scannedAt,
          timeAdded: already && result.recorded > 0,
        );
      });
    });
  }

  /// يغلق الحصص المنتهية ([now] بعد نهايتها) ولم تُغلق: يسجّل غائباً كل من لم
  /// يُسجَّل له شيء، ثم يغلق الحصة، ثم يكمل الدورة إن اكتملت بها.
  ///
  /// الحصص تُعالج بالترتيب الزمني، لتنتقل الدورة سليمة. يعيد عدد الحصص
  /// المغلقة. آمن عند التكرار.
  Future<int> closeDueSessions(DateTime now) async {
    final today = DateKey.of(now);
    final minutes = DateKey.minutesOf(now);
    final due = await db
        .customSelect(
          'SELECT se.id FROM sessions se JOIN groups g ON g.id = se.group_id '
          'WHERE se.deleted_at IS NULL AND se.closed_at IS NULL '
          "AND se.status <> 'cancelled' AND g.deleted_at IS NULL "
          'AND g.archived_at IS NULL '
          'AND (se.date < ? OR (se.date = ? AND se.end_minutes <= ?)) '
          'ORDER BY se.date, se.start_minutes, se.id',
          variables: [
            Variable<String>(today),
            Variable<String>(today),
            Variable<int>(minutes),
          ],
          readsFrom: {db.sessions, db.groups},
        )
        .get();
    var closed = 0;
    for (final row in due) {
      final id = row.read<String>('id');
      final done = await db.transaction(() async {
        final session = await (db.select(
          db.sessions,
        )..where((s) => s.id.equals(id))).getSingle();
        // قد تُغلق أو تُلغى أثناء معالجة سابقتها (إكمال الدورة ينقل الحصص).
        if (session.closedAt != null ||
            session.status == SessionStatus.cancelled.code) {
          return false;
        }
        final newlyAbsent = await _unmarked(session);
        for (final studentId in newlyAbsent) {
          await _write(session, studentId, AttendanceStatus.absent);
        }
        await cycles.closeSession(id);
        await sms.attendanceAbsent(sessionId: id, studentIds: newlyAbsent);
        await _alertIfTeacherAbsent(session);
        final finished = await cycles.completeCycleIfDone(
          session.groupId,
          fromDate: DateKey.next(session.date),
        );
        // اكتمال الدورة يُنشئ خلاص الأستاذ عنها بما دُفع حتى الآن.
        if (finished != null) {
          await sms.cycleCompleted(
            groupId: session.groupId,
            cycleNumber: finished,
          );
          await _payouts.createCyclePayout(session.groupId, finished);
          await _archiveIfReview(session.groupId);
        } else {
          final threshold = (await SettingsService(
            db,
            writer,
          ).load()).duesSessionThreshold;
          if (threshold > 0 &&
              await cycles.countedSessions(
                    session.groupId,
                    session.cycleNumber,
                    closedOnly: true,
                  ) >=
                  threshold) {
            await sms.paymentReminders(
              groupId: session.groupId,
              cycleNumber: session.cycleNumber,
            );
          }
        }
        return true;
      });
      if (done) closed++;
    }
    return closed;
  }

  // ---------------------------------------------------------------------------
  // داخلي
  // ---------------------------------------------------------------------------

  /// حصة المراجعة حصة واحدة: بعد انتهائها يُؤرشف فوجها فلا يبقى في قائمة الأفواج النشطة.
  Future<void> _archiveIfReview(String groupId) async {
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingleOrNull();
    if (group == null || !group.isReview || group.archivedAt != null) return;
    await writer.patch(
      db.groups,
      key: {'id': groupId},
      values: {'archived_at': writer.now()},
    );
  }

  /// ينبّه صاحب المدرسة إن أُغلقت الحصة ولم يمسح أستاذها دخوله لها.
  Future<void> _alertIfTeacherAbsent(SessionRow session) async {
    final present = await db
        .customSelect(
          'SELECT 1 FROM teacher_attendance WHERE session_id = ? '
          'AND check_in IS NOT NULL AND deleted_at IS NULL LIMIT 1',
          variables: [Variable<String>(session.id)],
          readsFrom: {db.teacherAttendance},
        )
        .getSingleOrNull();
    if (present != null) return;
    final info = await db
        .customSelect(
          'SELECT t.name AS teacher, g.number, ${GroupSql.subjectLabel} AS subject '
          'FROM groups g JOIN teachers t ON t.id = g.teacher_id '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(session.groupId)],
          readsFrom: {db.groups, db.teachers, db.subjects},
        )
        .getSingleOrNull();
    if (info == null) return;
    final owners =
        await (db.select(db.userAccounts)..where(
              (a) => a.role.equals(UserRole.owner.code) & a.deletedAt.isNull(),
            ))
            .get();
    for (final owner in owners) {
      final stamp = writer.now();
      final id = writer.newId();
      await writer.save(
        db.notifications,
        NotificationRow(
          id: id,
          createdAt: stamp,
          updatedAt: stamp,
          userId: owner.id,
          senderId: writer.actor().userId,
          title: 'لم يحضر الأستاذ حصته',
          body:
              '${info.read<String>('teacher')} — الفوج '
              '${info.read<int>('number')} (${info.read<String>('subject')}) '
              'يوم ${session.date}',
          kind: notifyTeacherAbsent,
          entity: 'sessions',
          entityId: session.id,
        ),
        key: {'id': id},
      );
    }
  }

  Future<SessionRow> _openSession(String sessionId) async {
    final session =
        await (db.select(db.sessions)
              ..where((s) => s.id.equals(sessionId) & s.deletedAt.isNull()))
            .getSingleOrNull();
    if (session == null) {
      throw ValidationException.field('attendance', 'الحصة غير موجودة');
    }
    if (session.status == SessionStatus.cancelled.code) {
      throw ValidationException.field('attendance', 'الحصة ملغاة');
    }
    return session;
  }

  Future<bool> _inRoster(SessionRow session, String studentId) async {
    final row = await db
        .customSelect(
          'SELECT 1 FROM group_students gs WHERE gs.student_id = ? '
          'AND gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND gs.left_at IS NULL AND gs.joined_at_cycle_number <= ? '
          'UNION SELECT 1 FROM attendance a WHERE a.student_id = ? '
          'AND a.session_id = ? AND a.deleted_at IS NULL '
          'UNION SELECT 1 FROM session_guests sg WHERE sg.student_id = ? '
          'AND sg.session_id = ? AND sg.deleted_at IS NULL LIMIT 1',
          variables: [
            Variable<String>(studentId),
            Variable<String>(session.groupId),
            Variable<int>(session.cycleNumber),
            Variable<String>(studentId),
            Variable<String>(session.id),
            Variable<String>(studentId),
            Variable<String>(session.id),
          ],
          readsFrom: {db.groupStudents, db.attendance, db.sessionGuests},
        )
        .getSingleOrNull();
    return row != null;
  }

  /// كل من في ورقة الحصة: منتسبو فوجها، ومن سُجّل له فيها، وضيوفها.
  Future<Set<String>> _rosterIds(SessionRow session) async {
    final rows = await db
        .customSelect(
          'SELECT gs.student_id FROM group_students gs WHERE gs.group_id = ? '
          'AND gs.deleted_at IS NULL AND gs.left_at IS NULL '
          'AND gs.joined_at_cycle_number <= ? '
          'UNION SELECT a.student_id FROM attendance a '
          'WHERE a.session_id = ? AND a.deleted_at IS NULL '
          'UNION SELECT sg.student_id FROM session_guests sg '
          'WHERE sg.session_id = ? AND sg.deleted_at IS NULL',
          variables: [
            Variable<String>(session.groupId),
            Variable<int>(session.cycleNumber),
            Variable<String>(session.id),
            Variable<String>(session.id),
          ],
          readsFrom: {db.groupStudents, db.attendance, db.sessionGuests},
        )
        .get();
    return {for (final r in rows) r.read<String>('student_id')};
  }

  /// تسجيل التلميذ في الحصة إن لم يُحذف.
  Future<AttendanceRow?> _liveRow(String sessionId, String studentId) =>
      (db.select(db.attendance)
            ..where(
              (a) =>
                  a.sessionId.equals(sessionId) &
                  a.studentId.equals(studentId) &
                  a.deletedAt.isNull(),
            )
            ..limit(1))
          .getSingleOrNull();

  /// الأستاذ لا يسجّل حضوراً قبل يوم الحصة (والخادم يرفضه).
  void _checkDay(SessionRow session, int stamp) {
    final today = DateKey.of(DateTime.fromMillisecondsSinceEpoch(stamp));
    if (session.date.compareTo(today) > 0) {
      throw ValidationException.field('attendance', 'لم يحن يوم هذه الحصة بعد');
    }
  }

  /// المنتسبون لهذه الحصة ولا تسجيل لهم.
  Future<List<String>> _unmarked(SessionRow session) async {
    final rows = await db
        .customSelect(
          'SELECT gs.student_id FROM group_students gs '
          'JOIN students s ON s.id = gs.student_id AND s.deleted_at IS NULL '
          'WHERE gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND gs.left_at IS NULL AND gs.joined_at_cycle_number <= ? '
          'AND NOT EXISTS (SELECT 1 FROM attendance a '
          'WHERE a.session_id = ? AND a.student_id = gs.student_id '
          'AND a.deleted_at IS NULL) ORDER BY gs.student_id',
          variables: [
            Variable<String>(session.groupId),
            Variable<int>(session.cycleNumber),
            Variable<String>(session.id),
          ],
          readsFrom: {db.groupStudents, db.students, db.attendance},
        )
        .get();
    return [for (final r in rows) r.read<String>('student_id')];
  }

  /// هل اللحظة [now] داخل الحصة (من هامش المسح قبل بدايتها إلى نهايتها)؟ القاعدة نفسها عند الماسح، وعليها
  /// يُكتب وقت دخول من يُسجَّل الآن.
  static bool isDuring(SessionRow session, DateTime now, int marginMinutes) {
    if (session.date != DateKey.of(now)) return false;
    final minutes = DateKey.minutesOf(now);
    return minutes + marginMinutes >= session.startMinutes &&
        minutes <= session.endMinutes;
  }

  Future<bool> _during(SessionRow session, int stamp) async => isDuring(
    session,
    DateTime.fromMillisecondsSinceEpoch(stamp),
    (await SettingsService(db, writer).load()).scanMarginMinutes,
  );

  /// يكتب [status] لكل [studentIds] (وهم من الحصة) داخل معاملة المستدعي، والآن هو [stamp]. ما يُقرأ
  /// يُقرأ مرة للكل لا لكل تلميذ، فيبقى فورياً في فوج كبير.
  Future<BatchMarkResult> _writeMany(
    SessionRow session,
    Iterable<String> studentIds,
    AttendanceStatus status, {
    required int stamp,
    bool canExcuse = false,
    DateTime? enteredAt,
    AttendanceMethod method = AttendanceMethod.manual,
  }) async {
    final present = status == AttendanceStatus.present;
    final rows = {
      for (final row in await (db.select(
        db.attendance,
      )..where((a) => a.sessionId.equals(session.id))).get())
        row.studentId: row,
    };
    final chosen = present ? enteredAt?.millisecondsSinceEpoch : null;
    final entered =
        chosen ?? (present && await _during(session, stamp) ? stamp : null);
    final written = <String>{};
    var unchanged = 0;
    var excused = 0;
    for (final studentId in studentIds) {
      final existing = rows[studentId];
      final recorded = existing != null && existing.deletedAt == null;
      if (recorded &&
          existing.status == AttendanceStatus.excused.code &&
          !canExcuse) {
        excused++;
        continue;
      }
      final same = recorded && existing.status == status.code;
      if (same) {
        // الحاضر يبقى وقت دخوله الأول إلا أن يُختار غيره.
        final time = chosen ?? existing.scannedAt ?? entered;
        if (!present || time == existing.scannedAt) {
          unchanged++;
          continue;
        }
      }
      final row = _rowOf(
        session,
        studentId,
        existing,
        status: status,
        scannedAt: present
            ? entered ?? (recorded ? existing.scannedAt : null)
            : null,
        // من كان حاضراً وأُضيف وقته وحده تبقى طريقة تسجيله.
        method: same && chosen == null ? null : method,
        stamp: stamp,
      );
      await writer.save(db.attendance, row, key: {'id': row.id});
      written.add(studentId);
    }
    if (written.isNotEmpty) await _afterMany(session, written, status);
    return BatchMarkResult(
      recorded: written.length,
      unchanged: unchanged,
      excused: excused,
      enteredAt: entered,
    );
  }

  /// ما يتبع تغيير حضور عدة تلاميذ: أرصدة الغياب برخصة، ورسائل الغياب التي لم تُرسل.
  Future<void> _afterMany(
    SessionRow session,
    Set<String> students,
    AttendanceStatus status,
  ) async {
    var credits = students;
    if (status != AttendanceStatus.excused) {
      final rows =
          await (db.select(db.studentCredits)..where(
                (c) =>
                    c.sessionId.equals(session.id) &
                    c.reason.equals(DuesService.reasonExcused) &
                    c.deletedAt.isNull(),
              ))
              .get();
      credits = {for (final row in rows) row.studentId}.intersection(students);
    }
    for (final studentId in credits) {
      await dues.syncExcusedCredit(sessionId: session.id, studentId: studentId);
    }
    if (status == AttendanceStatus.absent) return;
    final prefix = 'attendance_absent:${session.id}:';
    final pending =
        await (db.select(db.smsQueue)..where(
              (m) =>
                  m.eventKey.like('$prefix%') &
                  m.status.equals(SmsStatus.pending.code),
            ))
            .get();
    for (final message in pending) {
      final key = message.eventKey ?? '';
      if (!key.startsWith(prefix)) continue;
      final studentId = key.substring(prefix.length);
      if (!students.contains(studentId)) continue;
      await sms.cancelPendingAbsence(
        sessionId: session.id,
        studentId: studentId,
      );
    }
  }

  /// سجل الحضور كما يُكتب: جديداً، أو تعديلاً على [existing]. دون [method] تبقى طريقة التسجيل كما كانت.
  AttendanceRow _rowOf(
    SessionRow session,
    String studentId,
    AttendanceRow? existing, {
    required AttendanceStatus status,
    required int? scannedAt,
    required int stamp,
    AttendanceMethod? method = AttendanceMethod.manual,
  }) => existing == null
      ? AttendanceRow(
          id: StableId.attendance(session.id, studentId),
          createdAt: stamp,
          updatedAt: stamp,
          sessionId: session.id,
          studentId: studentId,
          status: status.code,
          scannedAt: scannedAt,
          method: (method ?? AttendanceMethod.manual).code,
        )
      : existing.copyWith(
          status: status.code,
          scannedAt: Value(scannedAt),
          method: method?.code,
          // «حضر في فوج آخر» تخص الحضور وحده.
          attendedGroupId: status == AttendanceStatus.present
              ? Value(existing.attendedGroupId)
              : const Value(null),
          deletedAt: const Value(null),
        );

  /// [enteredAt] وقت دخول محدد للحاضر. [live] تسجيل فردي يُكتب معه وقت الآن إن كان أثناء الحصة؛
  /// أما التغييب التلقائي والحصص السابقة فلا وقت معهما.
  Future<void> _write(
    SessionRow session,
    String studentId,
    AttendanceStatus status, {
    DateTime? enteredAt,
    bool live = false,
  }) async {
    // الصف الموجود بالحصة والتلميذ (فريد بهما) ولو كان معرّفه غير المعرّف الثابت (صف قديم أو مستورد).
    final existing =
        await (db.select(db.attendance)
              ..where(
                (a) =>
                    a.sessionId.equals(session.id) &
                    a.studentId.equals(studentId),
              )
              ..limit(1))
            .getSingleOrNull();
    final present = status == AttendanceStatus.present;
    final recorded = existing != null && existing.deletedAt == null;
    final entered = present ? enteredAt?.millisecondsSinceEpoch : null;
    if (recorded &&
        existing.status == status.code &&
        (entered == null || entered == existing.scannedAt)) {
      return;
    }
    final stamp = writer.now();
    final int? scannedAt;
    if (!present) {
      scannedAt = null;
    } else if (entered != null) {
      scannedAt = entered;
    } else if (live && await _during(session, stamp)) {
      scannedAt = stamp;
    } else {
      scannedAt = recorded ? existing.scannedAt : null;
    }
    final row = _rowOf(
      session,
      studentId,
      existing,
      status: status,
      scannedAt: scannedAt,
      stamp: stamp,
    );
    await writer.save(db.attendance, row, key: {'id': row.id});
    await dues.syncExcusedCredit(sessionId: session.id, studentId: studentId);
  }
}
