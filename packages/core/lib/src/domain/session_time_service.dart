import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart' show ValidationException;
import 'date_key.dart';
import 'enums.dart';
import 'payout_service.dart';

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
  /// يُعاد بعدها حساب خلاصات الفوج التي لم تُسلَّم؛ ما سُلِّم للأستاذ لا يتغيّر ويظهر الفرق في رصيده (R26).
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
      }),
    );
  }

  /// حصة قادمة: لم يحن موعدها ولم تُغلق ولم يُسجَّل فيها حضور.
  Future<bool> _upcoming(SessionRow session) async {
    if (session.closedAt != null) return false;
    final now = _clock();
    final day = session.date.compareTo(DateKey.of(now));
    if (day < 0) return false;
    if (day == 0 && session.startMinutes <= DateKey.minutesOf(now)) {
      return false;
    }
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
