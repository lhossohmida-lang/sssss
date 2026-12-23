import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';

/// نتيجة إضافة تلاميذ موجودين دفعة واحدة (إلى فوج أو قسم أو حصة): من أُضيف، ومن لم يُضَف وسبب ذلك.
class ExistingStudentsResult {
  const ExistingStudentsResult({required this.added, required this.skipped});

  /// معرّفات من أُضيفوا.
  final List<String> added;

  /// معرّف من لم يُضَف ← السبب (منتسب أصلاً، غير موجود...).
  final Map<String, String> skipped;
}

/// سبب تخطي معرّف لا تلميذ له.
const String missingStudentReason = 'التلميذ غير موجود';

/// معرّفات كثيرة في متغير واحد، للشرط `x IN (SELECT value FROM json_each(?))`: لا يبلغ الاستعلام حدّ SQLite
/// لعدد المتغيرات (32766) مهما كثرت.
Variable<String> idList(Iterable<String> ids) =>
    Variable<String>(jsonEncode(ids.toList()));

/// التلاميذ الأحياء من [ids]، مهما كثروا.
Future<Map<String, StudentRow>> liveStudents(
  AppDatabase db,
  Iterable<String> ids,
) async {
  final rows = await db
      .customSelect(
        'SELECT * FROM students WHERE deleted_at IS NULL '
        'AND id IN (SELECT value FROM json_each(?))',
        variables: [idList(ids)],
        readsFrom: {db.students},
      )
      .get();
  return {
    for (final row in rows) row.read<String>('id'): db.students.map(row.data),
  };
}
