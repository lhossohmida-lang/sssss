import 'dart:convert';

import 'package:drift/drift.dart';

import '../../auth/auth_gateway.dart';
import '../../domain/device_preferences.dart';
import '../../i18n/app_language.dart';
import '../remote/sync_engine.dart';
import 'app_database.dart';
import 'school_data_reset.dart';

/// لمن بيانات المدرسة المحفوظة على هذا الجهاز، وماذا يصير بها حين يتبدّل الحساب.
///
/// قاعدة الجهاز واحدة لكل مدرسة، والخادم يعطي كل حساب ما يخصه وحده؛ فلا يصح أن يرث حساب بيانات من سبقه
/// ولا مؤشر سحبه (كان يُنقصه كل ما هو أقدم من ذلك المؤشر).
///
/// - الأستاذ والتلميذ ([keepData] = `false`): تُمسح بيانات المدرسة عند الخروج وعند دخول حساب آخر. ما لم
///   يُرسل بعد لا يُمسح أبداً: يبقى حتى يعود صاحبه.
/// - الإدارة ([keepData] = `true`): جهاز يتناوب عليه عمّال المدرسة، فتبقى البيانات ولكل حساب مؤشر سحبه.
class DeviceAccount {
  DeviceAccount(this.db, {required this.keepData, this.onWiped});

  final AppDatabase db;
  final bool keepData;

  /// يُستدعى بعد مسح بيانات المدرسة (لتفريغ مجلد الصور).
  final void Function()? onWiped;

  static const String ownerKey = 'data_owner';
  static const String _cursorsPrefix = 'sync_cursors:';

  /// صاحب البيانات خرج ولم يبق له شيء، والمسح لم يكتمل بعد.
  static const String _released = '-';

  late final DevicePreferences _preferences = DevicePreferences(db);
  Future<void>? _pending;

  /// يعدّ البيانات لصاحب [accountId] قبل أن تبدأ مزامنته. يرمي [AuthFailureException] إن كان على الجهاز
  /// عمل لم يُرسل لحساب آخر.
  Future<void> claim(String accountId) async {
    if (_pending case final pending?) await pending;
    final owner = await _preferences.read(ownerKey);
    if (owner == accountId) return retryNow();
    if (keepData) {
      await _swapCursors(owner, accountId);
    } else {
      final unsent = await _unsent();
      if (owner != null && owner != _released && unsent > 0) {
        throw AuthFailureException(
          AuthFailure.unknown,
          message: tr(
            'على هذا الجهاز عمل لم يصل إلى المدرسة بعد{0}. ادخل بذلك الحساب مع الإنترنت حتى يُرسل، أو امسح بيانات الجهاز.',
            [await _nameOf(owner)],
          ),
        );
      }
      // جهاز من قبل هذه القاعدة (لا يُعرف صاحبه) وفيه ما لم يُرسل: لا يُمسح، ويُعاد السحب من البداية.
      if (unsent > 0) {
        await db.delete(db.syncState).go();
      } else if (owner != null || await _hasCursors()) {
        await _wipe();
      }
    }
    await _preferences.write(ownerKey, accountId);
  }

  /// جلسة محفوظة من تشغيل سابق: بياناتها لها.
  Future<void> adopt(String accountId) async {
    if (await _preferences.read(ownerKey) == null) {
      await _preferences.write(ownerKey, accountId);
    }
  }

  /// بعد خروج الحساب: ينتظر توقف مزامنته ([stopped]) ثم يمسح بياناته.
  Future<void> release(Future<void> Function() stopped) =>
      _pending = _release(stopped).catchError((Object _) {
        // قاعدة أُغلقت أثناء الخروج: يُكمَل المسح عند التشغيل أو الدخول التالي.
      });

  Future<void> _release(Future<void> Function() stopped) async {
    if (keepData) return;
    await stopped();
    if (await _unsent() > 0) return;
    await _preferences.write(ownerKey, _released);
    await resume();
  }

  /// يُكمل مسحاً بدأ بخروج ولم يتم (أُغلق التطبيق أثناءه).
  Future<void> resume() async {
    if (await _preferences.read(ownerKey) != _released) return;
    if (await _unsent() > 0) return;
    await _wipe();
    await _preferences.write(ownerKey, null);
  }

  /// ما تأخرت إعادته بعد انقطاع يُحاوَل الآن (عاد صاحبه، أو هو خارج).
  Future<void> retryNow() async {
    await (db.update(db.outbox)
          ..where((o) => o.nextAttemptAt.isSmallerThanValue(SyncEngine.parked)))
        .write(const OutboxCompanion(nextAttemptAt: Value(0)));
  }

  /// ما ينتظر الإرسال؛ ما رفضه الخادم نهائياً لا يُحسب.
  Future<int> _unsent() async {
    final row = await db
        .customSelect(
          'SELECT (SELECT COUNT(*) FROM outbox WHERE next_attempt_at < ?) '
          "+ (SELECT COUNT(*) FROM upload_queue WHERE status = 'pending') AS c",
          variables: const [Variable<int>(SyncEngine.parked)],
        )
        .getSingle();
    return row.read<int>('c');
  }

  Future<bool> _hasCursors() async =>
      await (db.select(db.syncState)..limit(1)).getSingleOrNull() != null;

  Future<void> _wipe() async {
    // المحذوف يُكتب فوقه، فلا يبقى في ملف القاعدة.
    await db.customStatement('PRAGMA secure_delete = ON');
    await wipeSchoolData(db);
    onWiped?.call();
  }

  Future<void> _swapCursors(String? owner, String accountId) =>
      db.transaction(() async {
        if (owner != null) {
          final rows = await db.select(db.syncState).get();
          await _preferences.write(
            '$_cursorsPrefix$owner',
            jsonEncode({for (final r in rows) r.targetTable: r.lastPulledAt}),
          );
        }
        await db.delete(db.syncState).go();
        final saved = await _preferences.read('$_cursorsPrefix$accountId');
        if (saved == null) return;
        final cursors = (jsonDecode(saved) as Map).cast<String, Object?>();
        for (final MapEntry(:key, :value) in cursors.entries) {
          if (value is! int) continue;
          await db
              .into(db.syncState)
              .insert(
                SyncStateCompanion.insert(
                  targetTable: key,
                  lastPulledAt: Value(value),
                ),
              );
        }
      });

  Future<String> _nameOf(String accountId) async {
    final row = await (db.select(
      db.userAccounts,
    )..where((a) => a.id.equals(accountId))).getSingleOrNull();
    final name = row?.displayName.trim() ?? '';
    return name.isEmpty ? '' : tr(' من حساب «{0}»', [name]);
  }
}
