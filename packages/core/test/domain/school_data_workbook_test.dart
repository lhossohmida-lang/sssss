import 'dart:io';

import 'package:drift/drift.dart' show Value;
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

  test('رسائل بيانات الدخول: السطر يبقى ونصها لا يُكتب', () async {
    Future<void> message(String id, String kind, String text) => writer.save(
      db.smsQueue,
      SmsQueueCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        phone: '0550123456',
        message: text,
        kind: Value(kind),
      ),
      key: {'id': id},
    );
    await message('m1', SmsTemplateKeys.accountCreated, 'كلمة السر Abc-12345');
    await message('m2', SmsTemplateKeys.passwordReset, 'كلمة السر Xyz-67890');
    await message('m3', 'custom', 'الدراسة يوم السبت');
    final book = Excel.decodeBytes(await service().build());
    final sheet = book.tables[SchoolDataWorkbook.sheetNames['sms_queue']]!;
    expect(sheet.maxRows, 4);
    final text = [
      for (final table in book.tables.values)
        for (final row in table.rows) row.map((c) => '${c?.value}').join('|'),
    ].join('\n');
    expect(text, contains('الدراسة يوم السبت'));
    expect(text, isNot(contains('Abc-12345')));
    expect(text, isNot(contains('Xyz-67890')));
  });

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

  test('نص أطول من خلية Excel (تفصيل فوج كبير) يكمل في أعمدة بجانبه', () {
    final long = List.generate(9000, (i) => 'تلميذ $i').join(';');
    expect(long.length, greaterThan(SchoolDataWorkbook.maxCellLength * 2));
    final book = Excel.decodeBytes(
      SchoolDataWorkbook.buildSync([
        {
          'name': 'teacher_payments',
          'sheet': 'دفع',
          'columns': ['id', 'details', 'note'],
          'rows': [
            ['p1', long, 'أول'],
            ['p2', 'قصير', 'ثانٍ'],
          ],
        },
      ]),
    );
    final rows = [
      for (final row in book.tables['دفع']!.rows)
        [for (final cell in row) cell?.value?.toString() ?? ''],
    ];
    expect(rows.first, ['id', 'details', 'details (2)', 'details (3)', 'note']);
    expect(rows[1].sublist(1, 4).join(), long);
    expect(
      rows[1].every((c) => c.length <= SchoolDataWorkbook.maxCellLength),
      isTrue,
    );
    expect(rows[1].last, 'أول');
    expect(rows[2], ['p2', 'قصير', '', '', 'ثانٍ']);
  });

  test('القطع بين خليتين لا يشطر رمزاً (إيموجي)', () {
    for (var pad = 0; pad < 3; pad++) {
      final long = '${'ا' * (SchoolDataWorkbook.maxCellLength - pad)}😀😀تتمة';
      final book = Excel.decodeBytes(
        SchoolDataWorkbook.buildSync([
          {
            'name': 't',
            'sheet': 'ورقة',
            'columns': ['x'],
            'rows': [
              [long],
            ],
          },
        ]),
      );
      final cells = [
        for (final cell in book.tables['ورقة']!.rows[1])
          cell?.value?.toString() ?? '',
      ];
      expect(cells.join(), long, reason: 'pad $pad');
      expect(
        cells.every((c) => c.length <= SchoolDataWorkbook.maxCellLength),
        isTrue,
      );
    }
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
