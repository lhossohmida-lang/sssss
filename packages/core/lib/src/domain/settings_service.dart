import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'enums.dart';
import 'school_settings.dart';
import 'stable_id.dart';

/// إعدادات غير صالحة: مفتاح الإعداد ← رسالة الخطأ بالعربية.
class SettingsValidationException implements Exception {
  const SettingsValidationException(this.errors);

  final Map<String, String> errors;

  @override
  String toString() => errors.values.join('، ');
}

/// قراءة إعدادات المدرسة وحفظها. الكتابة عبر `SyncWriter` فتصل كل الأجهزة.
class SettingsService {
  SettingsService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  /// الإعدادات الحالية (الافتراضية لما لم يُحفظ).
  Future<SchoolSettings> load() async {
    final rows = await (db.select(
      db.settings,
    )..where((row) => row.deletedAt.isNull())).get();
    return SchoolSettings.fromMap({for (final r in rows) r.key: r.value});
  }

  /// الإعدادات وتتحدث مع كل تغيير (حتى القادم من جهاز آخر).
  Stream<SchoolSettings> watch() =>
      (db.select(
        db.settings,
      )..where((row) => row.deletedAt.isNull())).watch().map(
        (rows) =>
            SchoolSettings.fromMap({for (final r in rows) r.key: r.value}),
      );

  /// يحفظ ما تغيّر فقط. يرمي [SettingsValidationException] إن كانت القيم غير
  /// صالحة، فلا يُكتب شيء.
  ///
  /// [base] ما قُرئ حين بدأ التعديل (ما عرضته الشاشة عند فتحها): معها لا يُكتب إلا ما يختلف عنها، فلا
  /// تعود خانة لم يلمسها أحد هنا إلى قيمتها القديمة إن غيّرها جهاز آخر والشاشة مفتوحة. والتحقق عندئذ
  /// مما ستصير إليه المدرسة بعد الحفظ، ولا يمنعه خطأ قديم في خانة لم تُلمس.
  Future<void> save(SchoolSettings settings, {SchoolSettings? base}) async {
    final current = await (db.select(
      db.settings,
    )..where((row) => row.deletedAt.isNull())).get();
    final stored = {for (final r in current) r.key: r.value};
    final shown = base?.toMap();
    final wanted = {
      for (final entry in settings.toMap().entries)
        if (shown == null || shown[entry.key] != entry.value)
          entry.key: entry.value,
    };
    final errors = shown == null
        ? settings.validate()
        : SchoolSettings.fromMap({...stored, ...wanted}).validate();
    if (shown != null && errors.isNotEmpty) {
      final old = SchoolSettings.fromMap(stored).validate();
      errors.removeWhere(
        (key, message) => !wanted.containsKey(key) && old[key] == message,
      );
    }
    if (errors.isNotEmpty) throw SettingsValidationException(errors);
    final defaults = const SchoolSettings().toMap();
    final changed = [
      for (final entry in wanted.entries)
        if (stored[entry.key] != entry.value &&
            // مفتاح لم يصل هذا الجهاز بعد وقيمته المطلوبة هي الافتراضية: لا يُكتب. يُقرأ بالافتراضية
            // هنا على كل حال، وكتابته تمحو على الخادم قيمة اختارها جهاز آخر ولم تُسحب بعد (هكذا
            // أُطفئت «أقسام المدرسة الخاصة» في مدرسة كاملة لأن هاتفاً حفظ قبل أن تكتمل مزامنته).
            (stored.containsKey(entry.key) ||
                defaults[entry.key] != entry.value))
          entry,
    ];
    if (changed.isEmpty) return;
    await db.transaction(() async {
      for (final entry in changed) {
        await writer.save(
          db.settings,
          SettingsCompanion.insert(
            key: entry.key,
            value: entry.value,
            updatedAt: writer.now(),
            deletedAt: const Value(null),
          ),
          key: {'key': entry.key},
        );
      }
    });
  }
}

/// المستويات الدراسية: الافتراضية عند أول تشغيل، ثم قابلة للتعديل.
class LevelService {
  LevelService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  /// ترتيب الطور في الفرز: كل طور في مئة، وسنواته بعد ذلك.
  static int _base(EducationStage stage) => (stage.index + 1) * 100;

  /// يضيف المستويات الافتراضية (ابتدائي 1–5، متوسط 1–4، ثانوي 1–3) مرة واحدة.
  ///
  /// من حذف مستوى افتراضياً لا يعود إليه عند إعادة التشغيل. وجهازان يبدآن
  /// دون إنترنت ينتجان نفس المعرّفات فيندمجان عند المزامنة.
  Future<void> ensureDefaults() async {
    final seeded =
        await (db.select(db.settings)
              ..where((t) => t.key.equals(_seededKey) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (seeded != null) return;
    final existing = await (db.select(db.levels)).get();
    await db.transaction(() async {
      if (existing.isEmpty) {
        for (final stage in EducationStage.values) {
          for (var grade = 1; grade <= stage.defaultGrades; grade++) {
            final id = StableId.defaultLevel(stage.code, grade);
            await writer.save(
              db.levels,
              LevelsCompanion.insert(
                id: id,
                createdAt: 0,
                updatedAt: 0,
                name: '$grade ${stage.label}',
                stage: stage.code,
                sortOrder: _base(stage) + grade,
              ),
              key: {'id': id},
            );
          }
        }
      }
      await writer.save(
        db.settings,
        SettingsCompanion.insert(
          key: _seededKey,
          value: '1',
          updatedAt: writer.now(),
          deletedAt: const Value(null),
        ),
        key: {'key': _seededKey},
      );
    });
  }

  static const String _seededKey = 'levels_seeded';

  /// المستويات الحية مرتبة بالطور ثم السنة.
  Stream<List<LevelRow>> watchAll() {
    final query = db.select(db.levels)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    return query.watch();
  }

  /// يضيف مستوى جديداً في آخر طوره. يرمي [ArgumentError] إن كان الاسم فارغاً
  /// أو مكرراً.
  Future<LevelRow> add({
    required String name,
    required EducationStage stage,
  }) async {
    final trimmed = name.trim();
    await _checkName(trimmed);
    final range = await (db.select(
      db.levels,
    )..where((t) => t.stage.equals(stage.code) & t.deletedAt.isNull())).get();
    final top = range.fold<int>(
      _base(stage),
      (max, r) => r.sortOrder > max ? r.sortOrder : max,
    );
    final id = writer.newId();
    await writer.save(
      db.levels,
      LevelsCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        name: trimmed,
        stage: stage.code,
        sortOrder: top + 1,
      ),
      key: {'id': id},
    );
    return (db.select(db.levels)..where((t) => t.id.equals(id))).getSingle();
  }

  /// يغيّر اسم مستوى. يعيد `false` إن لم يوجد.
  Future<bool> rename(String id, String name) async {
    final trimmed = name.trim();
    await _checkName(trimmed, exceptId: id);
    return writer.patch(db.levels, key: {'id': id}, values: {'name': trimmed});
  }

  /// حذف ناعم؛ التلاميذ والمواد المرتبطة تحتفظ باسم المستوى في سجلاتها.
  Future<bool> remove(String id) =>
      writer.softDelete(db.levels, key: {'id': id});

  Future<void> _checkName(String name, {String? exceptId}) async {
    if (name.isEmpty) throw ArgumentError('أدخل اسم المستوى');
    final clash = await (db.select(
      db.levels,
    )..where((t) => t.name.equals(name) & t.deletedAt.isNull())).get();
    if (clash.any((r) => r.id != exceptId)) {
      throw ArgumentError('يوجد مستوى بهذا الاسم');
    }
  }
}
