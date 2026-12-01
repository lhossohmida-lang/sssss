import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  late AppDatabase db;
  late SyncWriter writer;
  late UndoService undo;
  late int time;
  late int ids;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    time = 1000;
    ids = 0;
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner', userName: 'المدير'),
      clock: () => time,
      idGenerator: () => 'id-${++ids}',
    );
    undo = UndoService(db, writer);
  });

  tearDown(() => db.close());

  RoomsCompanion room(String id, String name) => RoomsCompanion.insert(
    id: id,
    createdAt: 0,
    updatedAt: 0,
    name: name,
    capacity: const Value(20),
  );

  Future<void> saveRoom(String id, String name) =>
      writer.save(db.rooms, room(id, name), key: {'id': id});

  test('يجمع عدة إضافات من الفعل الواحد ويتراجع عنها معاً', () async {
    await writer.runUndoGroup('إضافة قاعتين', () async {
      await saveRoom('r1', 'القاعة الأولى');
      await saveRoom('r2', 'القاعة الثانية');
    });

    final operation = await undo.watchLatest().first;
    expect(operation?.label, 'إضافة قاعتين');
    expect(operation?.changeCount, 2);

    final result = await undo.undoLatest();
    expect(result.status, UndoWriteStatus.undone);
    expect(
      (await db.select(db.rooms).get()).every((row) => row.deletedAt != null),
      isTrue,
    );
    expect(await undo.watchLatest().first, isNull);
  });

  test(
    'يعيد التعديل إلى قيمته السابقة ويكتب العكس في طابور المزامنة',
    () async {
      await saveRoom('r1', 'القاعة القديمة');
      time = 2000;
      await writer.runUndoGroup('تعديل اسم القاعة', () async {
        await saveRoom('r1', 'القاعة الجديدة');
      });

      final result = await undo.undoLatest();
      expect(result.status, UndoWriteStatus.undone);
      expect((await db.select(db.rooms).getSingle()).name, 'القاعة القديمة');
      final payload = await (db.select(
        db.outbox,
      )..where((row) => row.targetTable.equals('rooms'))).getSingle();
      expect((jsonDecode(payload.payload) as Map)['name'], 'القاعة القديمة');
      expect(
        (await (db.select(db.auditLog)
                  ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
                  ..limit(1))
                .getSingle())
            .action,
        'undo',
      );
    },
  );

  test('يتراجع عن الحذف الناعم بإحياء السجل', () async {
    await saveRoom('r1', 'قاعة');
    time = 3000;
    await writer.softDelete(db.rooms, key: const {'id': 'r1'});

    final result = await undo.undoLatest();
    expect(result.status, UndoWriteStatus.undone);
    expect((await db.select(db.rooms).getSingle()).deletedAt, isNull);
  });

  test('يحذف إعداداً جديداً حذفاً ناعماً يصل إلى الخادم', () async {
    await writer.save(
      db.settings,
      SettingsCompanion.insert(key: 'undo-test', value: 'قيمة', updatedAt: 0),
      key: const {'key': 'undo-test'},
    );

    final result = await undo.undoLatest();
    expect(result.status, UndoWriteStatus.undone);
    expect((await db.select(db.settings).getSingle()).deletedAt, isNotNull);
    final pending = await (db.select(
      db.outbox,
    )..where((row) => row.targetTable.equals('settings'))).getSingle();
    expect((jsonDecode(pending.payload) as Map)['deleted_at'], isNotNull);
  });

  test('يرفض التراجع إذا تغيّر السجل ولا يطمس التعديل الجديد', () async {
    await saveRoom('r1', 'قبل');
    await db.customUpdate(
      'UPDATE rooms SET name = ? WHERE id = ?',
      variables: const [Variable<String>('تعديل أحدث'), Variable<String>('r1')],
      updates: {db.rooms},
    );

    final result = await undo.undoLatest();
    expect(result.status, UndoWriteStatus.conflict);
    expect((await db.select(db.rooms).getSingle()).name, 'تعديل أحدث');
    expect(await undo.watchLatest().first, isNull);
  });

  test('يرفض التراجع إذا تغيّر ختم التعديل منذ العملية', () async {
    await saveRoom('r1', 'قاعة');
    await db.customUpdate(
      'UPDATE rooms SET updated_at = ? WHERE id = ?',
      variables: const [Variable<int>(5000), Variable<String>('r1')],
      updates: {db.rooms},
    );

    final result = await undo.undoLatest();
    expect(result.status, UndoWriteStatus.conflict);
    expect((await db.select(db.rooms).getSingle()).name, 'قاعة');
  });
}
