/// ميزة من ميزات المدرسة يمكن تفعيلها أو إطفاؤها من الإعدادات.
enum SchoolFeature {
  /// أفواج الدعم (الأفواج الشهرية بدورات الحصص الثماني).
  supportGroups,

  /// أقسام المدرسة الخاصة (برنامج يومي بحصص متعددة).
  privateClasses,
}

/// أي الميزتين مفعّلة الآن.
class FeatureFlags {
  const FeatureFlags({
    required this.supportGroups,
    required this.privateClasses,
  });

  /// الحالة الافتراضية أثناء تحميل الإعدادات: كل شيء ظاهر كي لا تومض التبويبات.
  static const FeatureFlags all = FeatureFlags(
    supportGroups: true,
    privateClasses: true,
  );

  final bool supportGroups;
  final bool privateClasses;

  bool has(SchoolFeature? feature) => switch (feature) {
    null => true,
    SchoolFeature.supportGroups => supportGroups,
    SchoolFeature.privateClasses => privateClasses,
  };

  @override
  bool operator ==(Object other) =>
      other is FeatureFlags &&
      other.supportGroups == supportGroups &&
      other.privateClasses == privateClasses;

  @override
  int get hashCode => Object.hash(supportGroups, privateClasses);
}
