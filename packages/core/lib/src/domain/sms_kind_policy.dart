import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'phone.dart';
import 'setting_keys.dart';

/// أنواع رسائل SMS التي أوقفها المدير.
///
/// لكل نوع من الرسائل (وصل الدفع، غياب التلميذ، تذكير المستحقات...) مفتاح قالبه. المدير يوقف نوعاً
/// فلا تُوضع رسائله في الطابور ولا تُرسل (ما كان منها منتظراً وقت الإيقاف يُلغى عند أول إرسال). القائمة
/// في جدول `settings` المتزامن، فيسري الإيقاف على كل أجهزة الإدارة.
class SmsKindPolicy {
  SmsKindPolicy(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  SimpleSelectStatement<$SettingsTable, SettingRow> _setting() =>
      db.select(db.settings)..where(
        (s) =>
            s.key.equals(SettingKeys.smsDisabledKinds) & s.deletedAt.isNull(),
      );

  /// الأنواع المعطَّلة الآن.
  Future<Set<String>> disabled() async =>
      parse((await _setting().getSingleOrNull())?.value);

  /// الأنواع المعطَّلة، وتتحدث عند تغييرها من أي جهاز.
  Stream<Set<String>> watchDisabled() =>
      _setting().watchSingleOrNull().map((row) => parse(row?.value));

  /// هل تُرسل رسائل النوع [kind]؟
  Future<bool> isEnabled(String kind) async =>
      !(await disabled()).contains(kind);

  /// يفعّل النوع [kind] أو يوقفه.
  Future<void> setEnabled(String kind, {required bool enabled}) async {
    final current = {...await disabled()};
    if (enabled) {
      current.remove(kind);
    } else {
      current.add(kind);
    }
    await writer.save(
      db.settings,
      SettingsCompanion.insert(
        key: SettingKeys.smsDisabledKinds,
        value: jsonEncode(current.toList()..sort()),
        updatedAt: writer.now(),
        deletedAt: const Value(null),
      ),
      key: {'key': SettingKeys.smsDisabledKinds},
    );
  }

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

/// أرقام طلب أصحابها ألا تصلهم رسائل SMS من المدرسة.
///
/// صف لكل رقم في `sms_templates` بنص «1»، أو فارغ إن عاد فقبل: الجدول لطاقم المدرسة وحده، و`settings` يقرؤه كل
/// حساب ومنه الأولياء. بيانات الدخول تصله مع ذلك، لأنه يطلبها.
class SmsOptOuts {
  SmsOptOuts(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String _prefix = 'opt_out:';

  SimpleSelectStatement<$SmsTemplatesTable, SmsTemplateRow> _rows() =>
      db.select(db.smsTemplates)
        ..where((t) => t.key.like('$_prefix%') & t.body.equals('1'));

  static Set<String> _phones(List<SmsTemplateRow> rows) => {
    for (final row in rows) row.key.substring(_prefix.length),
  };

  /// الأرقام بالصيغة الدولية، كما في الطابور.
  Future<Set<String>> phones() async => _phones(await _rows().get());

  Stream<Set<String>> watch() => _rows().watch().map(_phones);

  Future<void> set(String phone, {required bool optedOut}) async {
    final key = '$_prefix${PhoneNumbers.toInternational(phone)}';
    await writer.save(
      db.smsTemplates,
      SmsTemplatesCompanion.insert(
        key: key,
        body: optedOut ? '1' : '',
        updatedAt: writer.now(),
      ),
      key: {'key': key},
    );
  }
}
