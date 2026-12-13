import 'dart:io';

import 'package:drift/native.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:school_core/school_core.dart';

void main() {
  late AppDatabase db;
  late SyncWriter writer;
  late DevicePreferences preferences;
  late Directory temp;
  var now = DateTime(2026, 12, 13, 9);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner', userName: 'المدير'),
    );
    preferences = DevicePreferences(db);
    temp = await Directory.systemTemp.createTemp('data-xlsx');
    now = DateTime(2026, 12, 13, 9);
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  SchoolDataWorkbook service({int keep = 30}) => SchoolDataWorkbook(
    db: db,
    preferences: preferences,
    clock: () => now,
    keep: keep,
  );

  test('نسخة اليوم: ورقة لكل جدول بصفوفه، ولا جداول داخلية', () async {
    await writer.save(
      db.rooms,
      RoomsCompanion.insert(
        id: 'r1',
        createdAt: 0,
        updatedAt: 0,
        name: 'القاعة 1',
      ),
      key: {'id': 'r1'},
    );
    final file = await service().runDaily(temp.path);
    expect(file, isNotNull);
    expect(p.basename(file!.path), 'بيانات-2026-12-13.xlsx');
    final book = Excel.decodeBytes(await file.readAsBytes());

    expect(book.tables.keys, contains('التلاميذ'));
    expect(book.tables.keys, isNot(contains('outbox')));
    final rooms = book.tables[SchoolDataWorkbook.sheetNames['rooms']]!;
    expect(rooms.maxRows, 2);
    expect(rooms.rows[1].map((c) => c?.value.toString()), contains('القاعة 1'));
  });

  test('مرة واحدة في اليوم، وتُحذف النسخ الأقدم من المدة', () async {
    final s = service(keep: 2);
    expect(await s.runDaily(temp.path), isNotNull);
    expect(await s.runDaily(temp.path), isNull);
    now = DateTime(2026, 12, 14, 9);
    expect(await s.runDaily(temp.path), isNotNull);
    now = DateTime(2026, 12, 15, 9);
    expect(await s.runDaily(temp.path), isNotNull);
    final names = Directory(
      p.join(temp.path, SchoolDataWorkbook.subfolder),
    ).listSync().map((f) => p.basename(f.path)).toList()..sort();
    expect(names, ['بيانات-2026-12-14.xlsx', 'بيانات-2026-12-15.xlsx']);
  });

  test(
    'المجلدان يُضبطان وحدهما في المستندات ولا يُغيَّر ما اختاره المدير',
    () async {
      await preferences.write(
        AttendanceArchiveService.folderKey,
        '/custom/pdf',
      );
      await AutoBackupFolders.ensure(
        preferences,
        documents: () async => temp.path,
        clock: () => now,
      );
      expect(
        await preferences.read(AttendanceArchiveService.folderKey),
        '/custom/pdf',
      );
      final excel = await preferences.read(AttendanceWorkbookService.folderKey);
      expect(excel, p.join(temp.path, AutoBackupFolders.rootName, 'Excel'));
      expect(Directory(excel!).existsSync(), isTrue);
    },
  );
}
