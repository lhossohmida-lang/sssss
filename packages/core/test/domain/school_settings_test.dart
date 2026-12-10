import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  group('أنواع الدراسة', () {
    test('مدرسة قديمة بلا مفاتيح: أفواج دعم فقط ولم يُسأل أحد', () {
      final s = SchoolSettings.fromMap(const {});
      expect(s.supportGroupsEnabled, isTrue);
      expect(s.privateClassesEnabled, isFalse);
      expect(s.featuresChosen, isFalse);
      expect(s.classFeeGraceDays, 7);
      expect(
        s.features,
        const FeatureFlags(supportGroups: true, privateClasses: false),
      );
      expect(s.validate(), isEmpty);
    });

    test('ذهاب وإياب عبر toMap/fromMap', () {
      const s = SchoolSettings(
        supportGroupsEnabled: false,
        privateClassesEnabled: true,
        featuresChosen: true,
        classFeeGraceDays: 14,
      );
      final back = SchoolSettings.fromMap(s.toMap());
      expect(back.supportGroupsEnabled, isFalse);
      expect(back.privateClassesEnabled, isTrue);
      expect(back.featuresChosen, isTrue);
      expect(back.classFeeGraceDays, 14);
      expect(back, s);
    });

    test('إطفاء الاثنين مرفوض، والمهلة بين 0 و60', () {
      final both = const SchoolSettings().copyWith(
        supportGroupsEnabled: false,
        privateClassesEnabled: false,
      );
      expect(
        both.validate()[SettingKeys.featureSupportGroups],
        'فعّل أفواج الدعم أو أقسام المدرسة الخاصة على الأقل',
      );
      expect(
        const SchoolSettings(classFeeGraceDays: 61).validate(),
        contains(SettingKeys.classFeeGraceDays),
      );
      expect(const SchoolSettings(classFeeGraceDays: 0).validate(), isEmpty);
    });

    test('FeatureFlags: null يعني ظاهراً دائماً', () {
      const flags = FeatureFlags(supportGroups: false, privateClasses: true);
      expect(flags.has(null), isTrue);
      expect(flags.has(SchoolFeature.supportGroups), isFalse);
      expect(flags.has(SchoolFeature.privateClasses), isTrue);
      expect(FeatureFlags.all.has(SchoolFeature.supportGroups), isTrue);
    });
  });
}
