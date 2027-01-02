import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/catalog_service.dart' show ValidationException;
import '../../domain/stable_id.dart';
import 'app_database.dart';

const Object _undoScopeKey = #schoolUndoScope;

class _UndoScope {
  const _UndoScope(this.id, this.label);

  final String id;
  final String label;
}

enum UndoWriteStatus { undone, conflict, empty }

class UndoWriteResult {
  const UndoWriteResult(this.status, {this.label, this.reason});

  final UndoWriteStatus status;
  final String? label;
  final String? reason;
}

/// من يقوم بالعملية الحالية (يُسجَّل في سجل العمليات).
class Actor {
  const Actor({required this.userId, required this.userName});

  final String userId;
  final String userName;
}

/// نقطة الكتابة الوحيدة في القاعدة المحلية للجداول المزامَنة.
///
/// كل كتابة تتم في معاملة واحدة:
/// 1. تُحفظ في الجدول مع ختم `updated_at`.
/// 2. تُسجَّل في `audit_log` (قبل / بعد) إن كان الجدول مما يُدقَّق.
/// 3. تُضاف إلى `outbox` لتُدفع إلى الخادم في الخلفية.
class SyncWriter {
  SyncWriter(
    this.db, {
    required this.actor,
    int Function()? clock,
    String Function()? idGenerator,
  }) : _clock = clock ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
       _idGenerator = idGenerator ?? const Uuid().v4;

  final AppDatabase db;

  /// يعيد صاحب العملية الحالية.
  final Actor Function() actor;
  final int Function() _clock;
  final String Function() _idGenerator;

  int _lastStamp = 0;

  /// سبب منع الكتابة في جدول الآن، أو `null` للسماح. المساعدة من بعيد تمنع به المطوّر من عمليات المال، فتُلغى
  /// المعاملة كلها.
  String? Function(String table)? guard;

  /// جداول لا تُكتب في سجل العمليات (كثيرة الحركة أو تقنية).
  static const Set<String> unaudited = {
    'audit_log',
    'chat_messages',
    'chat_members',
    'notifications',
    'sms_queue',
  };

  /// الجداول التي يُحذف منها السجل نهائياً ([purge]).
  static const Set<String> purgeable = {
    'attendance',
    'payments',
    'teacher_payments',
  };

  /// معرّف UUID جديد.
  String newId() => _idGenerator();

  /// يجمع كل كتابات فعل واجهة واحدة في عملية تراجع واحدة.
  /// المجموعات المتداخلة تبقى ضمن المجموعة الخارجية.
  Future<T> runUndoGroup<T>(String label, FutureOr<T> Function() action) {
    if (Zone.current[_undoScopeKey] != null) {
      return Future<T>.sync(action);
    }
    return runZoned(
      () => Future<T>.sync(action),
      zoneValues: {_undoScopeKey: _UndoScope(newId(), label)},
    );
  }

  /// يعكس عملية كاملة بعد التأكد من أن كل سجل ما زال بحالته الناتجة عنها.
  Future<UndoWriteResult> undoOperation(String operationId) {
    return db.transaction(() async {
      final who = actor();
      final entries =
          await (db.select(db.undoEntries)
                ..where(
                  (row) =>
                      row.operationId.equals(operationId) &
                      row.userId.equals(who.userId) &
                      row.undoneAt.isNull() &
                      row.blockedAt.isNull(),
                )
                ..orderBy([(row) => OrderingTerm.desc(row.seq)]))
              .get();
      if (entries.isEmpty) {
        return const UndoWriteResult(UndoWriteStatus.empty);
      }
      final label = entries.first.label;
      final latest =
          await (db.select(db.undoEntries)
                ..where(
                  (row) =>
                      row.userId.equals(who.userId) &
                      row.undoneAt.isNull() &
                      row.blockedAt.isNull(),
                )
                ..orderBy([
                  (row) => OrderingTerm.desc(row.createdAt),
                  (row) => OrderingTerm.desc(row.seq),
                ])
                ..limit(1))
              .getSingleOrNull();
      if (latest?.operationId != operationId) {
        return UndoWriteResult(
          UndoWriteStatus.conflict,
          label: label,
          reason: 'أُضيفت عملية أحدث؛ حدّث الصفحة ثم أعد المحاولة',
        );
      }
      final tables = {
        for (final table in db.allTables) table.actualTableName: table,
      };
      final simulated = <String, Map<String, Object?>?>{};
      String? conflict;

      // يُحاكى الرجوع أولاً بلا كتابة؛ لا يحدث نصف تراجع عند تعارض أحد السجلات.
      for (final entry in entries) {
        final table = tables[entry.entity];
        if (table == null) {
          conflict = 'جدول ${entry.entity} لم يعد متاحاً';
          break;
        }
        final key = _decodeKey(entry.keyJson);
        final cacheKey = '${entry.entity}:${entry.keyJson}';
        final current = simulated.containsKey(cacheKey)
            ? simulated[cacheKey]
            : await _read(entry.entity, key);
        final expected = _decodeRow(entry.afterJson);
        if (!_sameRow(current, expected)) {
          conflict = 'تغيّر سجل ${entry.entityId} بعد العملية';
          break;
        }
        final before = _decodeRow(entry.beforeJson);
        if (before == null && !table.columnsByName.containsKey('deleted_at')) {
          conflict = 'لا يمكن مزامنة التراجع عن إضافة في ${entry.entity} بأمان';
          break;
        }
        simulated[cacheKey] = before;
      }

      if (conflict != null) {
        final stamp = now();
        await db.customUpdate(
          'UPDATE undo_entries SET blocked_at = ?, blocked_reason = ? '
          'WHERE operation_id = ? AND undone_at IS NULL',
          variables: [
            Variable<int>(stamp),
            Variable<String>(conflict),
            Variable<String>(operationId),
          ],
          updates: {db.undoEntries},
        );
        return UndoWriteResult(
          UndoWriteStatus.conflict,
          label: label,
          reason: conflict,
        );
      }

      for (final entry in entries) {
        final table = tables[entry.entity]!;
        final key = _decodeKey(entry.keyJson);
        final before = _decodeRow(entry.beforeJson);
        final current = await _read(entry.entity, key);
        final stamp = now();
        if (current == null && before != null) {
          // تراجع عن حذف نهائي: يعود السجل كما كان، ويُلغى أثر حذفه قبل أن يُرسَل.
          await _revive(entry.entity, _rowId(key), stamp);
          final restored = Map<String, Object?>.from(before)
            ..remove('synced_at')
            ..['updated_at'] = stamp;
          final columns = restored.keys.toList(growable: false);
          await db.customInsert(
            'INSERT INTO "${entry.entity}" '
            '(${columns.map((c) => '"$c"').join(', ')}) '
            'VALUES (${List.filled(columns.length, '?').join(', ')})',
            variables: [for (final c in columns) _variable(restored[c])],
            updates: {table},
          );
        } else if (before == null) {
          final sets = <String>['deleted_at = ?'];
          final variables = <Variable<Object>>[Variable<int>(stamp)];
          if (table.columnsByName.containsKey('updated_at')) {
            sets.add('updated_at = ?');
            variables.add(Variable<int>(stamp));
          }
          final where = _where(key);
          await db.customUpdate(
            'UPDATE "${entry.entity}" SET ${sets.join(', ')} WHERE ${where.sql}',
            variables: [...variables, ...where.variables],
            updates: {table},
          );
        } else {
          final restored = Map<String, Object?>.from(before);
          if (table.columnsByName.containsKey('updated_at')) {
            restored['updated_at'] = stamp;
          }
          final columns = restored.keys
              .where((column) => !key.containsKey(column))
              .toList(growable: false);
          final where = _where(key);
          await db.customUpdate(
            'UPDATE "${entry.entity}" SET '
            '${columns.map((column) => '"$column" = ?').join(', ')} '
            'WHERE ${where.sql}',
            variables: [
              for (final column in columns) _variable(restored[column]),
              ...where.variables,
            ],
            updates: {table},
          );
        }
        final after = await _read(entry.entity, key);
        if (after == null) {
          throw StateError('تعذّر استعادة السجل ${entry.entityId}');
        }
        await _record(entry.entity, key, 'undo', current, after, stamp);
      }

      final stamp = now();
      await db.customUpdate(
        'UPDATE undo_entries SET undone_at = ? '
        'WHERE operation_id = ? AND undone_at IS NULL',
        variables: [Variable<int>(stamp), Variable<String>(operationId)],
        updates: {db.undoEntries},
      );
      return UndoWriteResult(UndoWriteStatus.undone, label: label);
    });
  }

  /// الوقت الحالي بالميلي ثانية، متزايد دائماً حتى داخل نفس الميلي ثانية،
  /// ليبقى «آخر تعديل يفوز» محسوماً.
  int now() {
    final current = _clock();
    _lastStamp = current > _lastStamp ? current : _lastStamp + 1;
    return _lastStamp;
  }

  /// يضيف السجل أو يحدّثه. [key] يحدد السجل (عادةً `{'id': ...}`).
  ///
  /// [action] يظهر في سجل العمليات؛ الافتراضي `create` أو `update`.
  Future<void> save<D>(
    TableInfo<Table, D> table,
    Insertable<D> row, {
    required Map<String, Object> key,
    String? action,
  }) {
    return db.transaction(() async {
      final name = table.actualTableName;
      final before = await _read(name, key);
      // معرّف محسوم (حضور تلميذ في حصة) يعود بعد حذفه نهائياً: يُلغى أثر الحذف أولاً.
      if (before == null && purgeable.contains(name)) {
        await _revive(name, _rowId(key), now());
      }
      // `toColumns(false)` يُبقي القيم الفارغة الصريحة، فيُمسح الحقل عند
      // التحديث بدل أن يُتجاهل.
      final values = Map<String, Expression<Object>>.from(row.toColumns(false));
      if (table.columnsByName.containsKey('deleted_at') &&
          !values.containsKey('deleted_at')) {
        values['deleted_at'] = const Variable<int>(null);
      }
      await db
          .into(table)
          .insertOnConflictUpdate(RawValuesInsertable<D>(values));
      final stamp = now();
      await _stamp(table, key, stamp, createdAt: before?['created_at']);
      final after = await _read(name, key);
      if (after == null) {
        throw StateError('السجل غير موجود بعد الحفظ في $name');
      }
      await _record(
        name,
        key,
        action ?? (before == null ? 'create' : 'update'),
        before,
        after,
        stamp,
      );
    });
  }

  /// يغيّر أعمدة محددة في سجل موجود (مثل رابط الصورة بعد اكتمال الرفع).
  ///
  /// يعيد `false` إن لم يوجد السجل. أسماء الأعمدة كما هي في القاعدة.
  Future<bool> patch(
    TableInfo<Table, Object?> table, {
    required Map<String, Object> key,
    required Map<String, Object?> values,
    String action = 'update',
  }) {
    if (values.isEmpty) {
      throw ArgumentError.value(values, 'values', 'لا أعمدة للتغيير');
    }
    for (final column in values.keys) {
      if (!table.columnsByName.containsKey(column)) {
        throw ArgumentError.value(column, 'values', 'عمود غير معروف');
      }
    }
    return db.transaction(() async {
      final name = table.actualTableName;
      final before = await _read(name, key);
      if (before == null) return false;
      final stamp = now();
      final where = _where(key);
      final sets = values.keys.map((c) => '"$c" = ?').join(', ');
      await db.customUpdate(
        'UPDATE "$name" SET $sets WHERE ${where.sql}',
        variables: [
          for (final value in values.values)
            value == null
                ? const Variable<String>(null)
                : Variable<Object>(value),
          ...where.variables,
        ],
        updates: {table},
      );
      await _stamp(table, key, stamp, createdAt: before['created_at']);
      final after = await _read(name, key);
      await _record(name, key, action, before, after!, stamp);
      return true;
    });
  }

  /// حذف ناعم: يضع `deleted_at` ويُبقي السجل للسجل المالي والحضور.
  ///
  /// يعيد `false` إن لم يوجد السجل أو كان محذوفاً من قبل.
  Future<bool> softDelete(
    TableInfo<Table, Object?> table, {
    required Map<String, Object> key,
  }) {
    return db.transaction(() async {
      final name = table.actualTableName;
      final before = await _read(name, key);
      if (before == null || before['deleted_at'] != null) return false;
      final stamp = now();
      final where = _where(key);
      await db.customUpdate(
        'UPDATE "$name" SET deleted_at = ?, updated_at = ? WHERE ${where.sql}',
        variables: [
          Variable<int>(stamp),
          Variable<int>(stamp),
          ...where.variables,
        ],
        updates: {table},
      );
      final after = await _read(name, key);
      await _record(name, key, 'delete', before, after!, stamp);
      return true;
    });
  }

  /// حذف نهائي (R27): يُمحى السجل من القاعدة، ويبقى أثر بمعرّفه في `deleted_records` يحذفه به الخادم
  /// وبقية الأجهزة، وسطر في سجل العمليات بمن حذف ومتى وماذا. يمكن التراجع عنه مباشرة.
  ///
  /// يعيد `false` إن لم يوجد السجل.
  Future<bool> purge(
    TableInfo<Table, Object?> table, {
    required Map<String, Object> key,
  }) {
    final name = table.actualTableName;
    if (!purgeable.contains(name)) {
      throw ArgumentError.value(
        name,
        'table',
        'لا يُحذف من هذا الجدول نهائياً',
      );
    }
    return db.transaction(() async {
      final before = await _read(name, key);
      if (before == null) return false;
      final stamp = now();
      final rowId = _rowId(key);
      final where = _where(key);
      await db.customUpdate(
        'DELETE FROM "$name" WHERE ${where.sql}',
        variables: where.variables,
        updates: {table},
        updateKind: UpdateKind.delete,
      );
      // إرسال معلّق لهذا السجل لم يعد له معنى.
      await _dequeue(name, rowId);
      final id = StableId.deletedRecord(name, rowId);
      final existing = await _read('deleted_records', {'id': id});
      await db
          .into(db.deletedRecords)
          .insertOnConflictUpdate(
            DeletedRecordsCompanion.insert(
              id: id,
              createdAt: existing?['created_at'] as int? ?? stamp,
              updatedAt: stamp,
              deletedAt: const Value(null),
              entity: name,
              targetId: rowId,
              receiptNumber: Value(before['receipt_number'] as String?),
              deletedBy: actor().userId,
            ),
          );
      await _enqueue(
        'deleted_records',
        id,
        (await _read('deleted_records', {'id': id}))!,
        stamp,
      );
      await _record(name, key, 'purge', before, null, stamp);
      return true;
    });
  }

  /// يلغي أثر حذف نهائي سابق لهذا السجل إن وُجد.
  Future<void> _revive(String table, String rowId, int stamp) async {
    final id = StableId.deletedRecord(table, rowId);
    final changed = await db.customUpdate(
      'UPDATE deleted_records SET deleted_at = ?, updated_at = ? '
      'WHERE id = ? AND deleted_at IS NULL',
      variables: [
        Variable<int>(stamp),
        Variable<int>(stamp),
        Variable<String>(id),
      ],
      updates: {db.deletedRecords},
    );
    if (changed == 0) return;
    await _enqueue(
      'deleted_records',
      id,
      (await _read('deleted_records', {'id': id}))!,
      stamp,
    );
  }

  Future<void> _dequeue(String table, String rowId) => db.customUpdate(
    'DELETE FROM outbox WHERE target_table = ? AND row_id = ?',
    variables: [Variable<String>(table), Variable<String>(rowId)],
    updates: {db.outbox},
    updateKind: UpdateKind.delete,
  );

  Future<void> _stamp(
    TableInfo<Table, Object?> table,
    Map<String, Object> key,
    int stamp, {
    Object? createdAt,
  }) async {
    final name = table.actualTableName;
    final columns = table.columnsByName;
    final sets = <String>[];
    final variables = <Variable<Object>>[];
    if (columns.containsKey('updated_at')) {
      sets.add('updated_at = ?');
      variables.add(Variable<int>(stamp));
    }
    if (columns.containsKey('created_at')) {
      sets.add('created_at = ?');
      variables.add(Variable<int>(createdAt is int ? createdAt : stamp));
    }
    if (sets.isEmpty) return;
    final where = _where(key);
    await db.customUpdate(
      'UPDATE "$name" SET ${sets.join(', ')} WHERE ${where.sql}',
      variables: [...variables, ...where.variables],
      updates: {table},
    );
  }

  Future<void> _record(
    String table,
    Map<String, Object> key,
    String action,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    int stamp,
  ) async {
    final refusal = guard?.call(table);
    if (refusal != null) throw ValidationException.field('guard', refusal);
    final rowId = _rowId(key);
    // الحذف النهائي لا يرسل السجل نفسه؛ أثره في `deleted_records`.
    if (after != null) await _enqueue(table, rowId, after, stamp);
    if (unaudited.contains(table)) return;
    final who = actor();
    await _log(who, table, rowId, action, before, after, stamp);
    if (action == 'undo') return;

    final scope = Zone.current[_undoScopeKey] as _UndoScope?;
    final whoForUndo = who;
    await db
        .into(db.undoEntries)
        .insert(
          UndoEntriesCompanion.insert(
            operationId: scope?.id ?? newId(),
            userId: whoForUndo.userId,
            userName: whoForUndo.userName,
            label: scope?.label ?? _undoLabel(action, table),
            entity: table,
            entityId: rowId,
            keyJson: jsonEncode(key),
            action: action,
            beforeJson: Value(before == null ? null : jsonEncode(before)),
            afterJson: jsonEncode(after),
            createdAt: stamp,
          ),
        );
  }

  /// سطر في سجل العمليات لحدث ليس تغيير سجل (جلسة مساعدة من بعيد). لا تراجع عنه. [who] صاحبه ولو خرج من حسابه.
  Future<void> logEvent(
    String action,
    String entity,
    String entityId, {
    required Actor who,
    Map<String, Object?>? details,
  }) => db.transaction(
    () => _log(who, entity, entityId, action, null, details, now()),
  );

  Future<void> _log(
    Actor who,
    String table,
    String rowId,
    String action,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    int stamp,
  ) async {
    final entry = <String, Object?>{
      'id': newId(),
      'user_id': who.userId,
      'user_name': who.userName,
      'action': action,
      'entity': table,
      'entity_id': rowId,
      'before': before == null ? null : jsonEncode(before),
      'after': action == 'delete' || after == null ? null : jsonEncode(after),
      'created_at': stamp,
      'updated_at': stamp,
    };
    await db.customInsert(
      'INSERT INTO audit_log (id, user_id, user_name, action, entity, '
      'entity_id, "before", "after", created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      variables: [
        for (final value in entry.values)
          value == null
              ? const Variable<String>(null)
              : Variable<Object>(value),
      ],
      updates: {db.auditLog},
    );
    await _enqueue('audit_log', entry['id']! as String, entry, stamp);
  }

  /// يضع السجل في طابور الدفع. عملية معلّقة أقدم لنفس السجل تُستبدل،
  /// فيُرسل إلى الخادم آخر حالة فقط، وفي مكانها من الطابور: حصة سُجّل حضورها ثم أُغلقت دون إنترنت تبقى قبل حضورها.
  Future<void> _enqueue(
    String table,
    String rowId,
    Map<String, Object?> payload,
    int stamp,
  ) async {
    final body = jsonEncode(payload);
    final replaced =
        await (db.update(db.outbox)..where(
              (o) => o.targetTable.equals(table) & o.rowId.equals(rowId),
            ))
            .write(
              OutboxCompanion(
                payload: Value(body),
                createdAt: Value(stamp),
                attempts: const Value(0),
                lastError: const Value(null),
                nextAttemptAt: const Value(0),
              ),
            );
    if (replaced > 0) return;
    await db
        .into(db.outbox)
        .insert(
          OutboxCompanion.insert(
            targetTable: table,
            rowId: rowId,
            payload: body,
            createdAt: stamp,
          ),
        );
  }

  Future<Map<String, Object?>?> _read(
    String table,
    Map<String, Object> key,
  ) async {
    final where = _where(key);
    final row = await db
        .customSelect(
          'SELECT * FROM "$table" WHERE ${where.sql}',
          variables: where.variables,
        )
        .getSingleOrNull();
    return row?.data;
  }

  static String _rowId(Map<String, Object> key) {
    if (key.length == 1) return key.values.single.toString();
    return jsonEncode(key);
  }

  static Map<String, Object> _decodeKey(String value) =>
      (jsonDecode(value) as Map).map(
        (key, value) => MapEntry(key.toString(), value as Object),
      );

  static Map<String, Object?>? _decodeRow(String? value) {
    // `'null'`: لا سجل بعد العملية (حذف نهائي).
    if (value == null || value == 'null') return null;
    return (jsonDecode(value) as Map).map(
      (key, value) => MapEntry(key.toString(), value),
    );
  }

  static bool _sameRow(
    Map<String, Object?>? current,
    Map<String, Object?>? expected,
  ) {
    if (current == null || expected == null) return current == expected;
    final currentComparable = Map<String, Object?>.from(current)
      ..remove('synced_at');
    final expectedComparable = Map<String, Object?>.from(expected)
      ..remove('synced_at');
    String canonical(Map<String, Object?> row) {
      final keys = row.keys.toList()..sort();
      return jsonEncode({for (final key in keys) key: row[key]});
    }

    return canonical(currentComparable) == canonical(expectedComparable);
  }

  static String _undoLabel(String action, String table) {
    final verb = action == 'delete' || action == 'purge'
        ? 'حذف'
        : action == 'create'
        ? 'إضافة'
        : action.contains('pay') || action.contains('receive')
        ? 'تسجيل دفعة'
        : 'تعديل';
    return '$verb $table';
  }

  static Variable<Object> _variable(Object? value) =>
      value == null ? const Variable<String>(null) : Variable<Object>(value);

  static ({String sql, List<Variable<Object>> variables}) _where(
    Map<String, Object> key,
  ) {
    if (key.isEmpty) {
      throw ArgumentError.value(key, 'key', 'مفتاح السجل فارغ');
    }
    return (
      sql: key.keys.map((column) => '"$column" = ?').join(' AND '),
      variables: [for (final value in key.values) Variable<Object>(value)],
    );
  }
}
