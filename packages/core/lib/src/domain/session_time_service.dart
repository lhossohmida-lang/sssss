import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart' show ValidationException;
import 'date_key.dart';
import 'enums.dart';
import 'payout_service.dart';

/// حصة بدأت من فوج «بالساعة»: وقتها ومدتها ومبلغها.
class SessionHours {
  const SessionHours({
    required this.sessionId,
    required this.date,
    required this.programmedStart,
    required this.programmedEnd,
    required this.recorded,
    required this.start,
    required this.end,
    required this.counted,
    required this.amount,
  });

  final String sessionId;

  /// التاريخ `YYYY-MM-DD`.
  final String date;

  /// الوقت المبرمج (دقائق اليوم).
  final int programmedStart;
  final int programmedEnd;

  /// هل سُجّل وقتها الفعلي؟ وإلا فـ[start] و[end] هما المبرمجان.
  final bool recorded;
  final int start;
  final int end;

  /// هل حُسبت للأستاذ؟ حصة جارية لم تُغلق ولا حضور فيها ولا وقت مسجَّل لا تُحسب بعد.
  final bool counted;

  /// حق الأستاذ عنها (صفر ما لم تُحسب).
  final int amount;

  int get minutes => end - start;
}

/// ساعات أستاذ فوج «بالساعة»: حصصه التي بدأت بترتيبها الزمني ومجموعها.
class TeacherHours {
  const TeacherHours({required this.hourlyRate, required this.sessions});

  final int hourlyRate;
  final List<SessionHours> sessions;

  /// مجموع دقائق الحصص المحسوبة.
  int get minutes =>
      sessions.fold(0, (sum, s) => s.counted ? sum + s.minutes : sum);

  /// حق الأستاذ: مجموع مبالغ الحصص.
  int get amount => sessions.fold(0, (sum, s) => sum + s.amount);

  /// مبلغ كل حصة يُقرَّب وحده إلى 10 دج، فقد يختلف المجموع قليلاً عن الساعات × السعر.
  bool get roundedPerSession => amount * 60 != hourlyRate * minutes;
}

/// وقت بداية الحصة ونهايتها الفعليان: يُحسب بهما أجر أستاذ فوج الدورة بدل مدتها المبرمجة.
///
/// الموعد المبرمج (`start_minutes` و`end_minutes`) لا يتغيّر: عليه الجدول والشبكة وأوراق الحضور.
class SessionTimeService {
  SessionTimeService(
    this.db,
    this.writer,
    this.payouts, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final PayoutService payouts;
  final DateTime Function() _clock;

  static const String fieldTime = 'time';

  static const int _dayMinutes = 24 * 60;

  /// يسجّل أن الحصة [sessionId] بدأت في [start] وانتهت في [end] (دقائق اليوم)، أو يعيدها إلى ما بُرمج إن
  /// كانا `null`. يرمي [ValidationException] برسالة عربية.
  ///
  /// يُعاد بعدها حساب خلاصات الفوج التي لم تُسلَّم؛ ما سُلِّم للأستاذ لا يتغيّر، وما زاد له عنه يظهر خلاصاً
  /// جديداً بالفرق (وما نقص يظهر في رصيده، R26).
  Future<void> setActual(
    String sessionId, {
    required int? start,
    required int? end,
  }) async {
    if ((start == null) != (end == null)) {
      throw ValidationException.field(
        fieldTime,
        'سجّل وقت البداية ووقت النهاية معاً',
      );
    }
    if (start != null && end != null) {
      if (start < 0 || end > _dayMinutes) {
        throw ValidationException.field(fieldTime, 'وقت غير صالح');
      }
      if (end <= start) {
        throw ValidationException.field(
          fieldTime,
          'وقت النهاية يجب أن يكون بعد وقت البداية',
        );
      }
    }
    await writer.runUndoGroup(
      'وقت حصة',
      () => db.transaction(() async {
        final session =
            await (db.select(db.sessions)
                  ..where((s) => s.id.equals(sessionId) & s.deletedAt.isNull()))
                .getSingleOrNull();
        if (session == null) {
          throw ValidationException.field(fieldTime, 'الحصة غير موجودة');
        }
        if (session.status == SessionStatus.cancelled.code) {
          throw ValidationException.field(fieldTime, 'الحصة ملغاة');
        }
        if (await _upcoming(session)) {
          throw ValidationException.field(fieldTime, 'لم تبدأ هذه الحصة بعد');
        }
        if (session.actualStartMinutes == start &&
            session.actualEndMinutes == end) {
          return;
        }
        await writer.patch(
          db.sessions,
          key: {'id': sessionId},
          values: {'actual_start_minutes': start, 'actual_end_minutes': end},
        );
        await payouts.syncOpenPayouts(session.groupId);
        await payouts.releasePending(session.groupId);
      }),
    );
  }

  /// ساعات فوج «بالساعة» [groupId] في كل دوراته: كل حصة بدأت (دون الملغاة) بوقتها ومبلغها. المبالغ من حساب
  /// الخلاص نفسه ([PayoutService.computeCycles])، فالمجموع هو ما يستحقه الأستاذ عن الفوج.
  Future<TeacherHours> courseHours(String groupId) async {
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingle();
    final cycles = await payouts.computeCycles(groupId, [
      for (var c = 1; c <= group.currentCycleNumber; c++) c,
    ]);
    final lines = {
      for (final cycle in cycles.values)
        for (final line in cycle.lines)
          if (line.isSession) line.sessionId!: line,
    };
    final rows =
        await (db.select(db.sessions)
              ..where(
                (s) =>
                    s.groupId.equals(groupId) &
                    s.deletedAt.isNull() &
                    s.cycleNumber.isSmallerOrEqualValue(
                      group.currentCycleNumber,
                    ) &
                    s.status.equals(SessionStatus.cancelled.code).not(),
              )
              ..orderBy([
                (s) => OrderingTerm(expression: s.date),
                (s) => OrderingTerm(expression: s.startMinutes),
              ]))
            .get();
    return TeacherHours(
      hourlyRate: group.hourlyRate ?? 0,
      sessions: [
        for (final s in rows)
          if (lines[s.id] != null || _started(s))
            SessionHours(
              sessionId: s.id,
              date: s.date,
              programmedStart: s.startMinutes,
              programmedEnd: s.endMinutes,
              recorded:
                  s.actualStartMinutes != null && s.actualEndMinutes != null,
              start: lines[s.id]?.start ?? s.startMinutes,
              end: lines[s.id]?.end ?? s.endMinutes,
              counted: lines[s.id] != null,
              amount: lines[s.id]?.earned ?? 0,
            ),
      ],
    );
  }

  /// هل حان موعد بداية الحصة؟
  bool _started(SessionRow session) {
    final now = _clock();
    final day = session.date.compareTo(DateKey.of(now));
    return day < 0 ||
        (day == 0 && session.startMinutes <= DateKey.minutesOf(now));
  }

  /// حصة قادمة: لم يحن موعدها ولم تُغلق ولم يُسجَّل فيها حضور.
  Future<bool> _upcoming(SessionRow session) async {
    if (session.closedAt != null || _started(session)) return false;
    final mark =
        await (db.select(db.attendance)
              ..where(
                (a) => a.sessionId.equals(session.id) & a.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    return mark == null;
  }
}
