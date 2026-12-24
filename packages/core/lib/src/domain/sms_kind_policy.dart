import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'setting_keys.dart';
import 'sms_templates.dart';

/// أنواع رسائل SMS التي أوقفها المدير.
///
/// لكل نوع من الرسائل (وصل الدفع، غياب التلميذ، تذكير المستحقات...) مفتاح قالبه. المدير يوقف نوعاً
/// فلا تُوضع رسائله في الطابور ولا تُرسل (ما كان منها منتظراً وقت الإيقاف يُلغى عند أول إرسال). القائمة
/// في جدول `settings` المتزامن، فيسري الإيقاف على كل أجهزة الإدارة.
class SmsKindPolicy {
  SmsKindPolicy(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  /// أنواع معطّلة حتى يفعّلها المدير: دخول التلميذ وتأخره عن فوجه أو قسمه. رسالة لكل دخول تستهلك
  /// الشريحة، فلا تبدأ مدرسة قائمة بإرسالها من تحديث.
  static const Set<String> offByDefault = {
    SmsTemplateKeys.attendancePresent,
    SmsTemplateKeys.attendanceLate,
    SmsTemplateKeys.classLate,
  };

  /// الأنواع المعطَّلة الآن.
  Future<Set<String>> disabled() async {
    final rows =
        await (db.select(db.settings)..where(
              (s) =>
                  s.key.isIn(const [
                    SettingKeys.smsDisabledKinds,
                    SettingKeys.smsEnabledKinds,
                  ]) &
                  s.deletedAt.isNull(),
            ))
            .get();
    return _combine(rows);
  }

  /// الأنواع المعطَّلة، وتتحدث عند تغييرها من أي جهاز.
  Stream<Set<String>> watchDisabled() =>
      (db.select(db.settings)..where(
            (s) =>
                s.key.isIn(const [
                  SettingKeys.smsDisabledKinds,
                  SettingKeys.smsEnabledKinds,
                ]) &
                s.deletedAt.isNull(),
          ))
          .watch()
          .map(_combine);

  static Set<String> _combine(List<SettingRow> rows) {
    String? value(String key) =>
        rows.where((r) => r.key == key).firstOrNull?.value;
    final enabled = parse(value(SettingKeys.smsEnabledKinds));
    return {
      ...parse(value(SettingKeys.smsDisabledKinds)),
      ...offByDefault.difference(enabled),
    };
  }

  /// هل تُرسل رسائل النوع [kind]؟
  Future<bool> isEnabled(String kind) async =>
      !(await disabled()).contains(kind);

  /// يفعّل النوع [kind] أو يوقفه.
  Future<void> setEnabled(String kind, {required bool enabled}) async {
    if (offByDefault.contains(kind)) {
      final row =
          await (db.select(db.settings)..where(
                (s) =>
                    s.key.equals(SettingKeys.smsEnabledKinds) &
                    s.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      final current = {...parse(row?.value)};
      if (enabled) {
        current.add(kind);
      } else {
        current.remove(kind);
      }
      await _write(SettingKeys.smsEnabledKinds, current);
      return;
    }
    final row =
        await (db.select(db.settings)..where(
              (s) =>
                  s.key.equals(SettingKeys.smsDisabledKinds) &
                  s.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    final current = {...parse(row?.value)};
    if (enabled) {
      current.remove(kind);
    } else {
      current.add(kind);
    }
    await _write(SettingKeys.smsDisabledKinds, current);
  }

  Future<void> _write(String key, Set<String> kinds) => writer.save(
    db.settings,
    SettingsCompanion.insert(
      key: key,
      value: jsonEncode(kinds.toList()..sort()),
      updatedAt: writer.now(),
      deletedAt: const Value(null),
    ),
    key: {'key': key},
  );

  /// يقرأ القائمة من نص الإعداد؛ التالف أو الفارغ يعني «لا شيء معطَّل».
  static Set<String> parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return {
          for (final item in decoded)
            if (item is String && item.isNotEmpty) item,
        };
      }
    } on FormatException {
      // قائمة تالفة تُعامل كأنها فارغة فلا يُحرم أحد من رسائله بخطأ في التخزين.
    }
    return const {};
  }
}
