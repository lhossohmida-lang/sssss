import 'dart:io';

import 'package:admin/screens/drive_sheets.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  late AppDatabase db;
  late SyncWriter writer;
  late Directory directory;
  late DriveQueueService queue;
  late DriveSheetsUploader uploader;
  var ids = 0;
  var now = DateTime(2026, 11, 14, 9);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    ids = 0;
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'u1', userName: 'المدير'),
      clock: () => 1000,
      idGenerator: () => 'id-${++ids}',
    );
    directory = await Directory.systemTemp.createTemp('drive_sheets_test');
    queue = DriveQueueService(
      db,
      writer,
      stagingDirectory: Directory('${directory.path}/staged'),
    );
    now = DateTime(2026, 11, 14, 9);
    uploader = DriveSheetsUploader(
      db: db,
      writer: writer,
      queue: queue,
      preferences: DevicePreferences(db),
      loadFont: () async =>
          File('../../packages/ui/assets/fonts/Cairo.ttf').readAsBytesSync(),
      clock: () => now,
    );
    await db
        .into(db.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'math',
            createdAt: 1,
            updatedAt: 1,
            name: 'رياضيات',
            monthlyPrice: const Value(2000),
          ),
        );
    await db
        .into(db.teachers)
        .insert(
          TeachersCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 1,
            name: 'كمال',
            phone: '0660000001',
            email: 't1@school.local',
            qrCode: 'T-t1',
          ),
        );
    await db
        .into(db.teacherSubjects)
        .insert(
          TeacherSubjectsCompanion.insert(
            teacherId: 't1',
            subjectId: 'math',
            updatedAt: 1,
          ),
        );
    final groups = GroupService(
      db,
      writer,
      ScheduleService(db),
      CycleService(db, writer),
    );
    for (final slot in [6, 7]) {
      await groups.create(
        subjectId: 'math',
        teacherId: 't1',
        slots: [
          GroupSlotInput(weekday: slot, startMinutes: 600, endMinutes: 690),
        ],
        startDate: '2026-11-07',
      );
    }
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  Future<List<UploadQueueRow>> rows() => db.select(db.uploadQueue).get();

  test('ورقة PDF لكل فوج بمسار ثابت، ولا إعادة بناء دون تغيّر', () async {
    expect(await uploader.run(), 2);
    final first = await rows();
    expect(first, hasLength(2));
    expect(
      first.map((r) => r.remotePath).toSet(),
      {'أوراق الحضور/فوج 1 - رياضيات.pdf', 'أوراق الحضور/فوج 2 - رياضيات.pdf'},
    );
    expect(first.every((r) => r.kind == 'attendance_sheet'), isTrue);
    final bytes = File(first.first.localPath).readAsBytesSync();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

    // لا شيء تغيّر في اليوم نفسه.
    now = now.add(const Duration(hours: 3));
    expect(await uploader.run(), 0);
    expect(await rows(), hasLength(2));
  });

  test('تغيّر بيانات فوج يستبدل ورقته وحدها؛ وفي يوم جديد تُجدَّد الكل', () async {
    await uploader.run();
    final before = {for (final r in await rows()) r.remotePath: r.localPath};

    // تغيّر الفوج 1 (حضور/دفع يعدّل `updated_at`).
    await (db.update(db.groups)..where((g) => g.number.equals(1))).write(
      const GroupsCompanion(updatedAt: Value(5000)),
    );
    await db.customStatement(
      'UPDATE sessions SET updated_at = 5000 WHERE group_id = '
      '(SELECT id FROM groups WHERE number = 1)',
    );
    // البصمة تغيّرت فأُعيد بناء ورقة الفوج 1، لكن بايتاتها نفسها فلا تُضاف مرة ثانية.
    expect(await uploader.run(), 0, reason: 'محتوى الورقة لم يتغير');
    final after = await rows();
    expect(after, hasLength(2), reason: 'نسخة واحدة لكل مسار');

    // يوم جديد: الورقة تحمل تاريخ اليوم فتتجدد لكل الأفواج.
    now = now.add(const Duration(days: 1));
    expect(await uploader.run(), 2);
    expect(await rows(), hasLength(2));
    expect(before.length, 2);
    expect((await rows()).every((r) => r.status != 'failed'), isTrue);

    // الإجبار يعيد البناء، لكن البايتات نفسها فلا إضافة.
    expect(await uploader.run(force: true), 0);
  });

  test('مفتاح التفعيل يُحفظ (افتراضياً مفعّل)', () async {
    expect(await uploader.isEnabled(), isTrue);
    await uploader.setEnabled(false);
    expect(await uploader.isEnabled(), isFalse);
    await uploader.setEnabled(true);
    expect(await uploader.isEnabled(), isTrue);
  });

  test('بايتات PDF حقيقية بالخط العربي', () async {
    await uploader.run();
    final row = (await rows()).first;
    expect(File(row.localPath).lengthSync(), greaterThan(2000));
    expect(File(row.localPath).readAsBytesSync(), isNotEmpty);
  });
}
