import 'package:drift/drift.dart';

import '../auth/credentials.dart';
import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'class_fee_service.dart';
import 'date_key.dart';
import 'device_preferences.dart';
import 'dues_service.dart';
import 'entry_notices.dart';
import 'enums.dart';
import 'group_sql.dart';
import 'money.dart';
import 'phone.dart';
import 'setting_keys.dart';
import 'settings_service.dart';
import 'sms_kind_policy.dart';
import 'sms_templates.dart';
import 'stable_id.dart';

/// يربط أحداث النظام بقوالب SMS ويضع الرسائل في الطابور المحلي.
///
/// لا يرسل مباشرةً؛ عامل `packages/sms` يتولى الإرسال وساعات الهدوء. وكل
/// رسالة مرتبطة بمفتاح حدث ثابت لمنع تكرارها عبر إعادة معالجة الحدث.
class SmsEventService {
  SmsEventService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const Duration absenceDelay = Duration(minutes: 15);
  static const String correctedAbsenceMessage =
      'صُحّح تسجيل الحضور قبل موعد إرسال التنبيه.';

  static const List<String> _weekdays = [
    '',
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  /// يضع تنبيهاً لكل غياب سجله الإغلاق التلقائي، بعد 15 دقيقة.
  Future<int> attendanceAbsent({
    required String sessionId,
    required Iterable<String> studentIds,
  }) async {
    final session = await db
        .customSelect(
          'SELECT se.date, se.end_minutes, sub.name AS subject FROM sessions se '
          'JOIN groups g ON g.id = se.group_id '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE se.id = ?',
          variables: [Variable<String>(sessionId)],
          readsFrom: {db.sessions, db.groups, db.subjects},
        )
        .getSingleOrNull();
    if (session == null) return 0;

    final wantedStudents = studentIds.toSet();
    final absentStudents = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, s.parent_phone '
          'FROM attendance a JOIN students s ON s.id = a.student_id '
          'WHERE a.session_id = ? AND a.status = ? AND a.deleted_at IS NULL '
          'AND s.deleted_at IS NULL',
          variables: [
            Variable<String>(sessionId),
            Variable<String>(AttendanceStatus.absent.code),
          ],
          readsFrom: {db.attendance, db.students},
        )
        .get();
    var queued = 0;
    for (final student in absentStudents) {
      final studentId = student.read<String>('id');
      if (!wantedStudents.contains(studentId)) continue;
      final name =
          '${student.read<String>('first_name')} '
          '${student.read<String>('last_name')}';
      final notBeforeAt = DateKey.parse(session.read<String>('date')).add(
        Duration(
          minutes: session.read<int>('end_minutes') + absenceDelay.inMinutes,
        ),
      );
      final didQueue = await _enqueueTemplate(
        phone: student.read<String>('parent_phone'),
        key: SmsTemplateKeys.attendanceAbsent,
        eventKey: 'attendance_absent:$sessionId:$studentId',
        values: {
          'name': name,
          'subject': session.read<String>('subject'),
          'date': session.read<String>('date'),
        },
        notBeforeAt: notBeforeAt,
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// يلغي تنبيه الغياب المؤجل إذا صُحّح الحضور قبل موعد الإرسال.
  Future<bool> cancelPendingAbsence({
    required String sessionId,
    required String studentId,
  }) async {
    final row =
        await (db.select(db.smsQueue)..where(
              (sms) =>
                  sms.eventKey.equals(
                    'attendance_absent:$sessionId:$studentId',
                  ) &
                  sms.status.equals(SmsStatus.pending.code),
            ))
            .getSingleOrNull();
    if (row == null) return false;
    return writer.patch(
      db.smsQueue,
      key: {'id': row.id},
      values: {
        'status': SmsStatus.cancelled.code,
        'last_error': correctedAbsenceMessage,
        'not_before': null,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // دخول التلميذ وتأخره
  // ---------------------------------------------------------------------------

  /// بعدها لا معنى لإخبار الوليّ بأن ابنه دخل الآن (مسح دون إنترنت، أو دخول ليلي أجّلته ساعات الهدوء).
  static const Duration entryLifetime = Duration(hours: 2);

  /// ينتظرها هاتف الإرسال قبل أن يضع رسالة مسحٍ وصله، فتصل قبلها رسالة الجهاز الذي مسح إن وضعها.
  static const Duration entrySettling = Duration(minutes: 1);

  static const String correctedEntryMessage =
      'صُحّح تسجيل الحضور قبل إرسال الرسالة.';
  static const String expiredEntryMessage =
      'مضى على الدخول أكثر من ساعتين فلم تُرسل رسالته.';

  static const String deletedPaymentMessage = 'حُذفت الدفعة قبل إرسال رسالتها.';
  static const String startedSessionMessage =
      'بدأت الحصة قبل أن يخرج خبر تغييرها فلم تُرسل رسالته.';

  static const String _entryEvent = 'student_entry';
  static const String _lateEvent = 'student_late';
  static const String _classEntryEvent = 'class_entry';
  static const String _classLateEvent = 'class_late';
  static const String _classScheduleEvent = 'class_schedule';

  /// دخل التلميذ ببطاقته إلى حصة فوج: رسالة «دخل» واحدة لكل حصة، تخرج وحدها. وإن تأخر توضع معها رسالة
  /// «تأخر» تنتظر اختيار المدير. [lateMinutes] يعرفها ماسح المدخل وحده؛ من مسح من ورقة الحصة لا يعرف متى
  /// دخلوا.
  Future<bool> studentEntered({
    required String sessionId,
    required String studentId,
    required DateTime at,
    int lateMinutes = 0,
  }) async {
    final session = await db
        .customSelect(
          'SELECT sub.name AS subject FROM sessions se '
          'JOIN groups g ON g.id = se.group_id '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE se.id = ?',
          variables: [Variable<String>(sessionId)],
          readsFrom: {db.sessions, db.groups, db.subjects},
        )
        .getSingleOrNull();
    final student = await _studentContact(studentId);
    if (session == null || student == null) return false;
    final values = _entryValues(
      student,
      session.read<String>('subject'),
      at,
      lateMinutes,
    );
    if (lateMinutes > 0) {
      await _enqueueTemplate(
        phone: student.phone,
        key: SmsTemplateKeys.attendanceLate,
        eventKey: '$_lateEvent:$sessionId:$studentId',
        values: values,
        repeatable: true,
        status: SmsStatus.review,
      );
    }
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.attendancePresent,
      eventKey: '$_entryEvent:$sessionId:$studentId',
      values: values,
      repeatable: true,
    );
  }

  /// دخل التلميذ ببطاقته إلى حصة قسمه. يوم القسم متصل، فلا رسالة لكل حصة: «دخل» لأول حضور له في اليوم
  /// وحده، والتأخر عن أي حصة ينتظر اختيار المدير.
  Future<bool> studentEnteredClass({
    required String sessionId,
    required String studentId,
    required DateTime at,
    int lateMinutes = 0,
  }) async {
    await classLate(
      sessionId: sessionId,
      studentId: studentId,
      minutes: lateMinutes,
    );
    final session = await _classSession(sessionId);
    final student = await _studentContact(studentId);
    if (session == null || student == null) return false;
    final date = session.read<String>('date');
    final before = await db
        .customSelect(
          'SELECT 1 FROM class_attendance a '
          'JOIN class_sessions se ON se.id = a.session_id '
          'WHERE a.student_id = ? AND se.date = ? AND se.id <> ? '
          "AND a.status = 'present' AND a.deleted_at IS NULL "
          'AND se.deleted_at IS NULL LIMIT 1',
          variables: [
            Variable<String>(studentId),
            Variable<String>(date),
            Variable<String>(sessionId),
          ],
          readsFrom: {db.classAttendance, db.classSessions},
        )
        .getSingleOrNull();
    if (before != null) return false;
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.attendancePresent,
      eventKey: '$_classEntryEvent:$date:$studentId',
      values: _entryValues(
        student,
        session.read<String>('subject'),
        at,
        lateMinutes,
      ),
      repeatable: true,
    );
  }

  static Map<String, String> _entryValues(
    _StudentContact student,
    String subject,
    DateTime at,
    int lateMinutes,
  ) => {
    'name': student.name,
    'subject': subject,
    'date': DateKey.of(at),
    'time': DateKey.formatMinutes(DateKey.minutesOf(at)),
    'minutes': '$lateMinutes',
  };

  /// يضع رسالة الدخول لكل بطاقة مسحها جهاز لا يضع الرسائل: هاتف الأستاذ وورقة الحصة. يُستدعى دورياً
  /// ولا يعمل إلا على الهاتف المعيَّن للإرسال، فلا يضعها جهازان. لا يُعرف من السجل متى دخل من مسحه
  /// أستاذه، فلا رسالة تأخر من هنا. يعيد عدد ما وُضع.
  Future<int> studentEntriesDue(DateTime now) async {
    final since = await _entriesSince(now);
    final until = now.subtract(entrySettling).millisecondsSinceEpoch;
    if (since == null || since > until) return 0;
    // رسالة أُلغيت قبل هذا المسح لا تمنعه: مُسحت البطاقة خطأً ثم جاء صاحبها.
    String without(String eventKey, {required String scannedAt}) =>
        'NOT EXISTS (SELECT 1 FROM sms_queue q WHERE q.event_key = $eventKey '
        "AND (q.status <> 'cancelled' OR q.updated_at >= $scannedAt))";
    final noEntry = without(
      "'$_entryEvent:' || a.session_id || ':' || a.student_id",
      scannedAt: 'a.scanned_at',
    );
    final noClassEntry = without(
      "'$_classEntryEvent:' || se.date || ':' || a.student_id",
      scannedAt: 'a.updated_at',
    );
    final noClassLate = without(
      "'$_classLateEvent:' || a.session_id || ':' || a.student_id",
      scannedAt: 'a.updated_at',
    );
    final span = [Variable<int>(since), Variable<int>(until)];
    final groups = await db
        .customSelect(
          'SELECT a.session_id, a.student_id, a.scanned_at FROM attendance a '
          "WHERE a.method = 'qr' AND a.status = 'present' "
          'AND a.deleted_at IS NULL '
          'AND a.scanned_at >= ? AND a.scanned_at <= ? AND $noEntry '
          'ORDER BY a.scanned_at',
          variables: span,
          readsFrom: {db.attendance, db.smsQueue},
        )
        .get();
    // حضور الأقسام بلا وقت دخول: وقت كتابته هو وقت المسح.
    final classes = await db
        .customSelect(
          'SELECT a.session_id, a.student_id, a.updated_at, '
          'CASE WHEN $noClassLate THEN a.late_minutes ELSE 0 END '
          'AS late_minutes FROM class_attendance a '
          'JOIN class_sessions se ON se.id = a.session_id '
          "WHERE a.method = 'qr' AND a.status = 'present' "
          'AND a.deleted_at IS NULL AND se.deleted_at IS NULL '
          'AND a.updated_at >= ? AND a.updated_at <= ? AND $noClassEntry '
          'ORDER BY a.updated_at',
          variables: span,
          readsFrom: {db.classAttendance, db.classSessions, db.smsQueue},
        )
        .get();
    var queued = 0;
    for (final row in groups) {
      if (await studentEntered(
        sessionId: row.read<String>('session_id'),
        studentId: row.read<String>('student_id'),
        at: DateTime.fromMillisecondsSinceEpoch(row.read<int>('scanned_at')),
      )) {
        queued++;
      }
    }
    for (final row in classes) {
      if (await studentEnteredClass(
        sessionId: row.read<String>('session_id'),
        studentId: row.read<String>('student_id'),
        at: DateTime.fromMillisecondsSinceEpoch(row.read<int>('updated_at')),
        lateMinutes: row.read<int>('late_minutes'),
      )) {
        queued++;
      }
    }
    await EntryNotices(db, writer).post();
    return queued;
  }

  /// من أي وقت تُوضع رسائل المسح الذي وصل بالمزامنة؟ من ساعتين، وليس قبل أن يفعّل المدير هذا النوع.
  /// `null` إن كان معطّلاً أو لم يكن هذا الجهاز هو المعيَّن للإرسال.
  Future<int?> _entriesSince(DateTime now) async {
    if (!await SmsKindPolicy(
      db,
      writer,
    ).isEnabled(SmsTemplateKeys.attendancePresent)) {
      return null;
    }
    final rows =
        await (db.select(db.settings)..where(
              (s) =>
                  s.key.isIn(const [
                    SettingKeys.smsDisabledKinds,
                    SettingKeys.smsSenderDevice,
                  ]) &
                  s.deletedAt.isNull(),
            ))
            .get();
    SettingRow? setting(String key) =>
        rows.where((row) => row.key == key).firstOrNull;
    final sender = setting(SettingKeys.smsSenderDevice)?.value.trim() ?? '';
    if (sender.isEmpty || sender != await DevicePreferences(db).deviceId()) {
      return null;
    }
    final enabledAt = setting(SettingKeys.smsDisabledKinds)?.updatedAt ?? 0;
    final oldest = now.subtract(entryLifetime).millisecondsSinceEpoch;
    return enabledAt > oldest ? enabledAt : oldest;
  }

  /// لماذا لا تُرسل رسالة الدخول أو التأخر أو الدفع أو تغيير حصة القسم [message] الآن؟ `null` إن بقيت صحيحة، أو
  /// لم تكن منها.
  ///
  /// تُسأل قبيل الإرسال، فيكفي سؤال واحد عن كل طريق يتغيّر به السجل (تصحيح، حذف، تراجع، جهاز آخر).
  Future<String?> obsolete(SmsQueueRow message, DateTime now) async {
    final parts = (message.eventKey ?? '').split(':');
    if (parts.length == 2) return _paymentObsolete(parts.first, parts.last);
    if (parts.length == 4 && parts.first == _classScheduleEvent) {
      return _classChangeObsolete(parts[1], now);
    }
    if (parts.length != 3) return null;
    final [event, scope, studentId] = parts;
    final query = switch (event) {
      _entryEvent || _lateEvent =>
        'SELECT a.status, a.deleted_at, '
            'COALESCE(a.scanned_at, a.updated_at) AS at FROM attendance a '
            'WHERE a.session_id = ? AND a.student_id = ?',
      _classLateEvent =>
        'SELECT a.status, a.deleted_at, a.updated_at AS at '
            'FROM class_attendance a '
            'WHERE a.session_id = ? AND a.student_id = ?',
      _classEntryEvent =>
        'SELECT a.status, a.deleted_at, a.updated_at AS at '
            'FROM class_attendance a '
            'JOIN class_sessions se ON se.id = a.session_id '
            'WHERE se.date = ? AND a.student_id = ?',
      _ => null,
    };
    if (query == null) return null;
    final rows = await db
        .customSelect(
          query,
          variables: [Variable<String>(scope), Variable<String>(studentId)],
          readsFrom: {db.attendance, db.classAttendance, db.classSessions},
        )
        .get();
    final entered = [
      for (final row in rows)
        if (row.read<int?>('deleted_at') == null &&
            row.read<String>('status') == AttendanceStatus.present.code)
          row.read<int>('at'),
    ];
    if (entered.isEmpty) {
      // لا سجل ولا أثر حذف: الرسالة وصلت بالمزامنة قبل حضورها.
      final corrected =
          rows.isNotEmpty ||
          ((event == _entryEvent || event == _lateEvent) &&
              await _purged(
                'attendance',
                StableId.attendance(scope, studentId),
              ));
      if (corrected) return correctedEntryMessage;
      entered.add(message.createdAt);
    }
    if (message.kind != SmsTemplateKeys.attendancePresent) return null;
    final first = entered.reduce((a, b) => a < b ? a : b);
    final age = now.millisecondsSinceEpoch - first;
    if (age > entryLifetime.inMilliseconds) return expiredEntryMessage;
    return await EntryNotices(db, writer).told(message, now) ?? false
        ? EntryNotices.toldInAppMessage
        : null;
  }

  /// إلغاء حصة قسم أو نقلها لا ينفع خبره بعد بدايتها.
  Future<String?> _classChangeObsolete(String sessionId, DateTime now) async {
    final session = await (db.select(
      db.classSessions,
    )..where((s) => s.id.equals(sessionId))).getSingleOrNull();
    if (session == null) return null;
    final start = DateKey.parse(session.date)
        .add(Duration(minutes: session.startMinutes));
    return now.isBefore(start) ? null : startedSessionMessage;
  }

  /// حدث رسالة الدفع ← جدول سجلها.
  static const Map<String, String> _paymentTables = {
    'payment_receipt': 'payments',
    'class_payment': 'class_fee_payments',
    'event_payment': 'event_payments',
    'teacher_payment': 'teacher_payments',
    'class_teacher_payment': 'class_teacher_payments',
    'staff_debt_payment': 'staff_debts',
  };

  Future<String?> _paymentObsolete(String event, String id) async {
    final table = _paymentTables[event];
    if (table == null) return null;
    final row = await db
        .customSelect(
          'SELECT deleted_at FROM $table WHERE id = ?',
          variables: [Variable<String>(id)],
        )
        .getSingleOrNull();
    // لا سجل ولا أثر حذف: الرسالة وصلت بالمزامنة قبل دفعتها.
    final deleted = row == null
        ? await _purged(table, id)
        : row.read<int?>('deleted_at') != null;
    return deleted ? deletedPaymentMessage : null;
  }

  Future<bool> _purged(String table, String id) async =>
      await db
          .customSelect(
            'SELECT 1 FROM deleted_records WHERE entity = ? '
            'AND target_id = ? AND deleted_at IS NULL LIMIT 1',
            variables: [Variable<String>(table), Variable<String>(id)],
            readsFrom: {db.deletedRecords},
          )
          .getSingleOrNull() !=
      null;

  /// عند بلوغ الحد، يخبر كل وليّ منتظراً مرة واحدة في هذا الحدث.
  Future<int> waitingThreshold({
    required String listId,
    required int reachedAt,
  }) async {
    final list = await db
        .customSelect(
          'SELECT sub.name AS subject, lv.name AS level '
          'FROM waiting_lists l JOIN subjects sub ON sub.id = l.subject_id '
          'LEFT JOIN levels lv ON lv.id = l.level_id WHERE l.id = ?',
          variables: [Variable<String>(listId)],
          readsFrom: {db.waitingLists, db.subjects, db.levels},
        )
        .getSingleOrNull();
    if (list == null) return 0;
    final level = list.read<String?>('level');
    final subject = level == null
        ? list.read<String>('subject')
        : '${list.read<String>('subject')} · $level';
    final students = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, s.parent_phone '
          'FROM waiting_entries e JOIN students s ON s.id = e.student_id '
          'WHERE e.waiting_list_id = ? AND e.deleted_at IS NULL '
          'AND s.deleted_at IS NULL ORDER BY e.added_at, e.id',
          variables: [Variable<String>(listId)],
          readsFrom: {db.waitingEntries, db.students},
        )
        .get();
    final namesByPhone = <String, Set<String>>{};
    for (final student in students) {
      final phone = student.read<String>('parent_phone');
      if (!PhoneNumbers.isValid(phone)) continue;
      namesByPhone
          .putIfAbsent(PhoneNumbers.toInternational(phone), () => <String>{})
          .add(
            '${student.read<String>('first_name')} '
            '${student.read<String>('last_name')}',
          );
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.waitingThreshold,
        eventKey: 'waiting_threshold:$listId:$reachedAt:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': subject,
          'count': '${students.length}',
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// عند إنشاء مجموعة جديدة، يخبر أولياء التلاميذ المنتظرين للمادة.
  Future<int> groupCreated(String groupId) async {
    final group = await db
        .customSelect(
          'SELECT g.number, g.subject_id, ${GroupSql.subjectLabel} AS subject '
          'FROM groups g JOIN subjects sub ON sub.id = g.subject_id '
          'WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingleOrNull();
    if (group == null) return 0;
    final rows = await db
        .customSelect(
          'SELECT DISTINCT s.id, s.first_name, s.last_name, s.parent_phone '
          'FROM waiting_lists l JOIN waiting_entries e '
          'ON e.waiting_list_id = l.id AND e.deleted_at IS NULL '
          'JOIN students s ON s.id = e.student_id AND s.deleted_at IS NULL '
          'WHERE l.subject_id = ? AND l.deleted_at IS NULL '
          'ORDER BY s.last_name, s.first_name, s.id',
          variables: [Variable<String>(group.read<String>('subject_id'))],
          readsFrom: {db.waitingLists, db.waitingEntries, db.students},
        )
        .get();
    final slots =
        await (db.select(db.groupSlots)
              ..where(
                (slot) =>
                    slot.groupId.equals(groupId) & slot.deletedAt.isNull(),
              )
              ..orderBy([
                (slot) => OrderingTerm.asc(slot.weekday),
                (slot) => OrderingTerm.asc(slot.startMinutes),
              ]))
            .get();
    final schedule = slots
        .map(
          (slot) =>
              '${_weekdays[slot.weekday]} '
              '${DateKey.formatMinutes(slot.startMinutes)}–'
              '${DateKey.formatMinutes(slot.endMinutes)}',
        )
        .join('، ');

    final namesByPhone = <String, Set<String>>{};
    for (final student in rows) {
      final phone = student.read<String>('parent_phone');
      if (!PhoneNumbers.isValid(phone)) continue;
      namesByPhone
          .putIfAbsent(PhoneNumbers.toInternational(phone), () => <String>{})
          .add(
            '${student.read<String>('first_name')} '
            '${student.read<String>('last_name')}',
          );
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.groupCreated,
        eventKey: 'group_created:$groupId:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': group.read<String>('subject'),
          'group': '${group.read<int>('number')}',
          'schedule': schedule.isEmpty ? 'يُحدَّد لاحقاً' : schedule,
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// هاتف المدير: رقم دخول حساب صاحب المدرسة (إن بُني من هاتف)، أو `null`.
  ///
  /// لا يُحفظ رقم المدير في الإعدادات (جدول `settings` مقروء لكل الأدوار)؛ حساب الدخول هو مصدره.
  Future<String?> managerPhone() async {
    final owner =
        await (db.select(db.userAccounts)
              ..where(
                (a) =>
                    a.role.equals(UserRole.owner.code) & a.deletedAt.isNull(),
              )
              ..orderBy([(a) => OrderingTerm.asc(a.createdAt)])
              ..limit(1))
            .getSingleOrNull();
    return owner == null ? null : LoginCredentials.phoneOfEmail(owner.email);
  }

  /// عند اكتمال فوج منتظِر: رسالة إلى هاتف المدير بأن عدد تلاميذه بلغ المطلوب ويُحدَّد تاريخ أول
  /// حصة. مرة واحدة لكل فوج. يعيد `false` إن لم يكن للمدير رقم معروف أو أوقف المدير هذا النوع.
  Future<bool> groupReady({required String groupId, required int count}) async {
    final group = await db
        .customSelect(
          'SELECT g.number, g.waiting_target, '
          '${GroupSql.subjectLabel} AS subject FROM groups g '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects, db.levels},
        )
        .getSingleOrNull();
    if (group == null) return false;
    final phone = await managerPhone();
    if (phone == null) return false;
    return _enqueueTemplate(
      phone: phone,
      key: SmsTemplateKeys.groupReady,
      eventKey: 'group_ready:$groupId',
      values: {
        'subject': group.read<String>('subject'),
        'group': '${group.read<int>('number')}',
        'count': '$count',
        'target': '${group.read<int?>('waiting_target') ?? count}',
      },
    );
  }

  /// عند تحديد تاريخ أول حصة لفوج منتظِر: يخبر أولياء تلاميذه بالموعد.
  Future<int> groupStarted({
    required String groupId,
    required String firstDate,
  }) async {
    final group = await db
        .customSelect(
          'SELECT ${GroupSql.subjectLabel} AS subject FROM groups g '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects, db.levels},
        )
        .getSingleOrNull();
    if (group == null) return 0;
    final contacts = await _groupStudentContacts(groupId);
    final slots =
        await (db.select(db.groupSlots)
              ..where(
                (slot) =>
                    slot.groupId.equals(groupId) & slot.deletedAt.isNull(),
              )
              ..orderBy([
                (slot) => OrderingTerm.asc(slot.weekday),
                (slot) => OrderingTerm.asc(slot.startMinutes),
              ]))
            .get();
    final schedule = slots
        .map(
          (slot) =>
              '${_weekdays[slot.weekday]} '
              '${DateKey.formatMinutes(slot.startMinutes)}–'
              '${DateKey.formatMinutes(slot.endMinutes)}',
        )
        .join('، ');
    final namesByPhone = <String, Set<String>>{};
    for (final student in contacts.values) {
      if (!PhoneNumbers.isValid(student.phone)) continue;
      namesByPhone
          .putIfAbsent(PhoneNumbers.toInternational(student.phone), () => {})
          .add(student.name);
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.groupStarted,
        eventKey: 'group_started:$groupId:$firstDate:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': group.read<String>('subject'),
          'date': firstDate,
          'schedule': schedule.isEmpty ? 'تُحدَّد لاحقاً' : schedule,
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// يخبر أولياء المجموعة باكتمال الدورة، مع الباقي على كل تلميذ.
  Future<int> cycleCompleted({
    required String groupId,
    required int cycleNumber,
  }) async {
    final group = await db
        .customSelect(
          'SELECT g.subject_id, sub.name AS subject FROM groups g '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingleOrNull();
    if (group == null) return 0;
    final dues = await DuesService(
      db,
      writer,
    ).cycleDues(groupId: groupId, cycleNumber: cycleNumber);
    final contacts = await _groupStudentContacts(groupId);
    final namesByPhone = <String, Set<String>>{};
    final amountsByPhone = <String, int>{};
    for (final due in dues) {
      final student = contacts[due.studentId];
      if (student == null || !PhoneNumbers.isValid(student.phone)) continue;
      final phone = PhoneNumbers.toInternational(student.phone);
      namesByPhone.putIfAbsent(phone, () => <String>{}).add(student.name);
      amountsByPhone.update(
        phone,
        (amount) => amount + due.remaining,
        ifAbsent: () => due.remaining,
      );
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.cycleCompleted,
        eventKey: 'cycle_completed:$groupId:$cycleNumber:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': group.read<String>('subject'),
          'cycle': '$cycleNumber',
          'amount': Money.format(amountsByPhone[entry.key]!),
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// يذكّر مرة واحدة بعد بلوغ عدد الحصص المحدد في إعدادات المدرسة.
  Future<int> paymentReminders({
    required String groupId,
    required int cycleNumber,
  }) async {
    final group = await db
        .customSelect(
          'SELECT sub.name AS subject FROM groups g '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingleOrNull();
    if (group == null) return 0;
    final dues = await DuesService(
      db,
      writer,
    ).cycleDues(groupId: groupId, cycleNumber: cycleNumber, unpaidOnly: true);
    final contacts = await _groupStudentContacts(groupId);
    final namesByPhone = <String, Set<String>>{};
    final amountsByPhone = <String, int>{};
    for (final due in dues) {
      final student = contacts[due.studentId];
      if (student == null || !PhoneNumbers.isValid(student.phone)) continue;
      final phone = PhoneNumbers.toInternational(student.phone);
      namesByPhone.putIfAbsent(phone, () => <String>{}).add(student.name);
      amountsByPhone.update(
        phone,
        (amount) => amount + due.remaining,
        ifAbsent: () => due.remaining,
      );
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.paymentReminder,
        eventKey: 'payment_reminder:$groupId:$cycleNumber:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': group.read<String>('subject'),
          'cycle': '$cycleNumber',
          'amount': Money.format(amountsByPhone[entry.key]!),
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// يضع رسالة الوصل لولي التلميذ بعد حفظ الدفعة بنجاح.
  Future<bool> paymentReceipt(PaymentRow payment) async {
    final student = await _studentContact(payment.studentId);
    if (student == null) return false;
    final type = PaymentType.fromCode(payment.type);
    var item = type.label;
    var subject = '';
    switch (type) {
      case PaymentType.month:
        final row = await db
            .customSelect(
              'SELECT sub.name FROM groups g JOIN subjects sub '
              'ON sub.id = g.subject_id WHERE g.id = ?',
              variables: [Variable<String>(payment.groupId!)],
              readsFrom: {db.groups, db.subjects},
            )
            .getSingleOrNull();
        subject = row?.read<String>('name') ?? '';
        item = '$subject · الدورة ${payment.cycleNumber}';
      case PaymentType.registrationFee:
        item = 'حقوق التسجيل ${payment.periodKey}';
      case PaymentType.transport:
        item = 'النقل ${payment.periodKey}';
      case PaymentType.session:
        final row = await db
            .customSelect(
              'SELECT sub.name FROM groups g JOIN subjects sub '
              'ON sub.id = g.subject_id WHERE g.id = ?',
              variables: [Variable<String>(payment.groupId!)],
              readsFrom: {db.groups, db.subjects},
            )
            .getSingleOrNull();
        subject = row?.read<String>('name') ?? '';
        item = 'حصة واحدة · $subject';
    }
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.paymentReceipt,
      eventKey: 'payment_receipt:${payment.id}',
      values: {
        'name': student.name,
        'receipt': payment.receiptNumber,
        'amount': Money.format(payment.amount),
        'item': item,
        'subject': subject,
      },
    );
  }

  /// وصل دفع حقوق فعالية لوليّ التلميذ (قالب وصل الدفع).
  Future<bool> eventPaymentReceipt(EventPaymentRow payment) async {
    final student = await _studentContact(payment.studentId);
    if (student == null) return false;
    final event = await (db.select(
      db.schoolEvents,
    )..where((e) => e.id.equals(payment.eventId))).getSingleOrNull();
    final title = event?.title ?? '';
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.paymentReceipt,
      eventKey: 'event_payment:${payment.id}',
      values: {
        'name': student.name,
        'receipt': payment.receiptNumber,
        'amount': Money.format(payment.amount),
        'item': 'فعالية $title',
        'subject': title,
      },
    );
  }

  /// استلم الأستاذ [amount] عن [item]: رسالة إلى هاتفه. [event] و[id] سجل الدفع ([_paymentTables]).
  Future<bool> teacherPaid({
    required String event,
    required String id,
    required String teacherId,
    required int amount,
    required String item,
  }) async {
    final teacher =
        await (db.select(db.teachers)
              ..where((t) => t.id.equals(teacherId) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (teacher == null) return false;
    return _enqueueTemplate(
      phone: teacher.phone,
      key: SmsTemplateKeys.teacherPaid,
      eventKey: '$event:$id',
      values: {
        'name': teacher.name,
        'amount': Money.format(amount),
        'item': item,
      },
    );
  }

  /// استلم أستاذ الفوج [groupId] ماله عن حصصه.
  Future<bool> groupTeacherPaid({
    required String event,
    required String id,
    required String teacherId,
    required String groupId,
    required int amount,
    String receipt = '',
  }) async {
    final group = await db
        .customSelect(
          'SELECT g.number, ${GroupSql.subjectLabel} AS subject '
          'FROM groups g LEFT JOIN subjects sub ON sub.id = g.subject_id '
          'WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingleOrNull();
    return teacherPaid(
      event: event,
      id: id,
      teacherId: teacherId,
      amount: amount,
      item: [
        if (group != null)
          '${group.read<String?>('subject') ?? ''} '
              '(الفوج ${group.read<int>('number')})',
        if (receipt.isNotEmpty) 'وصل $receipt',
      ].join('، '),
    );
  }

  /// يرسل قرار الموافقة لوليّ كل مجموعة، برسالة واحدة لكل رقم هاتف.
  Future<int> requestApproved({
    required String requestId,
    required String groupId,
    required String summary,
  }) async {
    final group = await db
        .customSelect(
          'SELECT g.number, ${GroupSql.subjectLabel} AS subject FROM groups g '
          'JOIN subjects sub ON sub.id = g.subject_id WHERE g.id = ?',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingleOrNull();
    if (group == null) return 0;
    final rows = await db
        .customSelect(
          'SELECT s.first_name, s.last_name, s.parent_phone '
          'FROM group_students gs JOIN students s ON s.id = gs.student_id '
          'WHERE gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND gs.left_at IS NULL AND s.deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groupStudents, db.students},
        )
        .get();
    final namesByPhone = <String, Set<String>>{};
    for (final row in rows) {
      final phone = row.read<String>('parent_phone');
      if (!PhoneNumbers.isValid(phone)) continue;
      namesByPhone
          .putIfAbsent(PhoneNumbers.toInternational(phone), () => <String>{})
          .add(
            '${row.read<String>('first_name')} ${row.read<String>('last_name')}',
          );
    }
    var queued = 0;
    for (final entry in namesByPhone.entries) {
      final didQueue = await _enqueueTemplate(
        phone: entry.key,
        key: SmsTemplateKeys.requestApproved,
        eventKey: 'request_approved:$requestId:${entry.key}',
        values: {
          'name': entry.value.join('، '),
          'subject': group.read<String>('subject'),
          'group': '${group.read<int>('number')}',
          'summary': summary,
        },
      );
      if (didQueue) queued++;
    }
    return queued;
  }

  /// يرسل الرفض إلى هاتف الأستاذ صاحب الطلب.
  Future<bool> requestRejected({
    required String requestId,
    required String teacherId,
    required String request,
    required String note,
  }) async {
    final teacher =
        await (db.select(db.teachers)..where(
              (row) => row.id.equals(teacherId) & row.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (teacher == null) return false;
    return _enqueueTemplate(
      phone: teacher.phone,
      key: SmsTemplateKeys.requestRejected,
      eventKey: 'request_rejected:$requestId',
      values: {
        'name': teacher.name,
        'request': request,
        'note': note.trim().isEmpty ? 'دون ملاحظة' : note.trim(),
      },
    );
  }

  // ---------------------------------------------------------------------------
  // أقسام المدرسة الخاصة (§4.14)
  // ---------------------------------------------------------------------------

  Future<QueryRow?> _classSession(String sessionId) => db
      .customSelect(
        'SELECT se.class_id, se.date, se.start_minutes, se.end_minutes, '
        'se.status, sub.name AS subject, c.name AS class_name, '
        'l.name AS level_name, r.name AS room '
        'FROM class_sessions se JOIN subjects sub ON sub.id = se.subject_id '
        'JOIN school_classes c ON c.id = se.class_id '
        'JOIN levels l ON l.id = c.level_id '
        'LEFT JOIN class_periods p ON p.id = se.period_id '
        'LEFT JOIN rooms r ON r.id = COALESCE(p.room_id, c.room_id) '
        'WHERE se.id = ?',
        variables: [Variable<String>(sessionId)],
        readsFrom: {
          db.classSessions,
          db.subjects,
          db.schoolClasses,
          db.levels,
          db.classPeriods,
          db.rooms,
        },
      )
      .getSingleOrNull();

  /// مفتاح حدث غياب تلميذ عن حصة قسم.
  static String classAbsentKey(String sessionId, String studentId) =>
      'class_absent:$sessionId:$studentId';

  /// يضع تنبيه غياب لكل تلميذ غيّبه إغلاق حصة القسم، بعد 15 دقيقة من نهايتها (قالب غياب التلميذ).
  Future<int> classAbsent({
    required String sessionId,
    required Iterable<String> studentIds,
  }) async {
    final wanted = studentIds.toSet();
    if (wanted.isEmpty) return 0;
    final session = await _classSession(sessionId);
    if (session == null) return 0;
    final rows = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, s.parent_phone '
          'FROM class_attendance a JOIN students s ON s.id = a.student_id '
          'WHERE a.session_id = ? AND a.status = ? AND a.deleted_at IS NULL '
          'AND s.deleted_at IS NULL',
          variables: [
            Variable<String>(sessionId),
            Variable<String>(AttendanceStatus.absent.code),
          ],
          readsFrom: {db.classAttendance, db.students},
        )
        .get();
    final date = session.read<String>('date');
    final notBeforeAt = DateKey.parse(date).add(
      Duration(
        minutes: session.read<int>('end_minutes') + absenceDelay.inMinutes,
      ),
    );
    var queued = 0;
    for (final student in rows) {
      final studentId = student.read<String>('id');
      if (!wanted.contains(studentId)) continue;
      if (await _enqueueTemplate(
        phone: student.read<String>('parent_phone'),
        key: SmsTemplateKeys.attendanceAbsent,
        eventKey: classAbsentKey(sessionId, studentId),
        values: {
          'name':
              '${student.read<String>('first_name')} '
              '${student.read<String>('last_name')}',
          'subject': session.read<String>('subject'),
          'date': date,
        },
        notBeforeAt: notBeforeAt,
      )) {
        queued++;
      }
    }
    return queued;
  }

  /// تنبيه غياب قسم لم يُرسل بعد (لإلغائه إن صُحّح الحضور).
  Future<SmsQueueRow?> pendingClassAbsence({
    required String sessionId,
    required String studentId,
  }) =>
      (db.select(db.smsQueue)..where(
            (sms) =>
                sms.eventKey.equals(classAbsentKey(sessionId, studentId)) &
                sms.status.equals(SmsStatus.pending.code),
          ))
          .getSingleOrNull();

  /// يلغي تنبيه غياب مؤجلاً قرأه [pendingClassAbsence].
  Future<bool> cancelQueued(SmsQueueRow row) => writer.patch(
    db.smsQueue,
    key: {'id': row.id},
    values: {
      'status': SmsStatus.cancelled.code,
      'last_error': correctedAbsenceMessage,
      'not_before': null,
    },
  );

  /// يلغي تنبيه غياب حصة القسم إن صُحّح الحضور قبل إرساله.
  Future<bool> cancelPendingClassAbsence({
    required String sessionId,
    required String studentId,
  }) async {
    final row = await pendingClassAbsence(
      sessionId: sessionId,
      studentId: studentId,
    );
    return row != null && await cancelQueued(row);
  }

  /// تأخر تلميذ عن حصة قسم: تنتظر اختيار المدير.
  Future<bool> classLate({
    required String sessionId,
    required String studentId,
    required int minutes,
  }) async {
    if (minutes <= 0) return false;
    final session = await _classSession(sessionId);
    final student = await _studentContact(studentId);
    if (session == null || student == null) return false;
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.classLate,
      eventKey: '$_classLateEvent:$sessionId:$studentId',
      values: {
        'name': student.name,
        'subject': session.read<String>('subject'),
        'date': session.read<String>('date'),
        'minutes': '$minutes',
      },
      repeatable: true,
      status: SmsStatus.review,
    );
  }

  /// وصل دفع رسوم القسم لوليّ التلميذ (قالب وصل الدفع).
  Future<bool> classPaymentReceipt(ClassFeePaymentRow payment) async {
    final student = await _studentContact(payment.studentId);
    if (student == null) return false;
    final fee = await db
        .customSelect(
          'SELECT f.from_date, f.to_date, c.name AS class_name, '
          'l.name AS level_name FROM class_fee_periods f '
          'JOIN school_classes c ON c.id = f.class_id '
          'JOIN levels l ON l.id = c.level_id WHERE f.id = ?',
          variables: [Variable<String>(payment.feeId)],
          readsFrom: {db.classFeePeriods, db.schoolClasses, db.levels},
        )
        .getSingleOrNull();
    final className = fee == null
        ? ''
        : '${fee.read<String>('level_name')} - ${fee.read<String>('class_name')}';
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.paymentReceipt,
      eventKey: 'class_payment:${payment.id}',
      values: {
        'name': student.name,
        'receipt': payment.receiptNumber,
        'amount': Money.format(payment.amount),
        'item': fee == null
            ? 'رسوم القسم'
            : 'رسوم القسم $className من ${fee.read<String>('from_date')} '
                  'إلى ${fee.read<String>('to_date')}',
        'subject': className,
      },
    );
  }

  /// يذكّر أولياء المتأخرين في رسوم الأقسام [late] (قالب تذكير المستحقات)، مرة لكل تلميذ وقسم في
  /// اليوم [date]. يعيد عدد الرسائل الموضوعة.
  Future<int> classFeeReminders(
    Iterable<LateClassFee> late, {
    required String date,
  }) async {
    var queued = 0;
    for (final item in late) {
      if (await _enqueueTemplate(
        phone: item.parentPhone,
        key: SmsTemplateKeys.paymentReminder,
        eventKey: 'class_fee_reminder:${item.classId}:${item.studentId}:$date',
        values: {
          'name': item.studentName,
          'subject': 'رسوم القسم ${item.className}',
          'cycle': '',
          'amount': Money.format(item.owed),
        },
      )) {
        queued++;
      }
    }
    return queued;
  }

  /// التذكير الآلي الأسبوعي (كل أحد) إن فعّله المدير في الإعدادات.
  Future<int> classFeeAutoReminders(DateTime now) async {
    if (now.weekday != DateTime.sunday) return 0;
    final settings = await SettingsService(db, writer).load();
    if (!settings.privateClassesEnabled || !settings.classFeeAutoReminder) {
      return 0;
    }
    final late = await ClassFeeService(
      db,
      writer,
      clock: () => now,
    ).watchLate(graceDays: settings.classFeeGraceDays).first;
    return classFeeReminders(late, date: DateKey.of(now));
  }

  /// يخبر أولياء تلاميذ القسم بإلغاء حصة أو بحصة تعويضية (أو باستعادة حصة ملغاة).
  Future<int> classScheduleChange(String sessionId) async {
    final session = await _classSession(sessionId);
    if (session == null) return 0;
    final date = session.read<String>('date');
    final status = session.read<String>('status');
    final time =
        '${DateKey.formatMinutes(session.read<int>('start_minutes'))}'
        '–${DateKey.formatMinutes(session.read<int>('end_minutes'))}';
    final students = await db
        .customSelect(
          'SELECT s.first_name, s.last_name, s.parent_phone '
          'FROM class_students cs JOIN students s ON s.id = cs.student_id '
          'WHERE cs.class_id = ? AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL AND s.deleted_at IS NULL',
          variables: [Variable<String>(session.read<String>('class_id'))],
          readsFrom: {db.classStudents, db.students},
        )
        .get();
    final names = <String, Set<String>>{};
    for (final row in students) {
      final phone = row.read<String>('parent_phone');
      if (!PhoneNumbers.isValid(phone)) continue;
      names
          .putIfAbsent(PhoneNumbers.toInternational(phone), () => <String>{})
          .add(
            '${row.read<String>('first_name')} ${row.read<String>('last_name')}',
          );
    }
    var queued = 0;
    for (final entry in names.entries) {
      final values = {
        'name': entry.value.join('، '),
        'subject': session.read<String>('subject'),
        'date': '${_weekdays[DateKey.weekday(date)]} $date',
        'time': time,
        'room':
            session.readNullable<String>('room') ??
            '${session.read<String>('level_name')} - '
                '${session.read<String>('class_name')}',
      };
      if (await _enqueueTemplate(
        phone: entry.key,
        key: status == 'cancelled'
            ? SmsTemplateKeys.classCancelled
            : SmsTemplateKeys.scheduleChange,
        eventKey: '$_classScheduleEvent:$sessionId:$status:${entry.key}',
        values: values,
      )) {
        queued++;
      }
    }
    return queued;
  }

  /// ملاحظة أستاذ لوليّ تلميذ (§4.16).
  Future<bool> teacherNote(String noteId) async {
    final row = await db
        .customSelect(
          'SELECT n.body, n.student_id, t.name AS teacher FROM student_notes n '
          'JOIN teachers t ON t.id = n.teacher_id WHERE n.id = ? '
          'AND n.deleted_at IS NULL AND n.hidden_at IS NULL',
          variables: [Variable<String>(noteId)],
          readsFrom: {db.studentNotes, db.teachers},
        )
        .getSingleOrNull();
    if (row == null) return false;
    final student = await _studentContact(row.read<String>('student_id'));
    if (student == null) return false;
    return _enqueueTemplate(
      phone: student.phone,
      key: SmsTemplateKeys.teacherNote,
      eventKey: 'teacher_note:$noteId',
      values: {
        'name': student.name,
        'teacher': row.read<String>('teacher'),
        'note': row.read<String>('body').trim(),
      },
    );
  }

  /// يضع رسالة لكل ملاحظة أستاذ جديدة (آخر 48 ساعة، غير مخفية) لم تُوضع بعد. يُستدعى دورياً على
  /// جهاز الإدارة لأن الملاحظة تُكتب في تطبيق الأستاذ وتصل بالمزامنة. يعيد عدد ما وُضع.
  Future<int> teacherNotesDue(DateTime now) async {
    final since = now
        .subtract(const Duration(hours: 48))
        .millisecondsSinceEpoch;
    final rows = await db
        .customSelect(
          'SELECT n.id FROM student_notes n WHERE n.deleted_at IS NULL '
          'AND n.hidden_at IS NULL AND n.created_at >= ? '
          'AND NOT EXISTS (SELECT 1 FROM sms_queue q WHERE q.event_key = '
          "'teacher_note:' || n.id) ORDER BY n.created_at",
          variables: [Variable<int>(since)],
          readsFrom: {db.studentNotes, db.smsQueue},
        )
        .get();
    var queued = 0;
    for (final row in rows) {
      if (await teacherNote(row.read<String>('id'))) queued++;
    }
    return queued;
  }

  /// يلغي رسالة ملاحظة لم تُرسل بعد (حين تُخفيها الإدارة).
  Future<bool> cancelTeacherNote(String noteId) async {
    final row =
        await (db.select(db.smsQueue)..where(
              (sms) =>
                  sms.eventKey.equals('teacher_note:$noteId') &
                  sms.status.equals(SmsStatus.pending.code),
            ))
            .getSingleOrNull();
    if (row == null) return false;
    return writer.patch(
      db.smsQueue,
      key: {'id': row.id},
      values: {
        'status': SmsStatus.cancelled.code,
        'last_error': 'أخفت الإدارة الملاحظة',
        'not_before': null,
      },
    );
  }

  Future<_StudentContact?> _studentContact(String studentId) async {
    final row =
        await (db.select(db.students)..where(
              (student) =>
                  student.id.equals(studentId) & student.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    return _StudentContact(
      name: '${row.firstName} ${row.lastName}',
      phone: row.parentPhone,
    );
  }

  Future<Map<String, _StudentContact>> _groupStudentContacts(
    String groupId,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, s.parent_phone '
          'FROM group_students gs JOIN students s ON s.id = gs.student_id '
          'WHERE gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND s.deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groupStudents, db.students},
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('id'): _StudentContact(
          name:
              '${row.read<String>('first_name')} '
              '${row.read<String>('last_name')}',
          phone: row.read<String>('parent_phone'),
        ),
    };
  }

  /// [repeatable]: حدث قد يضعه جهازان (فمعرّفه من [eventKey])، وقد يعود بعد أن أُلغيت رسالته قبل
  /// إرسالها (تصحيح ثم مسح جديد). ما أُرسل لا يعود أبداً.
  Future<bool> _enqueueTemplate({
    required String phone,
    required String key,
    required String eventKey,
    required Map<String, String> values,
    DateTime? notBeforeAt,
    bool repeatable = false,
    SmsStatus status = SmsStatus.pending,
  }) async {
    if (!PhoneNumbers.isValid(phone)) return false;
    // نوع أوقفه المدير: لا رسالة ولا أثر في الطابور.
    if (!await SmsKindPolicy(db, writer).isEnabled(key)) return false;
    final existing = await (db.select(
      db.smsQueue,
    )..where((row) => row.eventKey.equals(eventKey))).getSingleOrNull();
    // ما حذفه المدير لا يعود.
    if (existing != null &&
        !(repeatable &&
            existing.status == SmsStatus.cancelled.code &&
            existing.deletedAt == null)) {
      return false;
    }
    final school =
        await (db.select(db.settings)..where(
              (setting) =>
                  setting.key.equals(SettingKeys.schoolName) &
                  setting.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    final schoolName = school?.value.trim() ?? '';
    final message = await SmsTemplateRenderer(db).render(key, {
      'school': schoolName.isEmpty ? 'المدرسة' : schoolName,
      ...values,
    }, phone: phone);
    if (message.trim().isEmpty) return false;
    final stamp = writer.now();
    final id =
        existing?.id ??
        (repeatable ? StableId.smsEvent(eventKey) : writer.newId());
    await writer.save(
      db.smsQueue,
      SmsQueueCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        phone: PhoneNumbers.toInternational(phone),
        message: message.trim(),
        attempts: const Value(0),
        lastError: const Value(null),
        status: Value(status.code),
        kind: Value(key),
        notBefore: Value(
          notBeforeAt != null && notBeforeAt.millisecondsSinceEpoch > stamp
              ? notBeforeAt.millisecondsSinceEpoch
              : null,
        ),
        createdBy: Value(writer.actor().userId),
        eventKey: Value(eventKey),
      ),
      key: {'id': id},
    );
    return true;
  }
}

class _StudentContact {
  const _StudentContact({required this.name, required this.phone});

  final String name;
  final String phone;
}
