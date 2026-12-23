import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  group('نص الخطأ دون بيانات خاصة', () {
    test('خطأ قاعدة الجهاز يبقي الجملة ونوع الخطأ ويحذف القيم', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final student = StudentsCompanion.insert(
        id: 's1',
        firstName: 'سارة',
        lastName: 'بلقاسم',
        parentPhone: '0550123456',
        qrCode: 'QR-1',
        createdAt: 1,
        updatedAt: 1,
      );
      Object? error;
      try {
        await db.into(db.students).insert(student);
        await db.into(db.students).insert(student);
      } on Object catch (e) {
        error = e;
      }
      expect(
        '$error',
        contains('0550123456'),
        reason: 'الخطأ الخام يحمل القيم',
      );
      final text = withoutPrivateData(error);
      expect(text, contains('UNIQUE constraint failed: students.'));
      expect(text, contains('INSERT INTO "students"'));
      expect(text, isNot(contains('0550123456')));
      expect(text, isNot(contains('سارة')));

      // نص مرّ من هنا ثم أُلحق به مكان الخطأ: لا يُحذف المكان عند المرور الثاني.
      expect(withoutPrivateData('$text\n#0 main'), '$text\n#0 main');

      final wrapped = withoutPrivateData(
        CouldNotRollBackException(error!, StackTrace.empty, 'no transaction'),
      );
      expect(wrapped, contains('no transaction'));
      expect(wrapped, contains('UNIQUE constraint failed'));
      expect(wrapped, isNot(contains('0550123456')));
    });

    test('ردّ الخادم عن قيمة مكررة لا يذكرها', () {
      expect(
        withoutPrivateData(
          'duplicate key, details: Key (phone)=(0550 12 34 56) already exists.',
        ),
        'duplicate key, details: Key (phone)=(…) already exists.',
      );
      expect(
        withoutPrivateData('Failing row contains (s1, سارة, 0550123456, 1).'),
        'Failing row contains (…).',
      );
    });

    test('رقم الهاتف يُحذف بكل صيغه، وبقية الأرقام تبقى', () {
      for (final phone in [
        '0550123456',
        '0550 12 34 56',
        '05.50.12.34.56',
        '+213550123456',
        '00213 550 12 34 56',
        '033861234',
      ]) {
        expect(
          withoutPrivateData('تعذّر الإرسال إلى $phone الآن'),
          'تعذّر الإرسال إلى … الآن',
          reason: phone,
        );
      }
      const kept =
          'code 23505 at 1766448000000, row 550e8400-e29b-41d4-a716-446655440000, 2026-12-23 10:05, 05-01-2026 10:05';
      expect(withoutPrivateData(kept), kept);
    });

    test('كلمات السر ورموز الدخول تُحذف', () {
      for (final secret in [
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl',
        'Bearer abc.def-123',
        'sk-or-v1-0123456789abcdef',
        'sb_secret_0123456789abcdef',
        '{"password":"Abc-12345"}',
        'https://x.test/a?access_token=Abc-12345&b=1',
        'refresh_token: Abc-12345',
        'fcm_token=Abc-12345',
      ]) {
        final text = withoutPrivateData('فشل: $secret');
        expect(text, startsWith('فشل: '));
        expect(text, isNot(contains('Abc-12345')), reason: secret);
        expect(text, isNot(contains('abc.def')), reason: secret);
        expect(text, isNot(contains('0123456789abcdef')), reason: secret);
        expect(text, isNot(contains('eyJ')), reason: secret);
      }
    });

    test('الرسائل العربية العادية تبقى كما هي', () {
      for (final message in [
        'لا يوجد اتصال بالإنترنت',
        'تعذّر تنزيل التحديث (404)',
        'Bad state: لا كتابة في القاعدة قبل تسجيل الدخول',
      ]) {
        expect(withoutPrivateData(message), message);
      }
    });
  });
}
