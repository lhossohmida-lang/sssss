import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'enums.dart';
import 'setting_keys.dart';
import 'sms_templates.dart';
import 'stable_id.dart';

/// خبر «دخل» في تطبيق الوليّ بدل SMS، لمن يصله الإشعار فعلاً.
///
/// هاتف الإرسال يكتب إشعاراً لكل دخول ينتظر، إلى حساب الوليّ صاحب الرقم نفسه (لا حساب التلميذ). وتطبيق الوليّ،
/// حين يكون الإشعار مفعّلاً ومسجَّلاً على هاتفه، يضع على الإشعار علامة وصوله ([acknowledge]). من وصلت علامته في آخر
/// [trust] يكفيه الإشعار، وغيره تبقى له الرسالة. الغياب وكل ما سواه SMS دائماً.
class EntryNotices {
  EntryNotices(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String kind = 'student_entry';

  /// أكثر من أسبوع بقليل: من يدرس حصة في الأسبوع يفتح وليّه التطبيق بينهما.
  static const Duration trust = Duration(days: 8);

  /// كم تنتظر رسالة وليّ يصله الإشعار حتى يُرفع إشعارها؛ بعدها (لا إنترنت) تخرج SMS.
  static const Duration uploadWait = Duration(minutes: 2);

  static const String toldInAppMessage =
      'وصل الخبر إلى تطبيق الوليّ فلم تُرسل رسالته.';

  /// يكتب إشعار كل دخول ينتظر في الطابور ولم يُكتب له. يعيد عدد ما كُتب.
  // shortcut: من هاتف صاحب المدرسة وحده، لأن الخادم يرفض إشعاراً يكتبه عامل بلا صلاحية الطلبات. يُوسَّع إن صار هاتف الإرسال لعامل.
  Future<int> post() async {
    final me = writer.actor().userId;
    final waiting = await db
        .customSelect(
          'SELECT q.event_key, q.message, MIN(a.id) AS account '
          'FROM sms_queue q '
          "JOIN parents p ON p.phone = '0' || substr(q.phone, 5) "
          'AND p.is_guardian = 1 AND p.deleted_at IS NULL '
          'JOIN user_accounts a ON a.entity_id = p.id '
          'AND a.role = ? AND a.deleted_at IS NULL '
          'WHERE q.kind = ? AND q.status = ? AND q.deleted_at IS NULL '
          'AND q.event_key IS NOT NULL '
          'AND EXISTS (SELECT 1 FROM user_accounts o WHERE o.id = ? '
          'AND o.role = ? AND o.deleted_at IS NULL) '
          'GROUP BY q.id ORDER BY q.created_at',
          variables: [
            Variable<String>(UserRole.parent.code),
            const Variable<String>(SmsTemplateKeys.attendancePresent),
            Variable<String>(SmsStatus.pending.code),
            Variable<String>(me),
            Variable<String>(UserRole.owner.code),
          ],
          readsFrom: {db.smsQueue, db.parents, db.userAccounts},
        )
        .get();
    if (waiting.isEmpty || !await _enabled()) return 0;
    var posted = 0;
    for (final row in waiting) {
      final id = StableId.smsNotice(row.read<String>('event_key'));
      if (await _notice(id) != null) continue;
      final stamp = writer.now();
      await writer.save(
        db.notifications,
        NotificationRow(
          id: id,
          createdAt: stamp,
          updatedAt: stamp,
          userId: row.read<String>('account'),
          senderId: me,
          title: 'دخول إلى المدرسة',
          body: row.read<String>('message'),
          kind: kind,
        ),
        key: {'id': id},
      );
      posted++;
    }
    return posted;
  }

  /// في تطبيق الوليّ، والإشعارات مسجَّلة على هذا الهاتف: علامة الوصول هي `read_at` مساوياً لوقت الإشعار (من يضغط
  /// عليه بيده يكتب وقت ضغطه)، ووقت وضعها `updated_at`.
  Future<void> acknowledge(Iterable<NotificationRow> rows) async {
    for (final row in rows) {
      if (row.kind != kind || row.readAt != null) continue;
      await writer.patch(
        db.notifications,
        key: {'id': row.id},
        values: {'read_at': row.createdAt},
      );
    }
  }

  /// أيخرج خبر الدخول [message] في التطبيق وحده؟ `null`: لا، تبقى رسالة. `false`: نعم، ولم يُرفع إشعاره بعد.
  /// `true`: نعم ورُفع.
  Future<bool?> told(SmsQueueRow message, DateTime now) async {
    final event = message.eventKey;
    if (event == null || message.kind != SmsTemplateKeys.attendancePresent) {
      return null;
    }
    final notice = await _notice(StableId.smsNotice(event));
    // إشعار أقدم من الرسالة: مُسحت البطاقة خطأً ثم دخل صاحبها.
    if (notice == null || notice.createdAt < message.createdAt) return null;
    if (!await _enabled()) return null;
    final reaches = await db
        .customSelect(
          'SELECT 1 FROM notifications WHERE user_id = ? AND kind = ? '
          'AND read_at = created_at AND updated_at >= ? LIMIT 1',
          variables: [
            Variable<String>(notice.userId),
            const Variable<String>(kind),
            Variable<int>(now.subtract(trust).millisecondsSinceEpoch),
          ],
          readsFrom: {db.notifications},
        )
        .getSingleOrNull();
    if (reaches == null) return null;
    final waiting =
        await (db.select(db.outbox)..where(
              (o) =>
                  o.targetTable.equals('notifications') &
                  o.rowId.equals(notice.id),
            ))
            .get();
    if (waiting.isEmpty) return true;
    final age = now.millisecondsSinceEpoch - notice.createdAt;
    // ختم الكتابة قد يسبق الساعة بأجزاء من الثانية.
    return age < uploadWait.inMilliseconds - 1000 ? false : null;
  }

  Future<NotificationRow?> _notice(String id) => (db.select(
    db.notifications,
  )..where((n) => n.id.equals(id))).getSingleOrNull();

  Future<bool> _enabled() async {
    final row =
        await (db.select(db.settings)..where(
              (s) =>
                  s.key.equals(SettingKeys.smsEntryInApp) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    return row?.value != 'false';
  }
}
