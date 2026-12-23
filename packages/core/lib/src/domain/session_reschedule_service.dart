import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'cycle_service.dart';
import 'date_key.dart';
import 'enums.dart';
import 'payout_service.dart';
import 'stable_id.dart';

/// موعد حصة قبل تغيير التواريخ وبعده.
class SessionShift {
  const SessionShift({
    required this.session,
    required this.date,
    required this.startMinutes,
    required this.endMinutes,
    required this.roomId,
    required this.hasAttendance,
  });

  /// الحصة كما هي الآن.
  final SessionRow session;

  /// موعدها الجديد `YYYY-MM-DD`.
  final String date;
  final int startMinutes;
  final int endMinutes;
  final String? roomId;

  /// هل سُجّل فيها حضور؟ يبقى معها ويتغيّر تاريخه.
  final bool hasAttendance;

  bool get changed =>
      date != session.date ||
      startMinutes != session.startMinutes ||
      endMinutes != session.endMinutes;
}

/// خطة تغيير تاريخ حصة (R2–R4): الحصة المختارة، وكل حصص الفوج بعدها في أيامه التالية لموعدها
/// الجديد بالترتيب. تُعرض قبل التأكيد.
class ReschedulePlan {
  const ReschedulePlan({required this.groupId, required this.shifts});

  final String groupId;

  /// الحصة المختارة أولاً، ثم ما بعدها بالترتيب الزمني.
  final List<SessionShift> shifts;

  /// ما يتغيّر موعده فعلاً.
  List<SessionShift> get changed => [
    for (final s in shifts)
      if (s.changed) s,
  ];
}

/// تغيير تاريخ حصة من صفحة الفوج، وتحريك الحصص التي بعدها حسب أيام الفوج.
///
/// للموعد (الفوج، التاريخ، الوقت) صف واحد في القاعدة، ومعرّف الحصة محسوم من موعدها؛ لذا تُنقل الحصة
/// إلى صف موعدها الجديد ويُنقل معها كل ما يشير إليها (الحضور، ووسوم الدفع بالحصة، والضيوف، وأرصدة
/// الغياب برخصة، وحضور الأستاذ، وطلبات الحصص)، ثم يُحذف صفها القديم حذفاً ناعماً. الحصة التي يصير
/// موعدها قبل الآن ولم تُغلق تُغلق دون تسجيل غياب أو رسائل (يُسجَّل حضورها من الشبكة)، وحصة مغلقة بلا
/// حضور يصير موعدها قادماً تُفتح من جديد ويُفرَّغ وقتاها الفعليان. الحصص الملغاة تبقى أيامها محجوزة فلا
/// تُبرمج فيها حصة.
class SessionRescheduleService {
  SessionRescheduleService(this.db, this.writer, this.cycles, {this.payouts});

  final AppDatabase db;
  final SyncWriter writer;
  final CycleService cycles;

  /// لإنشاء خلاص الأستاذ إن اكتملت الدورة بالتغيير.
  final PayoutService? payouts;

  static const int _maxDaysAhead = 400;

  /// أول حصة قائمة للفوج (غير ملغاة)، أو `null` إن لم تكن له حصص.
  Future<SessionRow?> firstSession(String groupId) =>
      (db.select(db.sessions)
            ..where(
              (s) =>
                  s.groupId.equals(groupId) &
                  s.deletedAt.isNull() &
                  s.status.equals(SessionStatus.cancelled.code).not(),
            )
            ..orderBy([
              (s) => OrderingTerm(expression: s.date),
              (s) => OrderingTerm(expression: s.startMinutes),
            ])
            ..limit(1))
          .getSingleOrNull();

  /// الخطة دون كتابة شيء. يرمي [StateError] برسالة عربية إن تعذّر التغيير.
  Future<ReschedulePlan> plan(
    String sessionId, {
    required String toDate,
  }) async {
    final target = await (db.select(
      db.sessions,
    )..where((s) => s.id.equals(sessionId))).getSingleOrNull();
    if (target == null || target.deletedAt != null) {
      throw StateError('الحصة غير موجودة');
    }
    if (target.status == SessionStatus.cancelled.code) {
      throw StateError('لا يُغيَّر تاريخ حصة ملغاة');
    }
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(toDate)) {
      throw StateError('تاريخ غير صالح');
    }
    if (toDate == target.date) {
      throw StateError('اختر تاريخاً غير تاريخ الحصة الحالي');
    }
    final live =
        await (db.select(db.sessions)
              ..where(
                (s) =>
                    s.groupId.equals(target.groupId) &
                    s.deletedAt.isNull() &
                    s.status.equals(SessionStatus.cancelled.code).not(),
              )
              ..orderBy([
                (s) => OrderingTerm(expression: s.date),
                (s) => OrderingTerm(expression: s.startMinutes),
              ]))
            .get();
    final index = live.indexWhere((s) => s.id == target.id);
    if (index > 0) {
      final previous = live[index - 1];
      if (toDate.compareTo(previous.date) <= 0) {
        throw StateError(
          'اختر يوماً بعد الحصة السابقة (${shortDate(previous.date)})، '
          'أو غيّر تاريخ تلك أولاً',
        );
      }
    }
    final slots =
        await (db.select(db.groupSlots)
              ..where(
                (s) => s.groupId.equals(target.groupId) & s.deletedAt.isNull(),
              )
              ..orderBy([(s) => OrderingTerm(expression: s.startMinutes)]))
            .get();
    // أيام الحصص الملغاة تبقى محجوزة (عطلة أو غياب أُلغيت له الحصة).
    final cancelled =
        await (db.select(db.sessions)..where(
              (s) =>
                  s.groupId.equals(target.groupId) &
                  s.deletedAt.isNull() &
                  s.status.equals(SessionStatus.cancelled.code),
            ))
            .get();
    final blocked = {for (final s in cancelled) '${s.date}|${s.startMinutes}'};
    final attended = await _attendedSessions(target.groupId);

    // وقت الحصة في يومها الجديد: وقت الفوج في ذلك اليوم إن كان من أيامه، وإلا وقتها نفسه.
    final daySlots = [
      for (final s in slots)
        if (s.weekday == DateKey.weekday(toDate)) s,
    ];
    final chosen =
        daySlots
            .where((s) => s.startMinutes == target.startMinutes)
            .firstOrNull ??
        daySlots.firstOrNull;
    final shifts = <SessionShift>[
      SessionShift(
        session: target,
        date: toDate,
        startMinutes: chosen?.startMinutes ?? target.startMinutes,
        endMinutes: chosen?.endMinutes ?? target.endMinutes,
        roomId: chosen?.roomId ?? target.roomId,
        hasAttendance: attended.contains(target.id),
      ),
    ];
    final deltaDays = _days(target.date, toDate);
    var cursorDate = toDate;
    var cursorStart = shifts.first.startMinutes;
    for (final session in live.skip(index + 1)) {
      final next = slots.isEmpty
          ? null
          : _nextSlot(slots, blocked, cursorDate, cursorStart);
      final SessionShift shift;
      if (next == null) {
        // فوج بلا جدول أسبوعي: تتقدم الحصة أو تتأخر بعدد الأيام نفسه.
        shift = SessionShift(
          session: session,
          date: _addDays(session.date, deltaDays),
          startMinutes: session.startMinutes,
          endMinutes: session.endMinutes,
          roomId: session.roomId,
          hasAttendance: attended.contains(session.id),
        );
      } else {
        shift = SessionShift(
          session: session,
          date: next.date,
          startMinutes: next.slot.startMinutes,
          endMinutes: next.slot.endMinutes,
          roomId: next.slot.roomId ?? session.roomId,
          hasAttendance: attended.contains(session.id),
        );
      }
      shifts.add(shift);
      cursorDate = shift.date;
      cursorStart = shift.startMinutes;
    }
    return ReschedulePlan(groupId: target.groupId, shifts: shifts);
  }

  /// يطبّق الخطة كلها أو لا شيء. [now] لتمييز ما صار موعده قبل الآن.
  Future<ReschedulePlan> apply(
    String sessionId, {
    required String toDate,
    required DateTime now,
  }) {
    return db.transaction(() async {
      final result = await plan(sessionId, toDate: toDate);
      final pending = [...result.changed];
      // كل حصة تنتقل بعد أن يُخلي موعدَها الجديد من كان فيه (فللموعد صف واحد).
      while (pending.isNotEmpty) {
        final next = pending.firstWhere(
          (p) => !pending.any(
            (q) =>
                !identical(q, p) &&
                q.session.date == p.date &&
                q.session.startMinutes == p.startMinutes,
          ),
          orElse: () => throw StateError('تعذّر ترتيب نقل الحصص'),
        );
        pending.remove(next);
        await _move(next, now);
      }
      for (final cycle in {
        for (final s in result.changed) s.session.cycleNumber,
      }) {
        await cycles.renumber(result.groupId, cycle);
      }
      await _completeIfDone(result.groupId, now);
      final group = await (db.select(
        db.groups,
      )..where((g) => g.id.equals(result.groupId))).getSingle();
      if (GroupPayModel.of(group.payModel) == GroupPayModel.perHour) {
        // حصة صارت قادمة أو منعقدة تغيّر ما لم يُسلَّم من أجر الساعات.
        await payouts?.syncOpenPayouts(result.groupId);
      }
      return result;
    });
  }

  Future<void> _move(SessionShift shift, DateTime now) async {
    final old = shift.session;
    // صف الموعد الجديد إن وُجد (حصة محذوفة أو ملغاة أو نُقلت منه حصة) يُعاد استعماله.
    final occupant =
        await (db.select(db.sessions)..where(
              (s) =>
                  s.groupId.equals(old.groupId) &
                  s.date.equals(shift.date) &
                  s.startMinutes.equals(shift.startMinutes),
            ))
            .getSingleOrNull();
    if (occupant != null &&
        occupant.deletedAt == null &&
        occupant.status != SessionStatus.cancelled.code) {
      throw StateError(
        'للفوج حصة يوم ${shortDate(shift.date)} '
        '${DateKey.formatMinutes(shift.startMinutes)}',
      );
    }
    final newId =
        occupant?.id ??
        StableId.session(old.groupId, shift.date, shift.startMinutes);
    final ended = _endedBefore(shift.date, shift.endMinutes, now);
    // حصة صارت قادمة لا وقت فعلياً لها؛ والمنعقدة (مضت أو فيها حضور) تحتفظ بوقتيها.
    final upcoming = !ended && !shift.hasAttendance;
    final int? closedAt;
    if (old.closedAt != null) {
      // حصة مغلقة بلا حضور يصير موعدها قادماً تعود مفتوحة.
      closedAt = upcoming ? null : old.closedAt;
    } else {
      // صار موعدها قبل الآن: تُغلق دون تسجيل غياب ولا رسائل، ويُسجَّل حضورها من الشبكة.
      closedAt = ended ? writer.now() : null;
    }
    final moved = old.copyWith(
      id: newId,
      date: shift.date,
      startMinutes: shift.startMinutes,
      endMinutes: shift.endMinutes,
      roomId: Value(shift.roomId),
      closedAt: Value(closedAt),
      actualStartMinutes: upcoming ? const Value(null) : const Value.absent(),
      actualEndMinutes: upcoming ? const Value(null) : const Value.absent(),
      deletedAt: const Value(null),
    );
    await writer.save(db.sessions, moved, key: {'id': newId});
    await _moveReferences(old.id, newId);
    await writer.softDelete(db.sessions, key: {'id': old.id});
  }

  /// ينقل كل ما يشير إلى الحصة [oldId] إلى [newId].
  Future<void> _moveReferences(String oldId, String newId) async {
    final marks = await (db.select(
      db.attendance,
    )..where((a) => a.sessionId.equals(oldId) & a.deletedAt.isNull())).get();
    for (final mark in marks) {
      final existing =
          await (db.select(db.attendance)..where(
                (a) =>
                    a.sessionId.equals(newId) &
                    a.studentId.equals(mark.studentId),
              ))
              .getSingleOrNull();
      final id = existing?.id ?? StableId.attendance(newId, mark.studentId);
      await writer.save(
        db.attendance,
        mark.copyWith(id: id, sessionId: newId, deletedAt: const Value(null)),
        key: {'id': id},
      );
      await writer.softDelete(db.attendance, key: {'id': mark.id});
    }

    final guests = await (db.select(
      db.sessionGuests,
    )..where((g) => g.sessionId.equals(oldId) & g.deletedAt.isNull())).get();
    for (final guest in guests) {
      final taken =
          await (db.select(db.sessionGuests)..where(
                (g) =>
                    g.sessionId.equals(newId) &
                    g.studentId.equals(guest.studentId),
              ))
              .getSingleOrNull();
      if (taken != null) continue;
      await writer.patch(
        db.sessionGuests,
        key: {'id': guest.id},
        values: {'session_id': newId},
      );
    }

    for (final table in <TableInfo<Table, Object?>>[
      db.teacherAttendance,
      db.sessionRequests,
      db.studentCredits,
    ]) {
      final rows = await db
          .customSelect(
            'SELECT id FROM "${table.actualTableName}" '
            'WHERE session_id = ? AND deleted_at IS NULL',
            variables: [Variable<String>(oldId)],
            readsFrom: {table},
          )
          .get();
      for (final row in rows) {
        await writer.patch(
          table,
          key: {'id': row.read<String>('id')},
          values: {'session_id': newId},
        );
      }
    }

    // وسوم الدفع: دفعة الشهر تحمل معرّفات الحصص التي دفعها، ودفعة الحصة الواحدة معرّفها.
    final payments = await db
        .customSelect(
          'SELECT id, period_key FROM payments '
          'WHERE deleted_at IS NULL AND period_key LIKE ?',
          variables: [Variable<String>('%$oldId%')],
          readsFrom: {db.payments},
        )
        .get();
    for (final row in payments) {
      final tokens = row.read<String>('period_key').split(',');
      if (!tokens.contains(oldId)) continue;
      await writer.patch(
        db.payments,
        key: {'id': row.read<String>('id')},
        values: {
          'period_key': [for (final t in tokens) t == oldId ? newId : t]
              .join(','),
        },
      );
    }

    await _movePayoutLines(oldId, newId);
  }

  /// سطر الحصة في خلاص فوج «بالساعة» يحمل معرّفها، وبه يُعرف ما سُلِّم للأستاذ عنها فلا يُدفع أجرها مرتين.
  Future<void> _movePayoutLines(String oldId, String newId) async {
    final oldKey = '${PayoutLine.sessionKeyPrefix}$oldId';
    final handed =
        await (db.select(db.teacherPayouts)..where(
              (p) => p.deletedAt.isNull() & p.details.like('%"$oldKey"%'),
            ))
            .get();
    for (final payout in handed) {
      final lines = [
        for (final line in jsonDecode(payout.details) as List<Object?>)
          (line! as Map).cast<String, Object?>(),
      ];
      await writer.patch(
        db.teacherPayouts,
        key: {'id': payout.id},
        values: {
          'details': jsonEncode([
            for (final line in lines)
              line['student_id'] == oldKey
                  ? {
                      ...line,
                      'student_id': '${PayoutLine.sessionKeyPrefix}$newId',
                    }
                  : line,
          ]),
        },
      );
    }
  }

  /// إن اكتملت الدورة الحالية بما أُغلق: تبدأ التالية (من اليوم، لا في أيام مضت) ويُنشأ خلاص الأستاذ.
  Future<void> _completeIfDone(String groupId, DateTime now) async {
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingle();
    final current = await cycles.cycleSessions(
      groupId,
      group.currentCycleNumber,
    );
    final lastDate = current.isEmpty ? null : current.last.date;
    final today = DateKey.of(now);
    final afterLast = lastDate == null ? today : DateKey.next(lastDate);
    final finished = await cycles.completeCycleIfDone(
      groupId,
      fromDate: afterLast.compareTo(today) > 0 ? afterLast : today,
    );
    if (finished != null) {
      await payouts?.createCyclePayout(groupId, finished);
    }
  }

  Future<Set<String>> _attendedSessions(String groupId) async {
    final rows = await db
        .customSelect(
          'SELECT DISTINCT a.session_id FROM attendance a '
          'JOIN sessions s ON s.id = a.session_id '
          'WHERE s.group_id = ? AND a.deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.attendance, db.sessions},
        )
        .get();
    return {for (final row in rows) row.read<String>('session_id')};
  }

  /// أول موعد من الجدول الأسبوعي بعد ([date]، [afterStart])، دون أيام [blocked].
  ({String date, GroupSlotRow slot})? _nextSlot(
    List<GroupSlotRow> slots,
    Set<String> blocked,
    String date,
    int afterStart,
  ) {
    var day = date;
    for (var i = 0; i < _maxDaysAhead; i++) {
      final weekday = DateKey.weekday(day);
      for (final slot in slots) {
        if (slot.weekday != weekday) continue;
        if (i == 0 && slot.startMinutes <= afterStart) continue;
        if (blocked.contains('$day|${slot.startMinutes}')) continue;
        return (date: day, slot: slot);
      }
      day = DateKey.next(day);
    }
    return null;
  }

  static bool _endedBefore(String date, int endMinutes, DateTime now) {
    final today = DateKey.of(now);
    final c = date.compareTo(today);
    return c < 0 || (c == 0 && endMinutes <= DateKey.minutesOf(now));
  }

  static int _days(String from, String to) {
    DateTime utc(String key) {
      final p = key.split('-').map(int.parse).toList();
      return DateTime.utc(p[0], p[1], p[2]);
    }

    return utc(to).difference(utc(from)).inDays;
  }

  static String _addDays(String key, int days) {
    final p = key.split('-').map(int.parse).toList();
    return DateKey.of(DateTime(p[0], p[1], p[2] + days));
  }

  /// `18/11` من `2026-11-18`.
  static String shortDate(String key) {
    final p = key.split('-');
    return '${p[2]}/${p[1]}';
  }
}
