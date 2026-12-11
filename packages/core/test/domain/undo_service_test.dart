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

  test('آخر عملية وعدد تغييراتها لا يتأثران بطول سجل التراجع', () async {
    // عمليات قديمة كثيرة، ثم عملية من ثلاث تغييرات، ثم عملية لمستخدم آخر.
    for (var i = 0; i < 50; i++) {
      time = 1000 + i;
      await saveRoom('old-$i', 'قاعة $i');
    }
    time = 5000;
    await writer.runUndoGroup('ثلاث قاعات', () async {
      await saveRoom('n1', 'أ');
      await saveRoom('n2', 'ب');
      await saveRoom('n3', 'ج');
    });
    final other = SyncWriter(
      db,
      actor: () => const Actor(userId: 'worker', userName: 'عامل'),
      clock: () => 9000,
      idGenerator: () => 'w-${++ids}',
    );
    await other.save(db.rooms, room('w1', 'قاعة العامل'), key: {'id': 'w1'});

    final latest = await undo.watchLatest().first;
    expect(latest?.label, 'ثلاث قاعات');
    expect(latest?.changeCount, 3);
    expect(latest?.createdAt, greaterThanOrEqualTo(5000));

    expect((await undo.undoLatest()).status, UndoWriteStatus.undone);
    final previous = await undo.watchLatest().first;
    expect(previous?.label, 'إضافة rooms');
    expect(previous?.changeCount, 1);
  });

  test('يتحدث زر التراجع مع كل حفظ جديد', () async {
    final seen = <String?>[];
    final sub = undo.watchLatest().listen((op) => seen.add(op?.label));
    await pumpEventQueue();
    await writer.runUndoGroup('الأولى', () => saveRoom('a', 'أ'));
    await pumpEventQueue();
    time = 3000;
    await writer.runUndoGroup('الثانية', () => saveRoom('b', 'ب'));
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.first, isNull);
    expect(seen.last, 'الثانية');
    expect(seen, contains('الأولى'));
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
