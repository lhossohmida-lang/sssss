import '../i18n/app_language.dart';

/// ميزة يشغّلها المطوّر أو يوقفها لمدرسة بعينها من واجهته، دون إصدار نسخة خاصة بها.
///
/// النسخة واحدة لكل المدارس؛ الدليل يحفظ لكل مدرسة ما خالف القيمة الافتراضية فقط، ويعيده مع ترخيصها
/// (`school_license`). ميزة جديدة تُضاف هنا وتُربط بمكانها في التطبيق، ولا تحتاج ترحيلاً في الدليل.
class SchoolFeatureKey {
  const SchoolFeatureKey({
    required this.id,
    required this.arabicLabel,
    required this.arabicDescription,
    this.defaultOn = true,
  });

  /// الاسم في الدليل: حروف لاتينية صغيرة وأرقام و_ (يبدأ بحرف، حتى 40).
  final String id;

  /// الاسم والوصف بالعربية (مفتاح الترجمة).
  final String arabicLabel;
  final String arabicDescription;

  /// قيمتها لمدرسة لم يغيّرها المطوّر لها.
  final bool defaultOn;

  String get label => tr(arabicLabel);
  String get description => tr(arabicDescription);

  /// صيغة الأسماء التي يقبلها الدليل.
  static final RegExp validId = RegExp(r'^[a-z][a-z0-9_]{0,39}$');
}

/// كل مفاتيح الميزات المعروفة لهذه النسخة.
abstract final class SchoolFeatureKeys {
  /// المساعد الذكي (زرّه في أعلى كل شاشة).
  static const SchoolFeatureKey assistant = SchoolFeatureKey(
    id: 'assistant',
    arabicLabel: 'المساعد الذكي',
    arabicDescription: 'زر المساعد في أعلى الشاشات في التطبيقات الثلاثة',
  );

  /// إدخال تلاميذ فوج وحضورهم من صورة ورقة الحضور الورقية.
  static const SchoolFeatureKey sheetImport = SchoolFeatureKey(
    id: 'sheet_import',
    arabicLabel: 'الإدخال من صورة ورقة الحضور',
    arabicDescription: 'زر إدخال تلاميذ فوج فارغ وحضورهم من صورة الورقة',
  );

  /// المساعدة من بعيد: المطوّر يرى شاشة التطبيق عند صاحب المدرسة ويضغط فيها بعد قبوله. الدليل يفحص المفتاح نفسه.
  static const SchoolFeatureKey remoteHelp = SchoolFeatureKey(
    id: 'remote_help',
    arabicLabel: 'المساعدة من بعيد',
    arabicDescription: 'زر «مساعدة من المطوّر» عند صاحب المدرسة، فترى تطبيقه وتتحكم فيه بعد قبوله',
    defaultOn: false,
  );

  static const List<SchoolFeatureKey> all = [
    assistant,
    sheetImport,
    remoteHelp,
  ];

  static SchoolFeatureKey? byId(String id) {
    for (final key in all) {
      if (key.id == id) return key;
    }
    return null;
  }
}

/// ما غيّره المطوّر لمدرسة من مفاتيح الميزات. مفتاح غائب يأخذ قيمته الافتراضية.
class SchoolFeatureSwitches {
  const SchoolFeatureSwitches([this.overrides = const {}]);

  /// لا استثناء: كل ميزة على قيمتها الافتراضية (مدرسة غير مسجّلة، أو جهاز لم يقرأ الدليل بعد).
  static const SchoolFeatureSwitches none = SchoolFeatureSwitches();

  /// يقرأ كائن `features` من الدليل أو من المحفوظ، ويترك ما ليس اسماً صالحاً بقيمة منطقية.
  static SchoolFeatureSwitches parse(Object? json) {
    if (json is! Map) return none;
    final overrides = <String, bool>{
      for (final entry in json.entries)
        if (entry.key is String &&
            SchoolFeatureKey.validId.hasMatch(entry.key as String) &&
            entry.value is bool)
          entry.key as String: entry.value as bool,
    };
    return overrides.isEmpty ? none : SchoolFeatureSwitches(overrides);
  }

  final Map<String, bool> overrides;

  /// هل [key] مشغّلة لهذه المدرسة؟
  bool isOn(SchoolFeatureKey key) => overrides[key.id] ?? key.defaultOn;

  /// هل غيّرها المطوّر عن قيمتها الافتراضية؟
  bool isOverridden(SchoolFeatureKey key) => overrides.containsKey(key.id);

  Map<String, bool> toJson() => Map.of(overrides);

  @override
  bool operator ==(Object other) {
    if (other is! SchoolFeatureSwitches ||
        other.overrides.length != overrides.length) {
      return false;
    }
    for (final entry in overrides.entries) {
      if (other.overrides[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    overrides.entries.map((e) => Object.hash(e.key, e.value)),
  );

  @override
  String toString() => 'SchoolFeatureSwitches($overrides)';
}
