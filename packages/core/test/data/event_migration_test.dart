import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// جداول الفعاليات التي أضافتها النسخة 15.
const _eventTables = [
  'school_events',
  'event_participants',
  'event_payments',
  'event_expenses',
];

Future<List<String>> _tables(AppDatabase db) async => [
  for (final row
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get())
    row.read<String>('name'),
];

Future<Map<String, String>> _eventIndexes(AppDatabase db) async => {
  for (final row
      in await db
          .customSelect(
            "SELECT name, sql FROM sqlite_master WHERE type = 'index' "
            'AND sql IS NOT NULL AND tbl_name IN '
            '(${_eventTables.map((t) => "'$t'").join(', ')})',
          )
          .get())
    row.read<String>('name'): row.read<String>('sql'),
};

Future<Map<String, String>> _snapshot(AppDatabase db) async {
  final result = <String, String>{};
  for (final table in await _tables(db)) {
    if (_eventTables.contains(table)) continue;
    final rows = await db
        .customSelect('SELECT * FROM "$table" ORDER BY rowid')
        .get();
    result[table] = jsonEncode([for (final r in rows) r.data]);
  }
  return result;
}

void main() {
  test(
    'ترقية قاعدة من النسخة 14 تضيف جداول الفعاليات ولا تمسّ أي سجل',
    () async {
      final dir = await Directory.systemTemp.createTemp('mig14');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/school.sqlite');

      final env = TestEnv(executor: NativeDatabase(file));
      await env.subject();
      await env.teacher();
      await env.room();
      await env.group();
      for (var s = 0; s < 12; s++) {
        await env.student(id: 's$s');
      }
      await ActivityService(env.db, env.writer).save(title: 'نشاط قديم');
      await SettingsService(
        env.db,
        env.writer,
      ).save(const SchoolSettings(schoolName: 'مدرسة الاختبار'));

      // ما كانت عليه النسخة 14: بلا جداول الفعاليات.
      final fresh = await _eventIndexes(env.db);
      expect(fresh, hasLength(13));
      for (final table in _eventTables.reversed) {
        await env.db.customStatement('DROP TABLE "$table"');
      }
      await env.db.customStatement('PRAGMA user_version = 14');
      final before = await _snapshot(env.db);
      expect(before['students'], contains('s11'));
      expect(before['activities'], contains('نشاط قديم'));
      await env.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);

      expect(await _snapshot(db), before);
      final tables = await _tables(db);
      for (final table in _eventTables) {
        expect(tables, contains(table));
        final n = await db
            .customSelect('SELECT COUNT(*) AS n FROM "$table"')
            .getSingle();
        expect(n.read<int>('n'), 0, reason: table);
      }
      expect(await _eventIndexes(db), fresh);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);
      expect(db.schemaVersion, greaterThanOrEqualTo(15));

      // الفهرس الفريد يعمل بعد الترقية: لا يُسجَّل التلميذ في الفعالية مرتين.
      await db
          .into(db.schoolEvents)
          .insert(
            SchoolEventsCompanion.insert(
              id: 'ev1',
              createdAt: 1,
              updatedAt: 1,
              title: 'رحلة',
              startDate: '2027-01-10',
              fee: 1000,
              createdBy: 'u1',
            ),
          );
      Future<void> join(String id) => db
          .into(db.eventParticipants)
          .insert(
            EventParticipantsCompanion.insert(
              id: id,
              createdAt: 1,
              updatedAt: 1,
              eventId: 'ev1',
              studentId: 's1',
              status: 'confirmed',
              source: 'admin',
              feeDue: 1000,
            ),
          );
      await join('p1');
      await expectLater(join('p2'), throwsA(isA<SqliteException>()));
    },
  );
}
