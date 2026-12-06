import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../data/local/app_database.dart';
import '../data/remote/sync_profile.dart';
import 'trial_transfer_types.dart';

/// ينقل بيانات «تجريب البرنامج» (قاعدة التجربة المحلية) إلى قاعدة المدرسة الحقيقية بعد دفع العربون، ويضع كل صف في
/// طابور الإرسال فتصل المدرسة على الخادم والأجهزة الأخرى بعد أول مزامنة.
///
/// ما يُنقل: بيانات المدرسة (التلاميذ والأساتذة والمواد والأفواج والحصص والحضور والمدفوعات والمصاريف...) بمعرّفاتها، وإعدادات
/// المدرسة ما عدا اسمها (اسم المدرسة الحقيقية ما سُجِّل عند إنشائها).
///
/// ما لا يُنقل: حسابات الدخول المحلية (وأي ربط بها: معرّف المصادقة وحساب الوليّ) فيُنشئ المدير حسابات الأساتذة والأولياء من
/// جديد على الخادم، والمراسلة والإشعارات ورسائل SMS المنتظرة وسجل العمليات (أصحابها حسابات محلية). والصور تُنقل مسارات
/// ملفاتها وتُرفع من الجهاز نفسه.
abstract final class TrialTransfer {
  /// جداول لا تُنقل (انظر الوصف أعلاه).
  static const Set<String> excludedTables = {
    'user_accounts',
    'parents',
    'audit_log',
    'deleted_records',
    'guardian_students',
    'join_requests',
    'chat_rooms',
    'chat_members',
    'chat_messages',
    'notifications',
    'sms_queue',
  };

  /// مفاتيح إعدادات لا تُستبدل (للمدرسة الحقيقية قيمتها).
  static const Set<String> keptSettings = {'school_name'};

  /// أعمدة تُفرَّغ في الصف المنقول: ربط بحساب محلي لا وجود له على الخادم.
  static const Set<String> clearedColumns = {
    'auth_user_id',
    'parent_account_id',
  };

  /// جداول إن وُجد فيها صف فالمدرسة ليست فارغة.
  static const List<String> _occupancyTables = [
    'students',
    'teachers',
    'workers',
    'subjects',
    'groups',
    'rooms',
    'payments',
    'expenses',
  ];

  /// ينقل قاعدة التجربة بمسارها إلى [target]. لا ينقل إلى مدرسة فيها بيانات.
  static Future<TrialTransferResult> run(
    AppDatabase target, {
    required String trialDatabasePath,
  }) async {
    if (!File(trialDatabasePath).existsSync()) {
      return const TrialTransferResult(TrialTransferOutcome.nothingToTransfer);
    }
    for (final table in _occupancyTables) {
      final count = await target
          .customSelect('SELECT COUNT(*) AS c FROM "$table"')
          .getSingle();
      if (count.read<int>('c') > 0) {
        return const TrialTransferResult(TrialTransferOutcome.schoolHasData);
      }
    }

    final source = sqlite.sqlite3.open(
      trialDatabasePath,
      mode: sqlite.OpenMode.readOnly,
    );
    try {
      final tables = {
        for (final table in target.allTables) table.actualTableName: table,
      };
      final sourceTables = {
        for (final row in source.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          row['name'] as String,
      };
      if (!sourceTables.contains('settings')) {
        return const TrialTransferResult(
          TrialTransferOutcome.nothingToTransfer,
        );
      }
      var rows = 0;
      await target.transaction(() async {
        // الأبناء قد يسبقون آباءهم داخل المعاملة؛ تُفحص المفاتيح الأجنبية عند إتمامها.
        await target.customStatement('PRAGMA defer_foreign_keys = ON');
        var stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
        for (final name in SyncProfile.tableNames) {
          if (excludedTables.contains(name)) continue;
          final table = tables[name];
          if (table == null || !sourceTables.contains(name)) continue;
          final known = table.columnsByName.keys.toSet();
          final result = source.select('SELECT * FROM "$name"');
          final columns = [
            for (final column in result.columnNames)
              if (known.contains(column)) column,
          ];
          if (columns.isEmpty) continue;
          final keyColumns = [
            for (final column in table.$primaryKey) column.name,
          ];
          for (final row in result) {
            final values = <String, Object?>{
              for (final column in columns) column: row[column],
              for (final column in columns)
                if (clearedColumns.contains(column)) column: null,
            };
            if (name == 'settings' && keptSettings.contains(values['key'])) {
              continue;
            }
            await target.customInsert(
              'INSERT OR REPLACE INTO "$name" '
              '(${columns.map((c) => '"$c"').join(', ')}) '
              'VALUES (${List.filled(columns.length, '?').join(', ')})',
              variables: [for (final c in columns) _variable(values[c])],
              updates: {table},
            );
            final key = {
              for (final column in keyColumns) column: values[column],
            };
            final rowId = keyColumns.length == 1
                ? '${key.values.single}'
                : jsonEncode(key);
            final payload = await _payload(target, name, keyColumns, key);
            await target
                .into(target.outbox)
                .insert(
                  OutboxCompanion.insert(
                    targetTable: name,
                    rowId: rowId,
                    payload: jsonEncode(payload),
                    createdAt: stamp++,
                  ),
                );
            rows++;
          }
        }
      });
      return TrialTransferResult(
        rows == 0
            ? TrialTransferOutcome.nothingToTransfer
            : TrialTransferOutcome.transferred,
        rows,
      );
    } finally {
      source.close();
    }
  }

  /// يحذف ملف قاعدة التجربة (ومرافقاته) بعد نقل بياناتها؛ ما تعذّر حذفه لا يعطّل شيئاً.
  static Future<void> discard(String trialDatabasePath) async {
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      try {
        final file = File('$trialDatabasePath$suffix');
        if (file.existsSync()) await file.delete();
      } on FileSystemException {
        // ملف مقفل: يُمسح مع بيانات الجهاز لاحقاً.
      }
    }
  }

  static Future<Map<String, Object?>> _payload(
    AppDatabase db,
    String table,
    List<String> keyColumns,
    Map<String, Object?> key,
  ) async {
    final row = await db
        .customSelect(
          'SELECT * FROM "$table" WHERE '
          '${keyColumns.map((c) => '"$c" = ?').join(' AND ')}',
          variables: [for (final c in keyColumns) _variable(key[c])],
        )
        .getSingle();
    return row.data;
  }

  static Variable<Object> _variable(Object? value) =>
      value == null ? const Variable<String>(null) : Variable<Object>(value);
}
