/// نوع دراسة يمكن تفعيله أو إخفاؤه من الإعدادات.
enum SchoolFeature {
  /// أفواج الدعم (الدروس الخصوصية بالمادة والدورة).
  supportGroups,

  /// أقسام المدرسة الخاصة (سنة دراسية وأقسام وبرنامج أسبوعي).
  privateClasses,
}

/// ما المفعّل في هذه المدرسة من أنواع الدراسة. تُقرأ من الإعدادات ([SchoolSettings.features]).
class FeatureFlags {
  const FeatureFlags({
    required this.supportGroups,
    required this.privateClasses,
  });

  /// كل شيء ظاهر: أثناء تحميل الإعدادات (لا تومض التبويبات) وفي الاختبارات.
  static const FeatureFlags all = FeatureFlags(
    supportGroups: true,
    privateClasses: true,
  );

  /// مدرسة لم تغيّر شيئاً: أفواج الدعم وحدها.
  static const FeatureFlags supportOnly = FeatureFlags(
    supportGroups: true,
    privateClasses: false,
  );

  final bool supportGroups;
  final bool privateClasses;

  /// هل [feature] مفعّلة؟ `null` (صفحة لا ترتبط بنوع) مفعّلة دائماً.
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

  @override
  String toString() =>
      'FeatureFlags(supportGroups: $supportGroups, privateClasses: $privateClasses)';
}
