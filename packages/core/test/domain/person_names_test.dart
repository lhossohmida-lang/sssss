import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  test('المقارنة تتجاهل المسافات والهمزات والتاء المربوطة والألف المقصورة', () {
    expect(
      PersonNames.fold('  أمينة   بن  عيسى '),
      PersonNames.fold('امينه بن عيسي'),
    );
    expect(PersonNames.fold('إِيمان'), PersonNames.fold('آيمان'));
    expect(PersonNames.fold('Samir  ALI'), 'samir ali');
    expect(
      PersonNames.fold('سليمان مهدي'),
      isNot(PersonNames.fold('مهدي سليمان')),
    );
  });
}
