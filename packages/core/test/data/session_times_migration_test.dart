import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// النسخة المحلية 17: وقت بداية الحصة ونهايتها الفعليان (الترحيل 0025 على الخادم).
void main() {
  const actual = ['actual_start_minutes', 'actual_end_minutes'];

  Future<File> dbFile(String name) async {
    final dir = await Directory.systemTemp.createTemp(name);
    addTearDown(() => dir.delete(recursive: true));
    return File('${dir.path}/school.sqlite');
  }

  Future<void> fill(TestEnv env) async {
    await env.subject();
    await env.teacher();
    await env.group();
    await env.db
        .into(env.db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 'se1',
            createdAt: 1,
            updatedAt: 7,
            groupId: 'g1',
            cycleNumber: 1,
            sessionNumber: const Value(1),
            date: '2026-11-14',
            startMinutes: 840,
            endMinutes: 930,
            closedAt: const Value(5),
          ),
        );
  }

  Future<Map<String, Object?>> session(AppDatabase db) async =>
      (await db.customSelect('SELECT * FROM sessions').getSingle()).data;

  test('ترقية قاعدة من النسخة 16 تضيف وقتي الحصة فارغين وتبقي سجلاتها', () async {
    final file = await dbFile('mig16');
    final old = TestEnv(executor: NativeDatabase(file));
    await fill(old);
    for (final column in actual) {
      await old.db.customStatement('ALTER TABLE sessions DROP COLUMN $column');
    }
    await old.db.customStatement('PRAGMA user_version = 16');
    for (final table in ['sessions', 'groups', 'students']) {
      await old.db
          .into(old.db.syncState)
          .insert(
            SyncStateCompanion.insert(
              targetTable: table,
              lastPulledAt: const Value(40),
            ),
          );
    }
    final before = await session(old.db);
    expect(before.keys, isNot(contains(actual.first)));
    await old.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(await session(db), {
      ...before,
      for (final column in actual) column: null,
    });
    final row = await db.select(db.sessions).getSingle();
    expect(row.actualStartMinutes, isNull);
    expect(row.actualEndMinutes, isNull);
    // ما سُحب قبل الترقية يُسحب من جديد بعموديه؛ وبقية الجداول تكمل من مؤشرها.
    expect(
      {for (final s in await db.select(db.syncState).get()) s.targetTable},
      {'students'},
    );
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, db.schemaVersion);
    expect(db.schemaVersion, greaterThanOrEqualTo(17));
  });

  test('ترقية توقفت بعد إضافة عمود تكتمل حين تُعاد', () async {
    final file = await dbFile('mig16b');
    final old = TestEnv(executor: NativeDatabase(file));
    await fill(old);
    await old.db.customStatement(
      'ALTER TABLE sessions DROP COLUMN ${actual.last}',
    );
    await old.db.customStatement('PRAGMA user_version = 16');
    await old.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    final row = await db.select(db.sessions).getSingle();
    expect(row.id, 'se1');
    expect(row.actualEndMinutes, isNull);
  });
}
