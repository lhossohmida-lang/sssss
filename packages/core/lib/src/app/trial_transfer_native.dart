import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../auth/credentials.dart';
import '../data/local/app_database.dart';
import '../data/local/open_database.dart';
import '../data/remote/sync_profile.dart';
import 'trial_sync.dart';
import 'trial_transfer_types.dart';

/// ينقل بيانات «تجريب البرنامج» (قاعدة التجربة المحلية) إلى قاعدة المدرسة الحقيقية بعد دفع العربون، ويضع كل صف في
/// طابور الإرسال فتصل المدرسة على الخادم والأجهزة الأخرى بعد أول مزامنة.
///
/// ما يُنقل: كل بيانات المدرسة (التلاميذ والأولياء والأساتذة والعمّال والمواد والأفواج والحصص والحضور والمدفوعات والمصاريف
/// والأقسام والفعاليات...) بمعرّفاتها، وإعدادات المدرسة ما عدا اسمها (اسم المدرسة الحقيقية ما سُجِّل عند إنشائها). وحسابات
/// الدخول (عدا صاحب المدرسة، فللمدرسة الحقيقية صاحبها) تُنشأ على الخادم بمعرّفاتها وأسماء دخولها نفسها بعد أول مزامنة
/// ([AccountService.processPending]) بكلمات سر جديدة تصل أصحابها برسالة كأي حساب جديد: كلمات سر التجربة لا تُنقل.
///
/// ما لا يُنقل: المراسلة والإشعارات ورسائل SMS المنتظرة وسجل العمليات وطلبات الانضمام (أصحابها حسابات محلية أو أجهزة
/// التجربة). والصور تُنقل مسارات ملفاتها وتُرفع من الجهاز نفسه.
abstract final class TrialTransfer {
  /// جداول لا تُنقل (انظر الوصف أعلاه).
  static const Set<String> excludedTables = {
    'user_accounts',
    'audit_log',
    'deleted_records',
    'join_requests',
    'chat_rooms',
    'chat_members',
    'chat_messages',
    'notifications',
    'sms_queue',
  };

  /// مفاتيح إعدادات لا تُستبدل (للمدرسة الحقيقية قيمتها).
  static const Set<String> keptSettings = {'school_name'};

  /// أعمدة ربط بحساب دخول: تبقى إن كان الحساب يُنشأ على الخادم ([accountRoles])، وتُفرَّغ إن لم يكن (حساب صاحب
  /// التجربة أو محذوف).
  static const Set<String> accountColumns = {'auth_user_id'};

  /// أدوار حسابات التجربة التي تُنشأ في المدرسة الحقيقية.
  static const Set<String> accountRoles = {'teacher', 'parent', 'worker'};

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
      // حسابات الدخول التي تُنشأ على الخادم: حيّة وليست لصاحب المدرسة.
      final accounts = <Map<String, Object?>>[];
      if (sourceTables.contains('user_accounts')) {
        for (final row in source.select(
          'SELECT id, email, role, entity_id, display_name, created_at '
          'FROM user_accounts WHERE deleted_at IS NULL ORDER BY created_at',
        )) {
          if (accountRoles.contains(row['role'])) {
            accounts.add({for (final c in row.keys) c: row[c]});
          }
        }
      }
      final accountIds = {for (final a in accounts) a['id']};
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
                if (accountColumns.contains(column) &&
                    !accountIds.contains(row[column]))
                  column: null,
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
        final taken = {
          for (final row
              in await target
                  .customSelect('SELECT email FROM user_accounts')
                  .get())
            row.read<String>('email'),
          for (final row
              in await target
                  .customSelect('SELECT email FROM pending_accounts')
                  .get())
            row.read<String>('email'),
        };
        for (final account in accounts) {
          final email = account['email'] as String?;
          if (email == null || taken.contains(email)) continue;
          taken.add(email);
          await target
              .into(target.pendingAccounts)
              .insert(
                PendingAccountsCompanion.insert(
                  id: account['id']! as String,
                  kind: 'create',
                  email: email,
                  password: LoginCredentials.generatePassword(),
                  role: account['role']! as String,
                  entityId: Value(account['entity_id'] as String?),
                  displayName: Value(
                    (account['display_name'] as String?) ?? '',
                  ),
                  createdAt: stamp++,
                ),
              );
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

/// تجربة مربوطة بأجهزة أخرى ([TrialSyncEngine.isEnabled]): يرفع ما بقي في طابور قاعدتها ويسحب آخر صفوف حسابها قبل نقلها
/// إلى المدرسة الحقيقية، فتنتقل كل بيانات الحساب. يكفّ بعد [timeout]، والفشل (لا إنترنت) لا يمنع نقل ما على الجهاز.
Future<void> syncTrialDatabase(
  String trialDatabasePath,
  TrialRelay relay, {
  Duration timeout = const Duration(minutes: 2),
}) async {
  final file = File(trialDatabasePath);
  if (!file.existsSync()) return;
  final db = openAppDatabase(file);
  try {
    if (!await TrialSyncEngine.isEnabled(db)) return;
    await TrialSyncEngine(db, relay).syncOnce().timeout(timeout);
  } on Object {
    // يُنقل ما على الجهاز.
  } finally {
    await db.close();
  }
}
