import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late Directory directory;
  late DriveQueueService queue;

  setUp(() async {
    env = TestEnv();
    directory = await Directory.systemTemp.createTemp('drive_queue_test');
    queue = DriveQueueService(
      env.db,
      env.writer,
      stagingDirectory: Directory('${directory.path}/staged'),
      clock: () => DateTime(2026, 11, 14, 9).millisecondsSinceEpoch,
    );
  });

  tearDown(() async {
    await env.close();
    await directory.delete(recursive: true);
  });

  test('ينسخ الملف إلى تخزين دائم ويمنع تكراره محلياً', () async {
    final source = File('${directory.path}/attendance.xlsx')
      ..writeAsBytesSync([8, 9, 10]);

    expect(
      await queue.enqueueFile(
        sourcePath: source.path,
        fileName: 'كشف الحضور.xlsx',
        kind: DriveUploadKind.attendanceExcel,
      ),
      isTrue,
    );
    expect(
      await queue.enqueueFile(
        sourcePath: source.path,
        fileName: 'كشف الحضور.xlsx',
        kind: DriveUploadKind.attendanceExcel,
      ),
      isFalse,
    );
    final secondMonth = DriveQueueService(
      env.db,
      env.writer,
      stagingDirectory: Directory('${directory.path}/staged'),
      clock: () => DateTime(2027, 3, 1).millisecondsSinceEpoch,
    );
    expect(
      await secondMonth.enqueueFile(
        sourcePath: source.path,
        fileName: 'كشف الحضور.xlsx',
        kind: DriveUploadKind.attendanceExcel,
      ),
      isFalse,
      reason: 'نفس الملف لا يأخذ مساراً جديداً عند رفعه في شهر آخر',
    );

    final rows = await env.db.select(env.db.uploadQueue).get();
    expect(rows, hasLength(1));
    expect(rows.single.bucket, 'drive');
    expect(rows.single.kind, 'attendance_excel');
    expect(rows.single.remotePath, 'Excel/الحضور/كشف الحضور.xlsx');
    expect(rows.single.localPath, isNot(source.path));
    expect(File(rows.single.localPath).readAsBytesSync(), [8, 9, 10]);
    expect(source.existsSync(), isTrue);
    expect(
      await queue.hasQueuedRemotePath('Excel/الحضور/كشف الحضور.xlsx'),
      isTrue,
    );
    expect(await queue.hasQueuedRemotePath('مسار غير موجود'), isFalse);
  });

  test('اسم الملف لا يستطيع الخروج من مجلد Drive المحدد', () async {
    final source = File('${directory.path}/source.bin')..writeAsStringSync('x');

    await queue.enqueueFile(
      sourcePath: source.path,
      fileName: '../bad?.xlsx',
      kind: DriveUploadKind.file,
    );

    final row = await env.db.select(env.db.uploadQueue).getSingle();
    expect(row.remotePath, 'ملفات/bad_.xlsx');
    expect(row.remotePath, isNot(contains('..')));
  });

  test('إعادة المحاولة محصورة بعناصر Drive', () async {
    final drive = File('${directory.path}/drive.bin')..writeAsStringSync('d');
    final photo = File('${directory.path}/photo.bin')..writeAsStringSync('p');
    for (final item in [
      (bucket: 'drive', path: drive.path, key: 'drive'),
      (bucket: 'photos', path: photo.path, key: 'photo'),
    ]) {
      await env.db
          .into(env.db.uploadQueue)
          .insert(
            UploadQueueCompanion.insert(
              id: item.key,
              kind: 'test',
              bucket: Value(item.bucket),
              localPath: item.path,
              remotePath: '${item.key}.bin',
              dedupeKey: item.key,
              status: const Value(UploadWorker.statusFailed),
              attempts: const Value(3),
              lastError: const Value('تعذّر الرفع'),
              nextAttemptAt: const Value(100),
              createdAt: 1,
            ),
          );
    }

    expect(await queue.retryFailed(), 1);
    final rows = await env.db.select(env.db.uploadQueue).get();
    final driveRow = rows.singleWhere((row) => row.bucket == 'drive');
    final photoRow = rows.singleWhere((row) => row.bucket == 'photos');
    expect(driveRow.status, UploadWorker.statusPending);
    expect(driveRow.attempts, 0);
    expect(photoRow.status, UploadWorker.statusFailed);
    expect(photoRow.attempts, 3);
  });

  test(
    'ينظف الملف المحلي بعد الرفع ويحذف صف النسخة عند انتهاء الاحتفاظ',
    () async {
      final source = File('${directory.path}/school_admin_2026-11-14.sqlite')
        ..writeAsStringSync('backup');
      const remotePath = 'النسخ الاحتياطية/school_admin_2026-11-14.sqlite';
      await queue.enqueueFile(
        sourcePath: source.path,
        fileName: 'school_admin_2026-11-14.sqlite',
        kind: DriveUploadKind.backup,
      );
      final row = await env.db.select(env.db.uploadQueue).getSingle();
      await (env.db.update(env.db.uploadQueue)
            ..where((u) => u.id.equals(row.id)))
          .write(const UploadQueueCompanion(status: Value('done')));

      await queue.cleanupUploadedBackupFiles();
      expect(File(row.localPath).existsSync(), isFalse);
      expect(await queue.hasQueuedRemotePath(remotePath), isTrue);

      await queue.discardUploadedBackup(remotePath);
      expect(await env.db.select(env.db.uploadQueue).get(), isEmpty);
    },
  );

  test(
    'enqueueBytes: المحتوى نفسه لا يتكرر، والمحتوى الجديد بالمسار نفسه يُضاف',
    () async {
      Future<bool> add(List<int> bytes) => queue.enqueueBytes(
        bytes: Uint8List.fromList(bytes),
        fileName: 'فوج 1 - رياضيات.pdf',
        kind: DriveUploadKind.attendanceSheets,
      );
      expect(await add([1, 2, 3]), isTrue);
      expect(await add([1, 2, 3]), isFalse);
      expect(await add([1, 2, 4]), isTrue);
      final rows = await env.db.select(env.db.uploadQueue).get();
      expect(rows, hasLength(2));
      expect(rows.map((r) => r.remotePath).toSet(), {
        'أوراق الحضور/فوج 1 - رياضيات.pdf',
      });
      expect(rows.map((r) => r.kind).toSet(), {'attendance_sheet'});
      for (final row in rows) {
        expect(File(row.localPath).readAsBytesSync(), isNotEmpty);
      }
      // لا تبقى ملفات مؤقتة.
      expect(
        Directory('${directory.path}/staged')
            .listSync()
            .where((f) => f.path.endsWith('.part')),
        isEmpty,
      );
    },
  );

  test(
    'cleanupUploadedSheetFiles: يُبقي أحدث صف لكل ورقة ويحذف ملفات ما رُفع',
    () async {
      var now = DateTime(2026, 12, 1).millisecondsSinceEpoch;
      final sheets = DriveQueueService(
        env.db,
        env.writer,
        stagingDirectory: Directory('${directory.path}/staged'),
        clock: () => now,
      );
      Future<void> add(String name, List<int> bytes) async {
        now += 1000;
        await sheets.enqueueBytes(
          bytes: Uint8List.fromList(bytes),
          fileName: name,
          kind: DriveUploadKind.attendanceSheets,
        );
      }

      await add('فوج 1.pdf', [1]);
      await add('فوج 1.pdf', [2]);
      await add('فوج 2.pdf', [3]);
      await add('فوج 1.pdf', [4]);
      // الأخيرة لم تُرفع بعد.
      final pendingPath = (await (env.db.select(
        env.db.uploadQueue,
      )..where((u) => u.createdAt.equals(now))).getSingle()).localPath;
      await (env.db.update(
        env.db.uploadQueue,
      )..where((u) => u.createdAt.isSmallerThanValue(now))).write(
        const UploadQueueCompanion(status: Value(UploadWorker.statusDone)),
      );

      await sheets.cleanupUploadedSheetFiles();

      final rows = await (env.db.select(
        env.db.uploadQueue,
      )..orderBy([(u) => OrderingTerm(expression: u.createdAt)])).get();
      // فوج 1: المنتظر وحده (يستبدل ما رُفع قبله)؛ فوج 2: صفه المرفوع بلا ملف.
      expect(rows, hasLength(2));
      expect(
        [for (final r in rows) (r.remotePath, r.status)],
        [
          ('أوراق الحضور/فوج 2.pdf', UploadWorker.statusDone),
          ('أوراق الحضور/فوج 1.pdf', UploadWorker.statusPending),
        ],
      );
      expect(File(rows.first.localPath).existsSync(), isFalse);
      expect(Directory('${directory.path}/staged').listSync(), hasLength(1));
      expect(File(pendingPath).existsSync(), isTrue);
    },
  );
}
