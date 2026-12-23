import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

/// استعلام القراءة على اتصال ثانٍ مستقل: يُقطع حين تنتهي مهلته، ولا يوقف كتابة التطبيق، ولا يكتب.
void main() {
  late Directory directory;
  late File file;
  late AppDatabase db;

  Future<void> addStudents(int from, int to) => db.batch((batch) {
    batch.insertAll(db.students, [
      for (var i = from; i < to; i++)
        StudentsCompanion.insert(
          id: 's$i',
          createdAt: 1,
          updatedAt: 1,
          firstName: 'تلميذ $i',
          lastName: 'ل',
          parentPhone: '0550000000',
          qrCode: 'Q$i',
        ),
    ]);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('read_only_query');
    file = File('${directory.path}/school.sqlite');
    db = openAppDatabase(file);
    await addStudents(0, 2000);
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  /// ضرب متقاطع من 8 مليارات صف: دقائق طويلة لو تُرك.
  const heavy = 'SELECT COUNT(*) AS n FROM students a, students b, students c';

  test(
    'استعلام ثقيل ينتهي بمهلة عربية، والكتابة في أثنائه لا تنتظره',
    () async {
      final total = Stopwatch()..start();
      final query = runReadOnlyQuery(
        file,
        heavy,
        maxRows: 10,
        timeout: const Duration(milliseconds: 1500),
      );
      final outcome = expectLater(
        query,
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            contains('استغرق الاستعلام'),
          ),
        ),
      );
      // الاستعلام جارٍ الآن على اتصاله.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final write = Stopwatch()..start();
      await addStudents(2000, 2001);
      final after = await db
          .customSelect('SELECT COUNT(*) AS n FROM students')
          .getSingle();
      write.stop();
      expect(after.read<int>('n'), 2001);
      expect(write.elapsedMilliseconds, lessThan(1000));
      expect(
        total.elapsedMilliseconds,
        lessThan(1500),
        reason: 'انتهت الكتابة والاستعلام ما زال يعمل',
      );

      await outcome;
      expect(total.elapsed, lessThan(const Duration(seconds: 5)));

      // توقف فعلاً: قارئ باقٍ على القاعدة يمنع إفراغ سجل WAL، فيعود busy بغير صفر.
      final checkpoint = await db
          .customSelect('PRAGMA wal_checkpoint(TRUNCATE)')
          .getSingle();
      expect(checkpoint.read<int>('busy'), 0);
    },
  );

  test('عدة استعلامات ثقيلة معاً تُقطع كلها، وما بعدها يعمل', () async {
    await Future.wait([
      for (var i = 0; i < 3; i++)
        expectLater(
          runReadOnlyQuery(
            file,
            heavy,
            maxRows: 1,
            timeout: Duration(milliseconds: 100 + i),
          ),
          throwsA(isA<TimeoutException>()),
        ),
    ]);
    final rows = await runReadOnlyQuery(
      file,
      'SELECT COUNT(*) AS n FROM students',
      maxRows: 1,
    );
    expect(rows, [
      {'n': 2000},
    ]);
  });

  test('مهلة صفر تنتهي بالخطأ نفسه', () async {
    await expectLater(
      runReadOnlyQuery(file, heavy, maxRows: 1, timeout: Duration.zero),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('لا كتابة عبر هذا الاتصال', () async {
    for (final sql in [
      'DELETE FROM students',
      "UPDATE students SET first_name = 'x'",
      'DROP TABLE students',
      'CREATE TABLE extra (a)',
      'CREATE TEMP TABLE extra (a)',
    ]) {
      await expectLater(
        runReadOnlyQuery(file, sql, maxRows: 10),
        throwsA(isA<ReadOnlyQueryException>()),
        reason: sql,
      );
    }
    final count = await db
        .customSelect('SELECT COUNT(*) AS n FROM students')
        .getSingle();
    expect(count.read<int>('n'), 2000);
  });

  test('جملة واحدة في كل مرة', () async {
    await expectLater(
      runReadOnlyQuery(file, 'SELECT 1; SELECT 2', maxRows: 10),
      throwsA(isA<ReadOnlyQueryException>()),
    );
  });

  test('عدد الصفوف لا يتجاوز maxRows، والقيم بأنواعها', () async {
    final rows = await runReadOnlyQuery(
      file,
      'SELECT id, created_at, 1.5 AS real_value, photo_url FROM students '
      'ORDER BY created_at, id',
      maxRows: 7,
    );
    expect(rows, hasLength(7));
    expect(rows.first, {
      'id': 's0',
      'created_at': 1,
      'real_value': 1.5,
      'photo_url': null,
    });
    expect(
      await runReadOnlyQuery(file, 'SELECT id FROM students', maxRows: 0),
      isEmpty,
    );
  });

  test('خطأ SQL يعود برسالته', () async {
    await expectLater(
      runReadOnlyQuery(file, 'SELECT no_such_column FROM students', maxRows: 1),
      throwsA(
        isA<ReadOnlyQueryException>().having(
          (e) => e.message,
          'message',
          contains('no_such_column'),
        ),
      ),
    );
  });

  test('ملف غير موجود: خطأ، ولا يُنشأ', () async {
    final missing = File('${directory.path}/missing.sqlite');
    await expectLater(
      runReadOnlyQuery(missing, 'SELECT 1', maxRows: 1),
      throwsA(isA<ReadOnlyQueryException>()),
    );
    expect(missing.existsSync(), isFalse);
  });
}
