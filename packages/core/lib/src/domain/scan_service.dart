import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'class_attendance_service.dart';
import 'class_fee_service.dart';
import 'cycle_service.dart';
import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_sql.dart';
import 'qr_code.dart';
import 'school_settings.dart';
import 'sms_event_service.dart';
import 'stable_id.dart';
import 'wage_service.dart';

/// إعدادات الماسح القابلة للضبط من شاشة الإعدادات.
class ScanConfig {
  const ScanConfig({
    this.marginMinutes = 30,
    this.graceMinutes = 5,
    this.debounceSeconds = 20,
    this.duesGraceSessions = 2,
    this.classFeeGraceDays = SchoolSettings.defaultClassFeeGraceDays,
  });

  /// كم دقيقة قبل بداية الحصة يُقبل المسح.
  final int marginMinutes;

  /// مهلة السماح قبل احتساب التأخر.
  final int graceMinutes;

  /// المسح المتكرر لنفس الرمز خلال هذه المدة يُتجاهل (قراءة مزدوجة).
  final int debounceSeconds;

  /// عدد حصص الدورة الحالية المنعقدة قبل اعتبار غير الدافع «عليه مستحقات».
  final int duesGraceSessions;

  /// أيام المهلة بعد بداية فترة رسوم القسم قبل اعتبار التلميذ متأخراً.
  final int classFeeGraceDays;
}

/// صاحب رمز كما يُخزَّن في فهرس الماسح بالذاكرة.
class QrEntry {
  const QrEntry({
    required this.kind,
    required this.id,
    required this.name,
    this.photoLocalPath,
    this.photoUrl,
  });

  final QrOwnerKind kind;
  final String id;
  final String name;
  final String? photoLocalPath;
  final String? photoUrl;
}

/// ما يظهر على شاشة الماسح بعد المسح.
enum ScanOutcome {
  /// تلميذ: حضوره سُجّل (أخضر).
  studentOk,

  /// تلميذ: حضوره سُجّل وعليه مستحقات (برتقالي).
  studentDues,

  /// تلميذ: لا حصة له الآن، ولم يُسجَّل شيء (أحمر).
  studentNoSession,

  /// تلميذ: حضوره مسجَّل من قبل في هذه الحصة.
  studentAlreadyPresent,

  /// أستاذ: دخول لحصته.
  teacherIn,

  /// أستاذ: خروج.
  teacherOut,

  /// أستاذ: دخول عام دون حصة الآن (مع تنبيه).
  teacherGeneralIn,

  /// عامل: دخول.
  workerIn,

  /// عامل: خروج.
  workerOut,

  /// ضيف حصة (تلميذ لمرة واحدة أو تلميذ يحضر حصة فوج آخر): حضوره سُجّل بتذكرته.
  guestOk,

  /// ضيف حصة: حضوره سُجّل ولم يسدّد ثمن الحصة بعد.
  guestDues,

  /// تذكرة ضيف استُعملت من قبل (تُستعمل مرة واحدة).
  guestUsed,

  /// تذكرة ضيف لا تصلح الآن: حصتها في يوم آخر أو انتهت أو أُلغيت.
  guestInvalid,

  /// قراءة مزدوجة لنفس الرمز خلال ثوانٍ: تُتجاهل.
  repeated,

  /// الرمز ليس من رموز المدرسة أو صاحبه غير موجود.
  unknown,
}

/// نتيجة مسح رمز.
class ScanResult {
  const ScanResult({
    required this.outcome,
    this.owner,
    this.subjectName,
    this.groupNumber,
    this.roomName,
    this.sessionId,
    this.lateMinutes = 0,
    this.sessionCreated = false,
    this.workedMinutes,
    this.attendedGroupNumber,
    this.className,
  });

  /// قسم المدرسة الخاصة إن كانت الحصة حصة قسم (و[subjectName] مادتها).
  final String? className;

  /// حضر في فوج آخر لنفس المادة (R25): رقم ذلك الفوج، و[groupNumber] فوجه الذي سُجّل فيه.
  final int? attendedGroupNumber;

  final ScanOutcome outcome;

  /// صاحب الرمز (الصورة والاسم)؛ فارغ عند الرمز المجهول.
  final QrEntry? owner;

  final String? subjectName;
  final int? groupNumber;
  final String? roomName;
  final String? sessionId;

  /// دقائق التأخر للأستاذ أو العامل (0 داخل مهلة السماح).
  final int lateMinutes;

  /// هل أُنشئت الحصة تلقائياً عند هذا المسح؟
  final bool sessionCreated;

  /// مدة عمل العامل اليوم بالدقائق عند مسح خروجه (من دخوله إلى هذا المسح).
  final int? workedMinutes;
}

/// منطق ماسح المدخل. يميّز نوع الرمز من بادئته: `S-` تلميذ، `T-` أستاذ،
/// `W-` عامل.
///
/// فهرس الرموز يُحمَّل في الذاكرة مرة عند فتح الشاشة ([loadIndex])، فيكون
/// البحث عن صاحب الرمز فورياً.
class ScanService {
  ScanService(
    this.db,
    this.writer,
    this.cycles,
    this.dues, {
    this.config = const ScanConfig(),
  }) : classes = ClassAttendanceService(db, writer),
       _sms = SmsEventService(db, writer),
       _classFees = ClassFeeService(db, writer);

  final AppDatabase db;
  final SyncWriter writer;
  final CycleService cycles;
  final DuesService dues;
  final ScanConfig config;

  /// حضور أقسام المدرسة الخاصة (§4.13).
  final ClassAttendanceService classes;
  final SmsEventService _sms;
  final ClassFeeService _classFees;

  final Map<String, QrEntry> _index = {};
  final Map<String, DateTime> _lastScan = {};

  /// عدد الرموز المحمَّلة في الفهرس.
  int get indexSize => _index.length;

  /// يحمّل كل الرموز (تلاميذ، أساتذة، عمال) في الذاكرة.
  Future<void> loadIndex() async {
    final rows = await db
        .customSelect(
          "SELECT qr_code, id, first_name || ' ' || last_name AS name, "
          "photo_local_path, photo_url, 'S' AS kind FROM students "
          'WHERE deleted_at IS NULL '
          'UNION ALL '
          "SELECT qr_code, id, name, photo_local_path, photo_url, 'T' "
          'FROM teachers WHERE deleted_at IS NULL '
          'UNION ALL '
          "SELECT qr_code, id, name, NULL, NULL, 'W' FROM workers "
          'WHERE deleted_at IS NULL '
          'UNION ALL '
          "SELECT sg.ticket_code, sg.id, s.first_name || ' ' || s.last_name, "
          "NULL, NULL, 'G' FROM session_guests sg "
          'JOIN students s ON s.id = sg.student_id AND s.deleted_at IS NULL '
          'WHERE sg.deleted_at IS NULL AND sg.ticket_code IS NOT NULL',
          readsFrom: {db.students, db.teachers, db.workers, db.sessionGuests},
        )
        .get();
    _index.clear();
    for (final row in rows) {
      final kind = switch (row.read<String>('kind')) {
        'S' => QrOwnerKind.student,
        'T' => QrOwnerKind.teacher,
        'G' => QrOwnerKind.guest,
        _ => QrOwnerKind.worker,
      };
      _index[row.read<String>('qr_code').toUpperCase()] = QrEntry(
        kind: kind,
        id: row.read<String>('id'),
        name: row.read<String>('name'),
        photoLocalPath: row.read<String?>('photo_local_path'),
        photoUrl: row.read<String?>('photo_url'),
      );
    }
  }

  /// يبحث في الفهرس عن تلميذ أو أستاذ أو عامل باسمه أو ببداية رمزه، لمن تعذّر مسح بطاقته (بطاقة
  /// تالفة أو منسية). يعيد الرمز الذي يُمرَّر إلى [scan] وصاحبه، مرتبين بالاسم.
  List<({String code, QrEntry owner})> search(String query, {int limit = 30}) {
    final folded = _fold(query);
    if (folded.isEmpty) return const [];
    final prefix = query.trim().toUpperCase();
    final found = <({String code, QrEntry owner})>[
      for (final MapEntry(key: code, value: owner) in _index.entries)
        if (owner.kind != QrOwnerKind.guest &&
            (_fold(owner.name).contains(folded) ||
                (prefix.length >= 3 && code.startsWith(prefix))))
          (code: code, owner: owner),
    ]..sort((a, b) => a.owner.name.compareTo(b.owner.name));
    return found.take(limit).toList();
  }

  /// يوحّد الهمزات والتاء المربوطة والألف المقصورة ويحذف التشكيل، فيُوجد الاسم كيفما كُتب.
  static String _fold(String text) => text
      .trim()
      .toLowerCase()
      .replaceAll(RegExp('[ً-ْ]'), '')
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'\s+'), ' ');

  /// يعالج رمزاً ممسوحاً في الوقت [now].
  Future<ScanResult> scan(String raw, {required DateTime now}) async {
    final parsed = QrCodes.parse(raw);
    final code = parsed?.code ?? raw.trim().toUpperCase();
    final owner = _index[code];
    if (owner == null) return const ScanResult(outcome: ScanOutcome.unknown);

    final last = _lastScan[code];
    if (last != null &&
        now.difference(last).inSeconds.abs() < config.debounceSeconds) {
      return ScanResult(outcome: ScanOutcome.repeated, owner: owner);
    }
    _lastScan[code] = now;

    return db.transaction(
      () => switch (owner.kind) {
        QrOwnerKind.student => _scanStudent(owner, now),
        QrOwnerKind.teacher => _scanTeacher(owner, now),
        QrOwnerKind.worker => _scanWorker(owner, now),
        QrOwnerKind.guest => _scanGuest(owner, now),
      },
    );
  }

  // ---------------------------------------------------------------------------
  // التلميذ
  // ---------------------------------------------------------------------------

  Future<ScanResult> _scanStudent(QrEntry owner, DateTime now) async {
    final groupRows = await db
        .customSelect(
          'SELECT gs.group_id FROM group_students gs '
          'JOIN groups g ON g.id = gs.group_id '
          'WHERE gs.student_id = ? AND gs.deleted_at IS NULL '
          'AND gs.left_at IS NULL AND g.deleted_at IS NULL '
          'AND g.archived_at IS NULL',
          variables: [Variable<String>(owner.id)],
          readsFrom: {db.groupStudents, db.groups},
        )
        .get();
    // حصة قسم جارية: تُقدَّم إن كانت أقرب بدايةً من حصة الفوج، أو لم تكن له حصة فوج.
    final classSlot = await classes.currentForStudent(
      owner.id,
      now,
      marginMinutes: config.marginMinutes,
    );
    final found = await _currentSession(
      [for (final row in groupRows) row.read<String>('group_id')],
      now,
      skipPresentStudent: owner.id,
      nearerThan: classSlot == null || classSlot.attended
          ? null
          : classSlot.distance,
    );
    if (found == null && classSlot != null) {
      return _scanStudentClass(owner, classSlot, now);
    }
    if (found == null) {
      // لا حصة من فوجه الآن: قد يكون ضيفاً على حصة (مراجعة أو حصة فوج آخر) يدخلها برمزه.
      final guest = await _guestSessionFor(owner.id, now);
      if (guest != null) {
        return _recordGuest(owner, guest.guest, guest.session, now);
      }
      final elsewhere = await _scanElsewhere(owner, now, [
        for (final row in groupRows) row.read<String>('group_id'),
      ]);
      return elsewhere ??
          ScanResult(outcome: ScanOutcome.studentNoSession, owner: owner);
    }
    final session = found.session;
    final stamp = now.toUtc().millisecondsSinceEpoch;

    final existing =
        await (db.select(db.attendance)..where(
              (a) =>
                  a.sessionId.equals(session.id) & a.studentId.equals(owner.id),
            ))
            .getSingleOrNull();
    final alreadyPresent =
        existing != null &&
        existing.deletedAt == null &&
        existing.status == AttendanceStatus.present.code;

    // دخل الآن: سُجّل بهذا المسح، أو كان مسجَّلاً قبل مجيئه بلا وقت.
    final bool entered;
    if (!alreadyPresent) {
      entered = true;
      final row = existing == null
          ? AttendanceRow(
              id: StableId.attendance(session.id, owner.id),
              createdAt: stamp,
              updatedAt: stamp,
              sessionId: session.id,
              studentId: owner.id,
              status: AttendanceStatus.present.code,
              scannedAt: stamp,
              method: AttendanceMethod.qr.code,
            )
          : existing.copyWith(
              status: AttendanceStatus.present.code,
              scannedAt: Value(stamp),
              method: AttendanceMethod.qr.code,
              deletedAt: const Value(null),
            );
      await writer.save(db.attendance, row, key: {'id': row.id});
      if (existing != null) {
        // كان غائباً برخصة ثم حضر: يُلغى رصيد الغياب، وتنبيه غيابه إن لم يُرسل.
        await dues.syncExcusedCredit(
          sessionId: session.id,
          studentId: owner.id,
        );
        await _sms.cancelPendingAbsence(
          sessionId: session.id,
          studentId: owner.id,
        );
      }
    } else {
      entered = await _fillEntryTime(existing, stamp);
    }
    if (entered) {
      await _sms.studentEntered(
        sessionId: session.id,
        studentId: owner.id,
        at: now,
        lateMinutes: _lateMinutes(DateKey.minutesOf(now), session.startMinutes),
      );
    }

    final info = await _groupInfo(session);
    final ScanOutcome outcome;
    if (alreadyPresent) {
      outcome = ScanOutcome.studentAlreadyPresent;
    } else if (await dues.hasOutstanding(
      studentId: owner.id,
      groupId: session.groupId,
      graceSessions: config.duesGraceSessions,
    )) {
      outcome = ScanOutcome.studentDues;
    } else {
      outcome = ScanOutcome.studentOk;
    }
    return ScanResult(
      outcome: outcome,
      owner: owner,
      subjectName: info.subjectName,
      groupNumber: info.groupNumber,
      roomName: info.roomName,
      sessionId: session.id,
      sessionCreated: found.created,
    );
  }

  /// حاضر سُجّل بلا وقت دخول (سُجّل قبل وقت الحصة مثلاً) ثم مسح رمزه أثناء حصته: يُكتب وقته وحده، وتبقى
  /// طريقة تسجيله. من له وقت لا يتغيّر. يعيد هل كُتب الوقت الآن.
  Future<bool> _fillEntryTime(AttendanceRow row, int stamp) async {
    if (row.scannedAt != null) return false;
    return writer.patch(
      db.attendance,
      key: {'id': row.id},
      values: {'scanned_at': stamp},
    );
  }

  // ---------------------------------------------------------------------------
  // أقسام المدرسة الخاصة (§4.13)
  // ---------------------------------------------------------------------------

  Future<ScanResult> _scanStudentClass(
    QrEntry owner,
    ClassScanSlot slot,
    DateTime now,
  ) async {
    final mark = await classes.scanStudent(
      slot,
      owner.id,
      now,
      graceMinutes: config.graceMinutes,
    );
    final ScanOutcome outcome;
    if (mark.alreadyPresent) {
      outcome = ScanOutcome.studentAlreadyPresent;
    } else if ((await _classFees.statusOf(
          slot.classId,
          owner.id,
          graceDays: config.classFeeGraceDays,
          on: DateKey.of(now),
        )).state ==
        ClassFeeState.late) {
      outcome = ScanOutcome.studentDues;
    } else {
      outcome = ScanOutcome.studentOk;
    }
    return ScanResult(
      outcome: outcome,
      owner: owner,
      subjectName: slot.subjectName,
      className: slot.className,
      roomName: slot.roomName,
      sessionId: mark.sessionId,
      lateMinutes: mark.lateMinutes,
      sessionCreated: mark.created,
    );
  }

  /// دخول أستاذ لحصة قسم: يُسجَّل حضوره في الحصة (للأجر §4.11) ودخوله العام (لمسح الخروج).
  Future<ScanResult> _scanTeacherClass(
    QrEntry owner,
    ClassScanSlot slot,
    DateTime now,
  ) async {
    final mark = await classes.scanTeacher(
      slot,
      owner.id,
      now,
      graceMinutes: config.graceMinutes,
    );
    final stamp = now.toUtc().millisecondsSinceEpoch;
    final row = TeacherAttendanceRow(
      id: writer.newId(),
      createdAt: stamp,
      updatedAt: stamp,
      teacherId: owner.id,
      date: DateKey.of(now),
      checkIn: stamp,
      lateMinutes: mark.lateMinutes,
    );
    await writer.save(db.teacherAttendance, row, key: {'id': row.id});
    return ScanResult(
      outcome: ScanOutcome.teacherIn,
      owner: owner,
      subjectName: slot.subjectName,
      className: slot.className,
      roomName: slot.roomName,
      sessionId: mark.sessionId,
      lateMinutes: mark.lateMinutes,
      sessionCreated: mark.created,
    );
  }

  // ---------------------------------------------------------------------------
  // الحضور في فوج آخر لنفس المادة (R25)
  // ---------------------------------------------------------------------------

  /// لا حصة لأفواجه الآن، ولفوج آخر في مادة أحدها حصة: يُسجَّل حاضراً في **فوجه هو**، في حصة ذلك
  /// الأسبوع (من السبت إلى الجمعة) ولو لم يحن يومها، مع علامة بالفوج الذي حضر معه. `null` إن لم يكن
  /// فوج آخر الآن أو لا حصة لفوجه هذا الأسبوع.
  Future<ScanResult?> _scanElsewhere(
    QrEntry owner,
    DateTime now,
    List<String> own,
  ) async {
    if (own.isEmpty) return null;
    final marks = List.filled(own.length, '?').join(', ');
    final others = await db
        .customSelect(
          'SELECT g.id FROM groups g WHERE g.deleted_at IS NULL '
          'AND g.archived_at IS NULL AND g.id NOT IN ($marks) '
          'AND g.subject_id IN (SELECT subject_id FROM groups '
          'WHERE id IN ($marks)) ORDER BY g.number',
          variables: [
            for (final id in own) Variable<String>(id),
            for (final id in own) Variable<String>(id),
          ],
          readsFrom: {db.groups},
        )
        .get();
    final there = await _currentSession([
      for (final row in others) row.read<String>('id'),
    ], now);
    if (there == null) return null;
    final visited = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(there.session.groupId))).getSingle();
    final homes =
        await (db.select(db.groups)
              ..where(
                (g) => g.id.isIn(own) & g.subjectId.equals(visited.subjectId),
              )
              ..orderBy([(g) => OrderingTerm(expression: g.number)]))
            .get();

    SessionRow? session;
    for (final home in homes) {
      session = await _weekSession(home.id, owner.id, now);
      if (session != null) break;
    }
    if (session == null) return null;

    final stamp = now.toUtc().millisecondsSinceEpoch;
    final existing =
        await (db.select(db.attendance)..where(
              (a) =>
                  a.sessionId.equals(session!.id) &
                  a.studentId.equals(owner.id),
            ))
            .getSingleOrNull();
    final alreadyPresent =
        existing != null &&
        existing.deletedAt == null &&
        existing.status == AttendanceStatus.present.code;
    if (!alreadyPresent) {
      final row = AttendanceRow(
        id: existing?.id ?? StableId.attendance(session.id, owner.id),
        createdAt: existing?.createdAt ?? stamp,
        updatedAt: stamp,
        sessionId: session.id,
        studentId: owner.id,
        status: AttendanceStatus.present.code,
        scannedAt: stamp,
        method: AttendanceMethod.qr.code,
        attendedGroupId: visited.id,
      );
      await writer.save(db.attendance, row, key: {'id': row.id});
      if (existing != null) {
        await dues.syncExcusedCredit(
          sessionId: session.id,
          studentId: owner.id,
        );
      }
      await _sms.cancelPendingAbsence(
        sessionId: session.id,
        studentId: owner.id,
      );
      // الوقت المسجَّل وقت دخوله اليوم ولو كانت حصة فوجه في يوم آخر؛ ولا تأخر عن حصة ليست حصته.
      await _sms.studentEntered(
        sessionId: session.id,
        studentId: owner.id,
        at: now,
      );
    }

    final info = await _groupInfo(session);
    final ScanOutcome outcome;
    if (alreadyPresent) {
      outcome = ScanOutcome.studentAlreadyPresent;
    } else if (await dues.hasOutstanding(
      studentId: owner.id,
      groupId: session.groupId,
      graceSessions: config.duesGraceSessions,
    )) {
      outcome = ScanOutcome.studentDues;
    } else {
      outcome = ScanOutcome.studentOk;
    }
    return ScanResult(
      outcome: outcome,
      owner: owner,
      subjectName: info.subjectName,
      groupNumber: info.groupNumber,
      roomName: info.roomName,
      sessionId: session.id,
      sessionCreated: there.created,
      attendedGroupNumber: visited.number,
    );
  }

  /// حصة الفوج [groupId] في أسبوع [now] (من السبت إلى الجمعة): التي لم يحضرها التلميذ، الأقرب يوماً،
  /// وإلا التي حضرها. تُنشأ من الجدول الأسبوعي إن لم تُنشأ بعد. `null` إن لم تكن له حصة هذا الأسبوع.
  Future<SessionRow?> _weekSession(
    String groupId,
    String studentId,
    DateTime now,
  ) async {
    final saturday = DateTime(
      now.year,
      now.month,
      now.day - (now.weekday - DateTime.saturday) % 7,
    );
    final days = [
      for (var i = 0; i < 7; i++)
        DateKey.of(DateTime(saturday.year, saturday.month, saturday.day + i)),
    ];
    final today = DateTime(now.year, now.month, now.day);
    int distance(String date) =>
        DateKey.parse(date).difference(today).inHours.abs();

    var sessions =
        await (db.select(db.sessions)..where(
              (s) =>
                  s.groupId.equals(groupId) &
                  s.date.isIn(days) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final slots = await (db.select(
      db.groupSlots,
    )..where((s) => s.groupId.equals(groupId) & s.deletedAt.isNull())).get();
    final missing = <({String date, GroupSlotRow slot})>[
      for (final date in days)
        for (final slot in slots)
          if (slot.weekday == DateKey.weekday(date) &&
              !sessions.any(
                (s) => s.date == date && s.startMinutes == slot.startMinutes,
              ))
            (date: date, slot: slot),
    ]..sort((a, b) => distance(a.date).compareTo(distance(b.date)));
    sessions =
        sessions.where((s) => s.status != SessionStatus.cancelled.code).toList()
          ..sort((a, b) {
            final byDay = distance(a.date).compareTo(distance(b.date));
            return byDay != 0 ? byDay : a.date.compareTo(b.date);
          });

    for (final session in sessions) {
      final row =
          await (db.select(db.attendance)..where(
                (a) =>
                    a.sessionId.equals(session.id) &
                    a.studentId.equals(studentId) &
                    a.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (row?.status != AttendanceStatus.present.code) return session;
    }
    if (missing.isNotEmpty) {
      return cycles.addSession(
        groupId: groupId,
        date: missing.first.date,
        startMinutes: missing.first.slot.startMinutes,
        endMinutes: missing.first.slot.endMinutes,
        roomId: missing.first.slot.roomId,
        status: SessionStatus.normal,
      );
    }
    return sessions.firstOrNull;
  }

  // ---------------------------------------------------------------------------
  // الأستاذ
  // ---------------------------------------------------------------------------

  Future<ScanResult> _scanTeacher(QrEntry owner, DateTime now) async {
    final today = DateKey.of(now);
    final stamp = now.toUtc().millisecondsSinceEpoch;

    // المسح الثاني = خروج: إن كان له دخول مفتوح اليوم يُغلق أولاً.
    final open =
        await (db.select(db.teacherAttendance)
              ..where(
                (a) =>
                    a.teacherId.equals(owner.id) &
                    a.date.equals(today) &
                    a.checkIn.isNotNull() &
                    a.checkOut.isNull() &
                    a.deletedAt.isNull(),
              )
              ..orderBy([(a) => OrderingTerm.desc(a.checkIn)])
              ..limit(1))
            .getSingleOrNull();
    if (open != null) {
      await writer.save(
        db.teacherAttendance,
        open.copyWith(checkOut: Value(stamp)),
        key: {'id': open.id},
      );
      final session = open.sessionId == null
          ? null
          : await (db.select(
              db.sessions,
            )..where((s) => s.id.equals(open.sessionId!))).getSingle();
      final info = session == null ? null : await _groupInfo(session);
      return ScanResult(
        outcome: ScanOutcome.teacherOut,
        owner: owner,
        subjectName: info?.subjectName,
        groupNumber: info?.groupNumber,
        roomName: info?.roomName,
        sessionId: open.sessionId,
        lateMinutes: open.lateMinutes,
      );
    }

    final groupRows =
        await (db.select(db.groups)..where(
              (g) =>
                  g.teacherId.equals(owner.id) &
                  g.deletedAt.isNull() &
                  g.archivedAt.isNull(),
            ))
            .get();
    final classSlot = await classes.currentForTeacher(
      owner.id,
      now,
      marginMinutes: config.marginMinutes,
    );
    final found = await _currentSession(
      [for (final g in groupRows) g.id],
      now,
      skipAttendedByTeacher: owner.id,
      nearerThan: classSlot == null || classSlot.attended
          ? null
          : classSlot.distance,
    );

    if (found == null && classSlot != null) {
      return _scanTeacherClass(owner, classSlot, now);
    }

    if (found == null) {
      final row = TeacherAttendanceRow(
        id: writer.newId(),
        createdAt: stamp,
        updatedAt: stamp,
        teacherId: owner.id,
        date: today,
        checkIn: stamp,
        lateMinutes: 0,
      );
      await writer.save(db.teacherAttendance, row, key: {'id': row.id});
      return ScanResult(outcome: ScanOutcome.teacherGeneralIn, owner: owner);
    }

    final session = found.session;
    final late = _lateMinutes(DateKey.minutesOf(now), session.startMinutes);
    final row = TeacherAttendanceRow(
      id: StableId.teacherAttendance(owner.id, session.id),
      createdAt: stamp,
      updatedAt: stamp,
      teacherId: owner.id,
      sessionId: session.id,
      date: today,
      checkIn: stamp,
      lateMinutes: late,
    );
    await writer.save(db.teacherAttendance, row, key: {'id': row.id});
    final info = await _groupInfo(session);
    return ScanResult(
      outcome: ScanOutcome.teacherIn,
      owner: owner,
      subjectName: info.subjectName,
      groupNumber: info.groupNumber,
      roomName: info.roomName,
      sessionId: session.id,
      lateMinutes: late,
      sessionCreated: found.created,
    );
  }

  // ---------------------------------------------------------------------------
  // العامل
  // ---------------------------------------------------------------------------

  Future<ScanResult> _scanWorker(QrEntry owner, DateTime now) async {
    final today = DateKey.of(now);
    final stamp = now.toUtc().millisecondsSinceEpoch;
    final existing =
        await (db.select(
              db.workerAttendance,
            )..where((a) => a.workerId.equals(owner.id) & a.date.equals(today)))
            .getSingleOrNull();

    // العمال بلا وقت دخول وخروج محدد: يُسجَّل وقت كل مسح فقط. أول مسح في اليوم دخول، ثم يتناوب
    // المسح خروجاً ودخولاً (يخرج العامل ويعود في اليوم نفسه)، ويُحسب يومه من مجموع مدد الدخولات.
    if (existing == null || existing.checkIn == null) {
      const late = 0;
      final first = WorkPunches.encode([WorkPunch(stamp)]);
      final row = existing == null
          ? WorkerAttendanceRow(
              id: StableId.workerAttendance(owner.id, today),
              createdAt: stamp,
              updatedAt: stamp,
              workerId: owner.id,
              date: today,
              checkIn: stamp,
              lateMinutes: late,
              punches: first,
            )
          : existing.copyWith(
              checkIn: Value(stamp),
              checkOut: const Value(null),
              lateMinutes: late,
              punches: Value(first),
              deletedAt: const Value(null),
            );
      await writer.save(db.workerAttendance, row, key: {'id': row.id});
      return ScanResult(
        outcome: ScanOutcome.workerIn,
        owner: owner,
        lateMinutes: late,
      );
    }

    final punches = WorkPunches.parse(
      existing.punches,
      existing.checkIn,
      existing.checkOut,
    );
    // آخر دخول مفتوح: هذا المسح خروجه. من مجموع مدد دخولاته يُحسب يومه: نصف يوم أو كامل.
    if (punches.isNotEmpty && punches.last.isOpen) {
      punches[punches.length - 1] = WorkPunch(punches.last.inAt, stamp);
      await writer.save(
        db.workerAttendance,
        existing.copyWith(
          checkOut: Value(stamp),
          punches: Value(WorkPunches.encode(punches)),
        ),
        key: {'id': existing.id},
      );
      return ScanResult(
        outcome: ScanOutcome.workerOut,
        owner: owner,
        workedMinutes: WorkPunches.workedMinutes(punches),
      );
    }
    // خرج من قبل ثم عاد: دخول جديد في اليوم نفسه.
    punches.add(WorkPunch(stamp));
    await writer.save(
      db.workerAttendance,
      existing.copyWith(punches: Value(WorkPunches.encode(punches))),
      key: {'id': existing.id},
    );
    return ScanResult(outcome: ScanOutcome.workerIn, owner: owner);
  }

  // ---------------------------------------------------------------------------
  // ضيف الحصة
  // ---------------------------------------------------------------------------

  /// تذكرة ضيف: تصلح مرة واحدة، في يوم حصتها، من هامش المسح قبل بدايتها حتى نهايتها.
  Future<ScanResult> _scanGuest(QrEntry owner, DateTime now) async {
    final guest = await (db.select(
      db.sessionGuests,
    )..where((g) => g.id.equals(owner.id))).getSingleOrNull();
    if (guest == null || guest.deletedAt != null) {
      return const ScanResult(outcome: ScanOutcome.unknown);
    }
    final session = await (db.select(
      db.sessions,
    )..where((s) => s.id.equals(guest.sessionId))).getSingleOrNull();
    if (session == null ||
        session.deletedAt != null ||
        session.status == SessionStatus.cancelled.code) {
      return ScanResult(outcome: ScanOutcome.guestInvalid, owner: owner);
    }
    final info = await _groupInfo(session);
    if (guest.usedAt != null) {
      return ScanResult(
        outcome: ScanOutcome.guestUsed,
        owner: owner,
        subjectName: info.subjectName,
        groupNumber: info.groupNumber,
        roomName: info.roomName,
        sessionId: session.id,
      );
    }
    final minutes = DateKey.minutesOf(now);
    if (session.date != DateKey.of(now) ||
        minutes + config.marginMinutes < session.startMinutes ||
        minutes > session.endMinutes) {
      return ScanResult(
        outcome: ScanOutcome.guestInvalid,
        owner: owner,
        subjectName: info.subjectName,
        groupNumber: info.groupNumber,
        roomName: info.roomName,
        sessionId: session.id,
      );
    }

    return _recordGuest(owner, guest, session, now);
  }

  /// يسجّل حضور ضيف في حصته ويعلّم تذكرته مستعملة، ويعيد نتيجة الماسح.
  Future<ScanResult> _recordGuest(
    QrEntry owner,
    SessionGuestRow guest,
    SessionRow session,
    DateTime now,
  ) async {
    final info = await _groupInfo(session);
    final stamp = now.toUtc().millisecondsSinceEpoch;
    final id = StableId.attendance(session.id, guest.studentId);
    final existing = await (db.select(
      db.attendance,
    )..where((a) => a.id.equals(id))).getSingleOrNull();
    if (existing != null &&
        existing.deletedAt == null &&
        existing.status == AttendanceStatus.present.code) {
      if (await _fillEntryTime(existing, stamp)) {
        await _guestEntered(guest, session, now);
      }
      if (guest.usedAt == null) {
        await writer.patch(
          db.sessionGuests,
          key: {'id': guest.id},
          values: {'used_at': stamp},
        );
      }
      return ScanResult(
        outcome: ScanOutcome.studentAlreadyPresent,
        owner: owner,
        subjectName: info.subjectName,
        groupNumber: info.groupNumber,
        roomName: info.roomName,
        sessionId: session.id,
      );
    }
    final row = existing == null
        ? AttendanceRow(
            id: id,
            createdAt: stamp,
            updatedAt: stamp,
            sessionId: session.id,
            studentId: guest.studentId,
            status: AttendanceStatus.present.code,
            scannedAt: stamp,
            method: AttendanceMethod.qr.code,
          )
        : existing.copyWith(
            status: AttendanceStatus.present.code,
            scannedAt: Value(stamp),
            method: AttendanceMethod.qr.code,
            deletedAt: const Value(null),
          );
    await writer.save(db.attendance, row, key: {'id': id});
    await _guestEntered(guest, session, now);
    await writer.patch(
      db.sessionGuests,
      key: {'id': guest.id},
      values: {'used_at': stamp},
    );
    final remaining = await dues.sessionRemaining(
      studentId: guest.studentId,
      sessionId: session.id,
    );
    return ScanResult(
      outcome: remaining > 0 ? ScanOutcome.guestDues : ScanOutcome.guestOk,
      owner: owner,
      subjectName: info.subjectName,
      groupNumber: info.groupNumber,
      roomName: info.roomName,
      sessionId: session.id,
    );
  }

  Future<bool> _guestEntered(
    SessionGuestRow guest,
    SessionRow session,
    DateTime now,
  ) => _sms.studentEntered(
    sessionId: session.id,
    studentId: guest.studentId,
    at: now,
    lateMinutes: _lateMinutes(DateKey.minutesOf(now), session.startMinutes),
  );

  /// حصة اليوم التي يضيف فيها تلميذٌ مسجَّل ضيفاً (ضمن هامش المسح قبل بدايتها حتى نهايتها)، أو `null`.
  Future<({SessionGuestRow guest, SessionRow session})?> _guestSessionFor(
    String studentId,
    DateTime now,
  ) async {
    final minutes = DateKey.minutesOf(now);
    final row = await db
        .customSelect(
          'SELECT sg.id AS guest_id, se.id AS session_id '
          'FROM session_guests sg JOIN sessions se ON se.id = sg.session_id '
          'WHERE sg.student_id = ? AND sg.deleted_at IS NULL '
          "AND se.deleted_at IS NULL AND se.status <> 'cancelled' "
          'AND se.date = ? AND se.start_minutes - ? <= ? AND se.end_minutes >= ? '
          'ORDER BY ABS(se.start_minutes - ?) LIMIT 1',
          variables: [
            Variable<String>(studentId),
            Variable<String>(DateKey.of(now)),
            Variable<int>(config.marginMinutes),
            Variable<int>(minutes),
            Variable<int>(minutes),
            Variable<int>(minutes),
          ],
          readsFrom: {db.sessionGuests, db.sessions},
        )
        .getSingleOrNull();
    if (row == null) return null;
    final guest = await (db.select(
      db.sessionGuests,
    )..where((g) => g.id.equals(row.read<String>('guest_id')))).getSingle();
    final session = await (db.select(
      db.sessions,
    )..where((s) => s.id.equals(row.read<String>('session_id')))).getSingle();
    return (guest: guest, session: session);
  }

  // ---------------------------------------------------------------------------

  int _lateMinutes(int nowMinutes, int expectedStart) {
    final late = nowMinutes - expectedStart;
    return late > config.graceMinutes ? late : 0;
  }

  /// الحصة الحالية أو القادمة (ضمن الهامش) لإحدى المجموعات [groupIds].
  ///
  /// المرشحون: الحصص المبرمجة اليوم، والخانات الأسبوعية التي لم تُبرمج
  /// حصتها بعد (تُنشأ تلقائياً عند اختيارها). يُختار الأقرب بدايةً من الآن.
  ///
  /// [skipAttendedByTeacher]: تُتجاوز حصص سجّل فيها الأستاذ حضوره.
  /// [skipPresentStudent]: تُتجاوز حصص حضرها التلميذ، إلا إذا لم يبق غيرها.
  Future<({SessionRow session, bool created})?> _currentSession(
    List<String> groupIds,
    DateTime now, {
    String? skipAttendedByTeacher,
    String? skipPresentStudent,
    int? nearerThan,
  }) async {
    if (groupIds.isEmpty) return null;
    final today = DateKey.of(now);
    final minutes = DateKey.minutesOf(now);
    final marks = List.filled(groupIds.length, '?').join(', ');
    final ids = [for (final id in groupIds) Variable<String>(id)];

    Future<QueryRow?> planned({required bool applySkips}) {
      final skips = StringBuffer();
      final skipVariables = <Variable<Object>>[];
      if (applySkips && skipAttendedByTeacher != null) {
        skips.write(
          ' AND NOT EXISTS (SELECT 1 FROM teacher_attendance ta '
          'WHERE ta.session_id = s.id AND ta.teacher_id = ? '
          'AND ta.deleted_at IS NULL)',
        );
        skipVariables.add(Variable<String>(skipAttendedByTeacher));
      }
      if (applySkips && skipPresentStudent != null) {
        skips.write(
          ' AND NOT EXISTS (SELECT 1 FROM attendance a '
          'WHERE a.session_id = s.id AND a.student_id = ? '
          "AND a.status = 'present' AND a.deleted_at IS NULL)",
        );
        skipVariables.add(Variable<String>(skipPresentStudent));
      }
      return db
          .customSelect(
            'SELECT s.id, s.start_minutes FROM sessions s '
            'WHERE s.group_id IN ($marks) '
            'AND s.date = ? AND s.deleted_at IS NULL '
            "AND s.status <> 'cancelled' "
            'AND s.start_minutes - ? <= ? AND s.end_minutes >= ?$skips '
            'ORDER BY ABS(s.start_minutes - ?), '
            '(SELECT number FROM groups WHERE id = s.group_id) LIMIT 1',
            variables: [
              ...ids,
              Variable<String>(today),
              Variable<int>(config.marginMinutes),
              Variable<int>(minutes),
              Variable<int>(minutes),
              ...skipVariables,
              Variable<int>(minutes),
            ],
            readsFrom: {
              db.sessions,
              db.teacherAttendance,
              db.attendance,
              db.groups,
            },
          )
          .getSingleOrNull();
    }

    final plannedRow = await planned(applySkips: true);
    final slot = await db
        .customSelect(
          'SELECT gs.group_id, gs.start_minutes, gs.end_minutes, gs.room_id '
          'FROM group_slots gs WHERE gs.group_id IN ($marks) '
          'AND gs.weekday = ? AND gs.deleted_at IS NULL '
          'AND gs.start_minutes - ? <= ? AND gs.end_minutes >= ? '
          'AND NOT EXISTS (SELECT 1 FROM sessions s '
          'WHERE s.group_id = gs.group_id AND s.date = ? '
          'AND s.start_minutes = gs.start_minutes) '
          'ORDER BY ABS(gs.start_minutes - ?), '
          '(SELECT number FROM groups WHERE id = gs.group_id) LIMIT 1',
          variables: [
            ...ids,
            Variable<int>(now.weekday),
            Variable<int>(config.marginMinutes),
            Variable<int>(minutes),
            Variable<int>(minutes),
            Variable<String>(today),
            Variable<int>(minutes),
          ],
          readsFrom: {db.groupSlots, db.sessions, db.groups},
        )
        .getSingleOrNull();

    Future<({SessionRow session, bool created})> usePlanned(
      QueryRow row,
    ) async {
      final session = await (db.select(
        db.sessions,
      )..where((s) => s.id.equals(row.read<String>('id')))).getSingle();
      return (session: session, created: false);
    }

    int distance(QueryRow row) =>
        (row.read<int>('start_minutes') - minutes).abs();

    // حصة قسم أقرب أو بنفس القرب: تُقدَّم، ولا تُنشأ حصة فوج.
    if (nearerThan != null) {
      bool beaten(QueryRow? row) => row == null || distance(row) >= nearerThan;
      if (beaten(plannedRow) && beaten(slot)) return null;
    }

    if (plannedRow != null &&
        (slot == null || distance(plannedRow) <= distance(slot))) {
      return usePlanned(plannedRow);
    }
    if (slot != null) {
      final session = await cycles.addSession(
        groupId: slot.read<String>('group_id'),
        date: today,
        startMinutes: slot.read<int>('start_minutes'),
        endMinutes: slot.read<int>('end_minutes'),
        roomId: slot.read<String?>('room_id'),
        status: SessionStatus.normal,
      );
      return (session: session, created: true);
    }
    if (skipPresentStudent != null) {
      // لم يبق إلا حصة حضرها من قبل: تُعاد ليظهر «حضوره مسجَّل».
      final attended = await planned(applySkips: false);
      if (attended != null) return usePlanned(attended);
    }
    return null;
  }

  Future<({String subjectName, int groupNumber, String? roomName})> _groupInfo(
    SessionRow session,
  ) async {
    final row = await db
        .customSelect(
          'SELECT ${GroupSql.subjectLabel} AS subject_name, g.number, r.name AS room_name '
          'FROM groups g JOIN subjects sub ON sub.id = g.subject_id '
          'LEFT JOIN rooms r ON r.id = COALESCE(?, g.room_id) '
          'WHERE g.id = ?',
          variables: [
            Variable<String>(session.roomId),
            Variable<String>(session.groupId),
          ],
          readsFrom: {db.groups, db.subjects, db.rooms},
        )
        .getSingle();
    return (
      subjectName: row.read<String>('subject_name'),
      groupNumber: row.read<int>('number'),
      roomName: row.read<String?>('room_name'),
    );
  }
}
