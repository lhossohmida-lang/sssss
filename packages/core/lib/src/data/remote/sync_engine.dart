import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../app/private_text.dart';
import '../../domain/device_preferences.dart';
import '../local/app_database.dart';
import '../local/school_data_reset.dart';
import '../local/sync_writer.dart';
import 'remote_store.dart';
import 'sync_profile.dart';
import 'synced_tables.dart';

/// حصيلة جولة مزامنة.
class SyncReport {
  const SyncReport({
    this.pushed = 0,
    this.pulled = 0,
    this.rejected = 0,
    this.pending = 0,
    this.error,
  });

  /// صفوف دُفعت إلى الخادم بنجاح.
  final int pushed;

  /// صفوف طُبّقت محلياً من الخادم.
  final int pulled;

  /// صفوف رفضها الخادم نهائياً (صلاحيات أو قيد) ورُكنت.
  final int rejected;

  /// عمليات ما زالت في الطابور تنتظر (عطل مؤقت).
  final int pending;

  /// آخر خطأ مؤقت إن وُجد (مثل انقطاع الإنترنت).
  final String? error;

  bool get isClean => error == null && rejected == 0 && pending == 0;
}

/// محرك المزامنة في الخلفية.
///
/// - **الدفع**: يرسل طابور العمليات بالترتيب. العطل المؤقت يوقف الجولة
///   ويعيد المحاولة لاحقاً بتأخير متزايد؛ الرفض النهائي يركن الصف وحده.
/// - **السحب**: يجلب ما تغيّر بعد آخر مؤشر لكل جدول ويطبّقه بقاعدة
///   «آخر تعديل يفوز» دون أن يعيده إلى الطابور.
class SyncEngine {
  SyncEngine(
    this.db,
    this.remote, {
    required this.tables,
    int Function()? clock,
    this.pushBatch = 100,
    this.pullBatch = 500,
    this.pullParallel = 6,
    this.onSchoolReset,
  }) : _clock = clock ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch) {
    for (final table in db.allTables) {
      _tables[table.actualTableName] = table;
    }
  }

  final AppDatabase db;
  final RemoteStore remote;
  final List<SyncTable> tables;
  final int Function() _clock;
  final int pushBatch;
  final int pullBatch;

  /// كم جدولاً تُطلب صفحته الأولى من الخادم في وقت واحد أثناء السحب. الطلبات تخرج معاً فلا تنتظر
  /// الجولة مجموع أزمنة نحو 60 طلباً متتالياً (أغلبها يعود فارغاً)، والتطبيق يبقى بترتيب الجداول.
  /// `1` يعيد السلوك القديم (طلب بعد طلب).
  final int pullParallel;

  /// يُستدعى بعد أن مُسحت بيانات هذا الجهاز لأن مدرسته أُعيد تعيينها من جهاز آخر.
  final void Function()? onSchoolReset;

  final Map<String, TableInfo<Table, Object?>> _tables = {};

  int _responses = 0;

  /// كم طلباً أجاب عنه الخادم منذ بناء المحرك: ما دام يزيد فالجولة تتقدّم ولو طالت.
  int get responses => _responses;

  /// عملية مرفوضة نهائياً تُركن بهذا الوقت حتى يعيدها المستخدم يدوياً.
  static const int parked = 9000000000000000;

  /// أقصى تأخير بين محاولتين.
  static const int _maxBackoffMs = 10 * 60 * 1000;

  /// جولة كاملة: فحص دورة المدرسة، ثم دفع ثم سحب.
  Future<SyncReport> syncOnce() async {
    final epoch = await checkSchoolEpoch();
    if (epoch != null) return epoch;
    final push = await pushOutbox();
    if (push.error != null) return push;
    final pull = await pullAll();
    return SyncReport(
      pushed: push.pushed,
      pulled: pull.pulled,
      rejected: push.rejected,
      pending: push.pending,
      error: pull.error,
    );
  }

  // ---------------------------------------------------------------------------
  // دورة المدرسة
  // ---------------------------------------------------------------------------

  /// يقارن دورة المدرسة على الخادم بما عرفه هذا الجهاز. إن اختلفت فقد أُعيد تعيين المدرسة (كل
  /// بياناتها حُذفت)، وما على هذا الجهاز منها قديم: يُمسح كله مع طابور الإرسال بدل أن يُرفع فيعيد
  /// إلى المدرسة بيانات محذوفة، ثم يُسحب ما في الخادم من جديد. الجهاز الذي لم يعرف دورة قط يُعدّ على
  /// الدورة الفارغة، فجهاز قديم يُمسح عند أول فحص بعد أي إعادة، وجهاز جديد (قاعدته فارغة) لا يخسر
  /// شيئاً. لا فحص مع خادم لا يدعم الدورة (اختبارات، أو ترحيل لم يُطبَّق).
  ///
  /// يعيد `null` للمتابعة، أو تقريراً بخطأ مؤقت (تُعاد الجولة لاحقاً). وفشل الفحص لا يتيح الدفع: قد
  /// تكون المدرسة أُعيدت ولا يعرف الجهاز.
  Future<SyncReport?> checkSchoolEpoch() async {
    final candidate = remote;
    if (candidate is! SchoolEpochSource) return null;
    final source = candidate as SchoolEpochSource;
    final String? server;
    try {
      server = await source.fetchSchoolEpoch();
    } on RemoteException catch (e) {
      return SyncReport(pending: await pendingCount(), error: e.message);
    }
    if (server == null) return null;
    final preferences = DevicePreferences(db);
    final known =
        await preferences.read(DevicePreferences.schoolEpochKey) ?? '';
    if (known == server) return null;
    await wipeSchoolData(db);
    await preferences.write(DevicePreferences.schoolEpochKey, server);
    onSchoolReset?.call();
    return null;
  }

  // ---------------------------------------------------------------------------
  // الدفع
  // ---------------------------------------------------------------------------

  /// يدفع طابور العمليات إلى الخادم بالترتيب.
  Future<SyncReport> pushOutbox() async {
    var pushed = 0;
    var rejected = 0;
    String? error;
    final skipTables = {
      for (final table in tables)
        if (!table.push) table.local,
    };

    while (error == null) {
      final now = _clock();
      final batch =
          await (db.select(db.outbox)
                ..where((o) => o.nextAttemptAt.isSmallerOrEqualValue(now))
                ..orderBy([(o) => OrderingTerm(expression: o.seq)])
                ..limit(pushBatch))
              .get();
      if (batch.isEmpty) break;

      for (final group in _requests(batch)) {
        if (error != null) break;
        final table = group.first.targetTable;
        if (skipTables.contains(table) || !_tables.containsKey(table)) {
          await _remove(group);
          continue;
        }
        try {
          await _send(table, group);
          await _remove(group);
          pushed += group.length;
        } on RemoteException catch (e) {
          if (!e.permanent) {
            await _backoff(group, e.message);
            error = e.message;
          } else {
            // الخادم رفض المجموعة: تُرسل صفاً صفاً ليُركن المرفوض وحده.
            for (final row in group) {
              try {
                await _send(table, [row]);
                await _remove([row]);
                pushed++;
              } on RemoteException catch (single) {
                if (!single.permanent) {
                  await _backoff([row], single.message);
                  error = single.message;
                  break;
                }
                await _park(row, single.message);
                rejected++;
              }
            }
          }
        }
      }
    }
    return SyncReport(
      pushed: pushed,
      rejected: rejected,
      pending: await pendingCount(),
      error: error,
    );
  }

  /// يقسم الدفعة إلى طلبات: صفوف متتالية من الجدول نفسه في طلب واحد، مع حفظ الترتيب بين الجداول.
  ///
  /// سجل العمليات (جداول الإضافة فقط) لا يعتمد عليه جدول آخر، وسطره يلي كل كتابة: لو بقي في مكانه لخرج كل
  /// صف في طلب وحده (إضافة ألف تلميذ إلى فوج: ألفا طلب). فتُؤجَّل أسطره إلى آخر الدفعة في طلب واحد. ولا
  /// يجتمع سجل بعينه مرتين في طلب: الخادم يرفض تعديل صف مرتين في كتابة واحدة.
  static List<List<OutboxRow>> _requests(List<OutboxRow> batch) {
    final requests = <List<OutboxRow>>[];
    final logs = <String, List<OutboxRow>>{};
    var inLast = <String>{};
    for (final row in batch) {
      final table = row.targetTable;
      if (SyncProfile.insertOnly.contains(table)) {
        logs.putIfAbsent(table, () => []).add(row);
      } else if (requests.isNotEmpty &&
          requests.last.first.targetTable == table &&
          inLast.add(row.rowId)) {
        requests.last.add(row);
      } else {
        requests.add([row]);
        inLast = {row.rowId};
      }
    }
    return [...requests, ...logs.values];
  }

  /// عدد العمليات المنتظرة (دون المركونة).
  Future<int> pendingCount() => _count('next_attempt_at < $parked');

  /// عدد العمليات التي رفضها الخادم نهائياً.
  Future<int> rejectedCount() => _count('next_attempt_at >= $parked');

  /// يعيد العمليات المركونة إلى الطابور (بعد تصحيح الصلاحيات مثلاً).
  Future<void> retryRejected() => db.customUpdate(
    'UPDATE outbox SET next_attempt_at = 0, attempts = 0 '
    'WHERE next_attempt_at >= $parked',
    updates: {db.outbox},
  );

  Future<int> _count(String where) async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS c FROM outbox WHERE $where',
          readsFrom: {db.outbox},
        )
        .getSingle();
    return row.read<int>('c');
  }

  Future<void> _send(String table, List<OutboxRow> rows) async {
    await remote.upsert(table, [
      for (final row in rows)
        _toRemote(table, jsonDecode(row.payload) as Map<String, Object?>),
    ], insertOnly: SyncProfile.insertOnly.contains(table));
    _responses++;
  }

  Future<void> _remove(List<OutboxRow> rows) => db.customUpdate(
    'DELETE FROM outbox WHERE seq IN (${rows.map((r) => r.seq).join(', ')})',
    updates: {db.outbox},
    updateKind: UpdateKind.delete,
  );

  Future<void> _backoff(List<OutboxRow> rows, String message) async {
    final now = _clock();
    for (final row in rows) {
      final attempts = row.attempts + 1;
      final shift = attempts > 10 ? 10 : attempts;
      final delay = 5000 * (1 << (shift - 1));
      await (db.update(db.outbox)..where((o) => o.seq.equals(row.seq))).write(
        OutboxCompanion(
          attempts: Value(attempts),
          lastError: Value(message),
          nextAttemptAt: Value(
            now + (delay > _maxBackoffMs ? _maxBackoffMs : delay),
          ),
        ),
      );
    }
  }

  Future<void> _park(OutboxRow row, String message) =>
      (db.update(db.outbox)..where((o) => o.seq.equals(row.seq))).write(
        OutboxCompanion(
          attempts: Value(row.attempts + 1),
          lastError: Value(message),
          nextAttemptAt: const Value(parked),
        ),
      );

  // ---------------------------------------------------------------------------
  // السحب
  // ---------------------------------------------------------------------------

  /// يسحب ما تغيّر على الخادم لكل الجداول.
  ///
  /// الخادم هو المرجع، وصلاحياته (RLS) تُظهر لكل حساب جزءاً من البيانات: يرى الأستاذ مواد الأساتذة
  /// كلهم ولا يرى إلا نفسه منهم، ويرى الوليّ انتسابات أبنائه دون بقية الأفواج. فلا تُفرض روابط القاعدة
  /// المحلية (foreign keys) على ما يُسحب، وإلا رفضت صفاً يشير إلى ما لا يراه الحساب ووقف السحب كله عنده
  /// (فلا تصل الأفواج والحصص والحضور إلى تطبيقي الأستاذ والوليّ). تبقى مفروضة على الكتابة المحلية.
  Future<SyncReport> pullAll() async {
    var pulled = 0;
    await db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      var repull = false;
      await _pullTables(tables, (table, applied) {
        pulled += applied;
        if (applied > 0 && table.repullOnChange) repull = true;
      });
      if (repull) {
        // تُمسح مؤشرات بقية الجداول فيصل ما صار مرئياً للحساب؛ وإن انقطعت الجولة أكملتها التالية.
        await (db.delete(db.syncState)..where(
              (s) => s.targetTable.isNotIn([
                for (final t in tables)
                  if (t.repullOnChange) t.local,
              ]),
            ))
            .go();
        await _pullTables([
          for (final table in tables)
            if (!table.repullOnChange) table,
        ], (_, applied) => pulled += applied);
      }
    } on RemoteException catch (e) {
      return SyncReport(pulled: pulled, error: e.message);
    } on Object catch (e) {
      // خطأ محلي (قاعدة الجهاز): يُبلَّغ كخطأ جولة لا ينهار به التطبيق، وتُعاد الجولة لاحقاً.
      return SyncReport(pulled: pulled, error: withoutPrivateData(e));
    } finally {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }
    return SyncReport(pulled: pulled);
  }

  /// يسحب [list] بترتيبها: الصفحة الأولى لكل جدول تُطلب مسبقاً، [pullParallel] طلبات معاً، وتُطبَّق
  /// النتائج جدولاً بعد جدول بالترتيب نفسه كما لو سُحبت واحداً بعد الآخر. فشلُ جدول يوقف الجولة عنده
  /// كما كان.
  Future<void> _pullTables(
    List<SyncTable> list,
    void Function(SyncTable table, int applied) onTable,
  ) async {
    if (list.isEmpty) return;
    final cursors = {
      for (final state in await db.select(db.syncState).get())
        state.targetTable: state.lastPulledAt,
    };
    final window = pullParallel < 1 ? 1 : pullParallel;
    final started = <_Prefetch>[];
    void startNext() {
      if (started.length >= list.length) return;
      final table = list[started.length];
      final cursor = cursors[table.local] ?? 0;
      started.add(
        _Prefetch(
          cursor,
          remote.pull(table.remote, afterSyncedAt: cursor, limit: pullBatch),
        ),
      );
    }

    for (var i = 0; i < window; i++) {
      startNext();
    }
    for (var i = 0; i < list.length; i++) {
      final prefetch = started[i];
      final rows = await prefetch.take();
      _responses++;
      startNext();
      onTable(
        list[i],
        await _pullTable(list[i], first: (prefetch.cursor, rows)),
      );
    }
    // جولة توقفت بخطأ: ما طُلب بعده يُهمل (خطؤه ملتقط) ولا يتقدم مؤشره.
  }

  Future<int> _pullTable(
    SyncTable table, {
    (int, List<Map<String, Object?>>)? first,
  }) async {
    var applied = 0;
    var prefetched = first;
    while (true) {
      final state = await (db.select(
        db.syncState,
      )..where((s) => s.targetTable.equals(table.local))).getSingleOrNull();
      final cursor = state?.lastPulledAt ?? 0;
      final List<Map<String, Object?>> rows;
      if (prefetched != null && prefetched.$1 == cursor) {
        rows = prefetched.$2;
      } else {
        rows = await remote.pull(
          table.remote,
          afterSyncedAt: cursor,
          limit: pullBatch,
        );
        _responses++;
      }
      prefetched = null;
      if (rows.isEmpty) break;

      await db.transaction(() async {
        var newCursor = cursor;
        for (final row in rows) {
          if (await applyRemoteChange(table.local, row)) applied++;
          final synced = (row['synced_at'] as num?)?.toInt() ?? cursor;
          if (synced > newCursor) newCursor = synced;
        }
        await db
            .into(db.syncState)
            .insertOnConflictUpdate(
              SyncStateCompanion.insert(
                targetTable: table.local,
                lastPulledAt: Value(newCursor),
              ),
            );
      });
      if (rows.length < pullBatch) break;
    }
    return applied;
  }

  /// يطبّق صفاً قادماً من الخادم (سحب أو بث لحظي) بقاعدة «آخر تعديل يفوز».
  ///
  /// يعيد `true` إن كُتب الصف محلياً. لا يكتب في طابور الدفع ولا في سجل
  /// العمليات.
  ///
  /// مسار الملف على القرص ([deviceFileColumns]) لا يُؤخذ من الخادم: يبقى مسار هذا الجهاز ما دام رابط
  /// الملف لم يتغير، فإن بُدّل الملف أو أُزيل من جهاز آخر لم يعد المسار القديم يخصه. ومثله مسار الشعار في الإعدادات
  /// ([deviceFileSettings]).
  Future<bool> applyRemoteChange(String table, Map<String, Object?> row) async {
    final info = _tables[table];
    if (info == null) return false;
    final keyColumns = [for (final c in info.$primaryKey) c.name];
    if (keyColumns.any((c) => row[c] == null)) return false;
    if (table == 'settings' && deviceFileSettings.containsKey(row['key'])) {
      return false;
    }

    // سجل حُذف نهائياً هنا ولم يصل حذفه إلى الخادم بعد: لا يعود.
    if (SyncWriter.purgeable.contains(table) &&
        await _purged(table, row['id']! as String)) {
      return false;
    }

    final where = keyColumns.map((c) => '"$c" = ?').join(' AND ');
    final keyValues = [for (final c in keyColumns) Variable<Object>(row[c]!)];
    final columns = info.$columns;
    final fileColumns = [
      for (final column in columns)
        if (deviceFileColumns[column.name] case final link?)
          (path: column.name, link: link),
    ];
    final wanted = {
      'updated_at',
      for (final file in fileColumns) ...[file.path, file.link],
      if (table == 'settings') 'value',
    };
    final local = await db
        .customSelect(
          'SELECT ${wanted.map((c) => '"$c"').join(', ')} FROM "$table" '
          'WHERE $where',
          variables: keyValues,
        )
        .getSingleOrNull();
    final remoteStamp = (row['updated_at'] as num?)?.toInt() ?? 0;
    if (local != null && local.read<int>('updated_at') > remoteStamp) {
      return false;
    }

    final values = {
      ...row,
      for (final file in fileColumns)
        file.path: local != null && local.data[file.link] == row[file.link]
            ? local.data[file.path]
            : null,
    };
    final names = columns.map((c) => '"${c.name}"').join(', ');
    final marks = List.filled(columns.length, '?').join(', ');
    await db.customInsert(
      'INSERT OR REPLACE INTO "$table" ($names) VALUES ($marks)',
      variables: [
        for (final column in columns) _toLocal(column, values[column.name]),
      ],
      updates: {info},
    );
    if (table == 'settings' && local?.data['value'] != row['value']) {
      await _forgetSettingFile(row['key']! as String);
    }
    if (table == 'deleted_records' && row['deleted_at'] == null) {
      await _purge(row['entity'] as String?, row['target_id'] as String?);
    }
    return true;
  }

  /// تغيّر رابط ملف في الإعدادات من جهاز آخر: المسار على هذا الجهاز لملف قديم، فيُترك ويُجلب الجديد من رابطه.
  Future<void> _forgetSettingFile(String linkKey) async {
    for (final MapEntry(key: path, value: link) in deviceFileSettings.entries) {
      if (link != linkKey) continue;
      await db.customUpdate(
        "UPDATE settings SET value = '' WHERE key = ?",
        variables: [Variable<String>(path)],
        updates: {db.settings},
        updateKind: UpdateKind.update,
      );
    }
  }

  Future<bool> _purged(String table, String rowId) async {
    final row = await db
        .customSelect(
          'SELECT 1 FROM deleted_records WHERE entity = ? AND target_id = ? '
          'AND deleted_at IS NULL',
          variables: [Variable<String>(table), Variable<String>(rowId)],
        )
        .getSingleOrNull();
    return row != null;
  }

  /// حُذف سجل نهائياً على جهاز آخر: يُمحى هنا أيضاً مع ما كان ينتظر الإرسال منه.
  Future<void> _purge(String? table, String? rowId) async {
    if (rowId == null || !SyncWriter.purgeable.contains(table)) return;
    await db.customUpdate(
      'DELETE FROM "$table" WHERE id = ?',
      variables: [Variable<String>(rowId)],
      updates: {_tables[table]!},
      updateKind: UpdateKind.delete,
    );
    await db.customUpdate(
      'DELETE FROM outbox WHERE target_table = ? AND row_id = ?',
      variables: [Variable<String>(table!), Variable<String>(rowId)],
      updates: {db.outbox},
      updateKind: UpdateKind.delete,
    );
  }

  // ---------------------------------------------------------------------------
  // تحويل القيم بين SQLite و PostgreSQL
  // ---------------------------------------------------------------------------

  /// SQLite يخزّن المنطقي 0/1؛ الخادم يريده true/false.
  ///
  /// مسار الملف على الجهاز ([deviceFileColumns]) يُرسل فارغاً لا محذوفاً: مسار تركته نسخة أقدم على الخادم يُمحى، وإلا
  /// بقي جهازها يعرض ملفه القديم بعد أن تبدّل الرابط. وعمود لا تعرفه حمولة كتبتها نسخة أقدم وانتظرت في الطابور لا
  /// يُرسل، فلا يمحو ما على الخادم.
  Map<String, Object?> _toRemote(String table, Map<String, Object?> payload) {
    final info = _tables[table]!;
    final result = <String, Object?>{};
    for (final column in info.$columns) {
      if (deviceFileColumns.containsKey(column.name)) {
        result[column.name] = null;
        continue;
      }
      if (!payload.containsKey(column.name)) continue;
      final value = payload[column.name];
      result[column.name] = column.type == DriftSqlType.bool && value is num
          ? value != 0
          : value;
    }
    // يُرسل فارغاً لا محذوفاً: به تعرف النسخ الأقدم أن الشعار تغيّر فتجلبه من رابطه.
    if (table == 'settings' && deviceFileSettings.containsKey(payload['key'])) {
      result['value'] = '';
    }
    return result;
  }

  static Variable<Object> _toLocal(
    GeneratedColumn<Object> column,
    Object? value,
  ) {
    if (value == null) {
      return switch (column.type) {
        DriftSqlType.string => const Variable<String>(null),
        DriftSqlType.double => const Variable<double>(null),
        _ => const Variable<int>(null),
      };
    }
    return switch (column.type) {
      DriftSqlType.bool => Variable<int>(
        value == true || (value is num && value != 0) ? 1 : 0,
      ),
      DriftSqlType.double => Variable<double>((value as num).toDouble()),
      DriftSqlType.int ||
      DriftSqlType.bigInt => Variable<int>((value as num).toInt()),
      _ => Variable<String>(value.toString()),
    };
  }
}

/// صفحة أولى طُلبت مسبقاً لجدول، مع المؤشر الذي طُلبت به. يُلتقط خطؤها فور وقوعه (فلا يُعدّ خطأً غير
/// معالَج إن لم يُنتظر بعد) ويُرمى من جديد عند [take].
class _Prefetch {
  _Prefetch(this.cursor, Future<List<Map<String, Object?>>> request)
    : _result = request.then<_PrefetchResult>(
        (rows) => (rows: rows, error: null, stack: null),
        onError: (Object error, StackTrace stack) =>
            (rows: null, error: error, stack: stack),
      );

  final int cursor;
  final Future<_PrefetchResult> _result;

  Future<List<Map<String, Object?>>> take() async {
    final result = await _result;
    final error = result.error;
    if (error != null) Error.throwWithStackTrace(error, result.stack!);
    return result.rows!;
  }
}

typedef _PrefetchResult = ({
  List<Map<String, Object?>>? rows,
  Object? error,
  StackTrace? stack,
});
