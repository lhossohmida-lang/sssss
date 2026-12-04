import 'package:drift/drift.dart';

import '../data/local/app_database.dart';

/// أسماء الأشخاص (تلاميذ، أساتذة، عمال، أولياء لهم حساب مستقل): لا يتكرر اسم بين أي شخصين (R30).
abstract final class PersonNames {
  /// رسالة الرفض، يتبعها صاحب الاسم الموجود.
  static const String takenMessage = 'هذا الاسم مسجَّل من قبل';

  /// صيغة المقارنة (والدخول): دون تشكيل ولا تطويل ولا مسافات زائدة، وبتوحيد أ إ آ ا، و ة ه، و ى ي،
  /// وبأحرف لاتينية صغيرة.
  static String fold(String name) => name
      .replaceAll(RegExp('[\u064B-\u065F\u0670\u0640\u200C-\u200F\u061C]'), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// نوع صاحب الاسم [name] إن كان لشخص حيّ غير [exceptId] («تلميذ»، «أستاذ»، «عامل»، «وليّ»)، وإلا
  /// `null`.
  static Future<String?> takenBy(
    AppDatabase db,
    String name, {
    String? exceptId,
  }) async {
    final wanted = fold(name);
    if (wanted.isEmpty) return null;
    final rows = await db
        .customSelect(
          "SELECT id, first_name || ' ' || last_name AS name, 'تلميذ' AS kind "
          'FROM students WHERE deleted_at IS NULL '
          'UNION ALL '
          "SELECT id, name, 'أستاذ' FROM teachers WHERE deleted_at IS NULL "
          'UNION ALL '
          "SELECT id, name, 'عامل' FROM workers WHERE deleted_at IS NULL "
          'UNION ALL '
          "SELECT id, name, 'وليّ' FROM parents "
          'WHERE deleted_at IS NULL AND is_guardian = 1',
          readsFrom: {db.students, db.teachers, db.workers, db.parents},
        )
        .get();
    for (final row in rows) {
      if (row.read<String>('id') == exceptId) continue;
      if (fold(row.read<String>('name')) == wanted) {
        return row.read<String>('kind');
      }
    }
    return null;
  }

  /// رسالة الرفض إن كان [name] لشخص آخر، وإلا `null`. عند التعديل: من لم يتغيّر اسمه لا يُمنع من
  /// تعديل بقية بياناته ولو كان مكرراً من قبل.
  static Future<String?> problem(
    AppDatabase db,
    String name, {
    String? personId,
  }) async {
    if (personId != null) {
      final current = await _nameOf(db, personId);
      if (current != null && fold(current) == fold(name)) return null;
    }
    final kind = await takenBy(db, name, exceptId: personId);
    return kind == null ? null : '$takenMessage ($kind)';
  }

  static Future<String?> _nameOf(AppDatabase db, String id) async {
    final student = await (db.select(
      db.students,
    )..where((s) => s.id.equals(id))).getSingleOrNull();
    if (student != null) return '${student.firstName} ${student.lastName}';
    final teacher = await (db.select(
      db.teachers,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (teacher != null) return teacher.name;
    final worker = await (db.select(
      db.workers,
    )..where((w) => w.id.equals(id))).getSingleOrNull();
    if (worker != null) return worker.name;
    final guardian =
        await (db.select(db.parents)
              ..where((p) => p.id.equals(id) & p.isGuardian.equals(true)))
            .getSingleOrNull();
    return guardian?.name;
  }
}
