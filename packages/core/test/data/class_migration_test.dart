import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// جداول الأقسام التي أضافتها النسخة 14.
const _classTables = [
  'school_classes',
  'class_periods',
  'class_students',
  'class_sessions',
  'class_attendance',
  'class_fee_periods',
  'class_fee_payments',
  'teacher_pay_rules',
  'class_teacher_payments',
  'student_notes',
];

/// كل جداول القاعدة (عدا جداول SQLite الداخلية).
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

/// فهارس جداول الأقسام بأسمائها ونصوصها.
Future<Map<String, String>> _classIndexes(AppDatabase db) async => {
  for (final row
      in await db
          .customSelect(
            "SELECT name, sql FROM sqlite_master WHERE type = 'index' "
            'AND sql IS NOT NULL AND tbl_name IN '
            '(${_classTables.map((t) => "'$t'").join(', ')})',
          )
          .get())
    row.read<String>('name'): row.read<String>('sql'),
};

/// بصمة كاملة لمحتوى كل جدول قديم: كل صف بكل أعمدته.
Future<Map<String, String>> _snapshot(AppDatabase db) async {
  final result = <String, String>{};
  for (final table in await _tables(db)) {
    if (_classTables.contains(table)) continue;
    final rows = await db
        .customSelect('SELECT * FROM "$table" ORDER BY rowid')
        .get();
    result[table] = jsonEncode([for (final r in rows) r.data]);
  }
  return result;
}

void main() {
  test('ترقية قاعدة من النسخة 13 تضيف جداول الأقسام ولا تمسّ أي سجل', () async {
    final dir = await Directory.systemTemp.createTemp('mig13');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/school.sqlite');

    // قاعدة بمعطيات مولَّدة: مواد وأساتذة وأفواج وتلاميذ وتسجيلات وحصص وحضور ودفعات وإعدادات.
    final env = TestEnv(executor: NativeDatabase(file));
    final random = Random(14);
    for (var i = 0; i < 3; i++) {
      await env.subject(id: 'sub$i', price: 1500 + 500 * i);
    }
    for (var i = 0; i < 4; i++) {
      await env.teacher(id: 't$i', rate: 800 + 100 * i);
    }
    await env.room();
    for (var g = 0; g < 6; g++) {
      await env.group(
        id: 'g$g',
        number: g + 1,
        teacherId: 't${g % 4}',
        subjectId: 'sub${g % 3}',
        roomId: 'r1',
        price: 2000 + 100 * g,
      );
      await env.slot(id: 'sl$g', groupId: 'g$g', weekday: 1 + g % 5);
    }
    final payments = PaymentService(
      env.db,
      env.writer,
      DuesService(env.db, env.writer),
      DeviceInfoStore(env.db, random: Random(7)),
    );
    for (var s = 0; s < 40; s++) {
      await env.student(id: 's$s');
      final groupId = 'g${random.nextInt(6)}';
      await env.enroll(
        id: 'e$s',
        groupId: groupId,
        studentId: 's$s',
        price: 2000 + 100 * random.nextInt(5),
      );
      if (s.isEven) {
        await payments.record(
          studentId: 's$s',
          type: PaymentType.month,
          groupId: groupId,
          cycleNumber: 1,
          amount: 500 + random.nextInt(1000),
        );
      }
    }
    await SettingsService(
      env.db,
      env.writer,
    ).save(const SchoolSettings(schoolName: 'مدرسة الاختبار'));

    // ما كانت عليه النسخة 13: بلا جداول الأقسام.
    final fresh = await _classIndexes(env.db);
    expect(fresh, isNotEmpty);
    for (final table in _classTables) {
      await env.db.customStatement('DROP TABLE "$table"');
    }
    await env.db.customStatement('PRAGMA user_version = 13');
    final before = await _snapshot(env.db);
    expect(before['students'], contains('s39'));
    await env.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);

    // كل سجل قديم كما هو، بكل أعمدته.
    expect(await _snapshot(db), before);
    // الجداول العشرة موجودة فارغة، بفهارسها نفسها في القاعدة الجديدة.
    final tables = await _tables(db);
    for (final table in _classTables) {
      expect(tables, contains(table));
      final n = await db
          .customSelect('SELECT COUNT(*) AS n FROM "$table"')
          .getSingle();
      expect(n.read<int>('n'), 0, reason: table);
    }
    expect(await _classIndexes(db), fresh);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, db.schemaVersion);

    // الفهرس الفريد يعمل بعد الترقية: لا يُسجَّل تلميذ في القسم مرتين.
    Future<void> enrol(String id) => db
        .into(db.classStudents)
        .insert(
          ClassStudentsCompanion.insert(
            id: id,
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            studentId: 's1',
            joinedAt: 1,
          ),
        );
    await db
        .into(db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'lv1',
            createdAt: 1,
            updatedAt: 1,
            name: 'أولى متوسط',
            stage: 'middle',
            sortOrder: 1,
          ),
        );
    await db
        .into(db.schoolClasses)
        .insert(
          SchoolClassesCompanion.insert(
            id: 'c1',
            createdAt: 1,
            updatedAt: 1,
            levelId: 'lv1',
            name: '1م1',
          ),
        );
    await enrol('cs1');
    await expectLater(enrol('cs2'), throwsA(isA<SqliteException>()));
  });
}
