import 'package:drift/drift.dart' show Variable;

import '../data/local/app_database.dart';
import '../domain/setting_keys.dart';

/// ما يُرسل إلى الدليل عن قاعدة تجربة هذا الجهاز لواجهة المطوّر: أعداد فقط (لا أسماء)، واسم المدرسة التجريبية.
class TrialSnapshot {
  const TrialSnapshot({required this.stats, this.schoolName});

  /// `{"students": n, "teachers": n, "groups": n}`.
  final Map<String, int> stats;

  /// إعداد اسم المدرسة في التجربة، أو `null` إن لم يُكتب.
  final String? schoolName;

  /// يعدّ الصفوف غير المحذوفة ويقرأ اسم المدرسة من [db]. أي خطأ يعيد `null` (لا يمنع شيئاً).
  static Future<TrialSnapshot?> read(AppDatabase db) async {
    try {
      Future<int> count(String table) async {
        final row = await db
            .customSelect(
              'SELECT COUNT(*) AS n FROM $table WHERE deleted_at IS NULL',
            )
            .getSingle();
        return row.read<int>('n');
      }

      final name = await db
          .customSelect(
            'SELECT value FROM settings WHERE key = ? AND deleted_at IS NULL',
            variables: [Variable.withString(SettingKeys.schoolName)],
          )
          .getSingleOrNull();
      final school = name?.read<String>('value').trim() ?? '';
      return TrialSnapshot(
        stats: {
          'students': await count('students'),
          'teachers': await count('teachers'),
          'groups': await count('groups'),
        },
        schoolName: school.isEmpty
            ? null
            : school.length > 80
            ? school.substring(0, 80)
            : school,
      );
    } on Object {
      return null;
    }
  }
}
