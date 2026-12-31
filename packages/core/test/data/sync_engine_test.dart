import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:school_core/school_core.dart';
import 'package:school_core/src/data/remote/synced_tables.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';
import '../support/remote_files.dart';

/// خادم يتأخر جوابه بعد الحفظ.
class _SlowRemote implements RemoteStore {
  _SlowRemote(this.inner);

  final FakeRemote inner;

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    bool insertOnly = false,
  }) async {
    await inner.upsert(table, rows, insertOnly: insertOnly);
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  @override
  Future<List<Map<String, Object?>>> pull(
    String table, {
    required int afterSyncedAt,
    required int limit,
  }) => inner.pull(table, afterSyncedAt: afterSyncedAt, limit: limit);
}

void main() {
  late FakeRemote remote;
  late TestEnv a;
  late SyncEngine engineA;

  SyncEngine engineFor(
    TestEnv env, {
    UserRole role = UserRole.owner,
    int pullBatch = 500,
    int pushBatch = 100,
  }) => SyncEngine(
    env.db,
    remote,
    tables: SyncProfile.forRole(role),
    clock: () => env.time,
    pullBatch: pullBatch,
    pushBatch: pushBatch,
  );

  Future<void> saveRoom(
    TestEnv env,
    String id,
    String name, {
    int capacity = 20,
  }) => env.writer.save(
    env.db.rooms,
    RoomsCompanion.insert(
      id: id,
      createdAt: 0,
      updatedAt: 0,
      name: name,
      capacity: Value(capacity),
    ),
    key: {'id': id},
  );

  Future<RoomRow?> room(TestEnv env, String id) => (env.db.select(
    env.db.rooms,
  )..where((r) => r.id.equals(id))).getSingleOrNull();

  setUp(() {
    remote = FakeRemote();
    a = TestEnv();
    engineA = engineFor(a);
  });

  tearDown(() => a.close());

  test('خبر كتبه جهازان بمعرّف واحد لا يعيد ما قرأه صاحبه', () async {
    NotificationRow notice(int stamp) => NotificationRow(
      id: 'n1',
      createdAt: stamp,
      updatedAt: stamp,
      userId: 'parent',
      senderId: 'u1',
      title: 'دخول',
      body: 'دخل أحمد',
      kind: EntryNotices.kind,
    );
    Future<void> write(TestEnv env) => env.writer.save(
      env.db.notifications,
      notice(env.time),
      key: const {'id': 'n1'},
    );
    final b = TestEnv(idPrefix: 'b');
    addTearDown(b.close);
    b.time = a.time + 60000;
    await write(a);
    await write(b);
    await engineA.pushOutbox();
    await a.writer.patch(
      a.db.notifications,
      key: const {'id': 'n1'},
      values: {'read_at': a.time},
    );
    await engineA.pushOutbox();
    expect(remote.row('notifications', 'n1')!['read_at'], isNotNull);

    final report = await engineFor(b).pushOutbox();
    expect(report.rejected, 0);
    expect(remote.row('notifications', 'n1')!['read_at'], isNotNull);
  });

  group('مسار الملف على الجهاز', () {
    const mine = '/this-device/photos/s1.jpg';
    const other = '/other-device/anything';

    Future<void> saveStudent({String? path, String? url}) => a.writer.save(
      a.db.students,
      StudentsCompanion.insert(
        id: 's1',
        createdAt: 0,
        updatedAt: 0,
        firstName: 'أحمد',
        lastName: 'ب',
        parentPhone: '0550123456',
        qrCode: 'S-AAAAAAAAAA',
        photoLocalPath: Value(path),
        photoUrl: Value(url),
      ),
      key: const {'id': 's1'},
    );

    Future<StudentRow> student() => (a.db.select(
      a.db.students,
    )..where((s) => s.id.equals('s1'))).getSingle();

    /// صف التلميذ نفسه وقد عدّله جهاز آخر بعد هذا الجهاز.
    Future<void> arrives(Map<String, Object?> changes) async {
      final row = await student();
      final applied = await engineA.applyRemoteChange('students', {
        ...row.toJson().map(
          (key, value) => MapEntry(
            key.replaceAllMapped(
              RegExp('[A-Z]'),
              (m) => '_${m[0]!.toLowerCase()}',
            ),
            value,
          ),
        ),
        'updated_at': row.updatedAt + 1000,
        ...changes,
      });
      expect(applied, isTrue);
    }

    test('يُرسل فارغاً إلى الخادم، ويُرسل الرابط', () async {
      await saveStudent(path: mine, url: 'photos/students/s1-1.jpg');
      await engineA.pushOutbox();
      final sent = remote.row('students', 's1')!;
      // فارغ لا محذوف: مسار تركته نسخة أقدم على الخادم يُمحى، فلا يعرض جهازها صورته القديمة.
      expect(sent.keys, contains('photo_local_path'));
      expect(sent['photo_local_path'], isNull);
      expect(sent['photo_url'], 'photos/students/s1-1.jpg');
      expect((await student()).photoLocalPath, mine);
    });

    test(
      'صورة بدّلها جهاز تصل إلى جهاز التقط الأولى، وكلٌّ يعرض الجديدة',
      () async {
        Uint8List picture(int red) {
          final image = img.Image(width: 40, height: 40);
          img.fill(image, color: img.ColorRgb8(red, 0, 0));
          return Uint8List.fromList(img.encodeJpg(image));
        }

        final root = await Directory.systemTemp.createTemp('photo_sync_test');
        addTearDown(() => root.delete(recursive: true));
        final files = RecordingFileStore();
        final b = TestEnv(idPrefix: 'b');
        addTearDown(b.close);
        final engineB = engineFor(b);
        PhotoService photos(TestEnv env, String name) => PhotoService(
          env.db,
          env.writer,
          directory: Directory('${root.path}/$name'),
          files: files,
          clock: () => env.time,
        );
        Future<void> upload(TestEnv env) => UploadWorker(
          env.db,
          env.writer,
          files,
          clock: () => env.time,
        ).processPending();

        // الأول أرسل صفه من نسخة أقدم ومعه مسار ملفه.
        await saveStudent();
        final first = await photos(
          a,
          'a',
        ).attach(PhotoOwner.student, 's1', picture(10));
        await upload(a);
        final old = await a.db
            .customSelect('SELECT * FROM students')
            .getSingle();
        await engineA.pushOutbox();
        await remote.upsert('students', [
          {...remote.row('students', 's1')!, 'photo_local_path': first},
        ]);
        expect(old.data['photo_local_path'], first);

        b.time = 5000;
        await engineB.syncOnce();
        final second = await photos(
          b,
          'b',
        ).attach(PhotoOwner.student, 's1', picture(250));
        // قبل الرفع: الجهاز الذي التقطها يرسل ويسحب ويبقى يعرض ملفه، والرفع ينتظر.
        await engineB.syncOnce();
        expect(
          (await photos(b, 'b').resolve(PhotoOwner.student, 's1'))!.path,
          second,
        );
        await upload(b);
        await engineB.syncOnce();
        expect(
          (await photos(b, 'b').resolve(PhotoOwner.student, 's1'))!.path,
          second,
        );
        final sent = remote.row('students', 's1')!;
        expect(sent['photo_local_path'], isNull);
        expect(sent['photo_url'], isNotNull);
        expect(sent['photo_url'], isNot(old.data['photo_url']));

        a.time = 9000;
        await engineA.syncOnce();
        final shown = await photos(a, 'a').resolve(PhotoOwner.student, 's1');
        expect(shown!.path, isNot(first));
        expect(files.downloads, [sent['photo_url']]);
      },
    );

    test('صف جديد من الخادم يُحفظ بلا مسار مهما أرسل', () async {
      await saveStudent();
      final row = await student();
      await a.db.delete(a.db.students).go();
      await engineA.applyRemoteChange('students', {
        'id': row.id,
        'created_at': 1,
        'updated_at': 2,
        'first_name': 'أحمد',
        'last_name': 'ب',
        'parent_phone': '0550123456',
        'qr_code': 'S-AAAAAAAAAA',
        'uses_transport': false,
        'transport_price': 0,
        'single_use': false,
        'photo_url': 'photos/students/s1-1.jpg',
        'photo_local_path': other,
      });
      expect((await student()).photoLocalPath, isNull);
      expect((await student()).photoUrl, 'photos/students/s1-1.jpg');
    });

    test(
      'تعديل من جهاز آخر لا يغيّر مسار هذا الجهاز ما دام الملف نفسه',
      () async {
        await saveStudent(path: mine);
        await arrives({'first_name': 'محمد', 'photo_local_path': other});
        expect((await student()).firstName, 'محمد');
        expect((await student()).photoLocalPath, mine);

        await saveStudent(path: mine, url: 'photos/students/s1-1.jpg');
        await arrives({'photo_local_path': null});
        expect((await student()).photoLocalPath, mine);
      },
    );

    test('صورة بُدّلت أو أُزيلت من جهاز آخر: يُترك المسار القديم', () async {
      await saveStudent(path: mine, url: 'photos/students/s1-1.jpg');
      await arrives({
        'photo_url': 'photos/students/s1-2.jpg',
        'photo_local_path': other,
      });
      expect((await student()).photoLocalPath, isNull);
      expect((await student()).photoUrl, 'photos/students/s1-2.jpg');

      await saveStudent(path: mine, url: 'photos/students/s1-3.jpg');
      await arrives({'photo_url': null});
      expect((await student()).photoLocalPath, isNull);
    });

    group('شعار المدرسة في الإعدادات', () {
      Future<void> put(String key, String value) => a.writer.save(
        a.db.settings,
        SettingsCompanion.insert(key: key, value: value, updatedAt: 0),
        key: {'key': key},
      );
      Future<String?> value(String key) async => (await (a.db.select(
        a.db.settings,
      )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;
      Future<bool> setting(String key, String value) =>
          engineA.applyRemoteChange('settings', {
            'key': key,
            'value': value,
            'updated_at': a.time + 1000,
            'deleted_at': null,
          });

      test('المسار يبقى على جهازه والرابط يُرسل', () async {
        await put(SettingKeys.schoolLogo, 'photos/school/logo-1.jpg');
        await put(SettingKeys.schoolLogoLocal, mine);
        await engineA.pushOutbox();
        final sent = {
          for (final row in remote.rows('settings')) row['key']: row['value'],
        };
        expect(sent[SettingKeys.schoolLogo], 'photos/school/logo-1.jpg');
        // فارغ لا محذوف: النسخ المثبّتة قبل هذه تجلب الشعار من رابطه حين يصلها فارغاً.
        expect(sent[SettingKeys.schoolLogoLocal], '');
        expect(await value(SettingKeys.schoolLogoLocal), mine);
      });

      test('مسار جاء من الخادم لا يُؤخذ', () async {
        expect(await setting(SettingKeys.schoolLogoLocal, other), isFalse);
        expect(await value(SettingKeys.schoolLogoLocal), isNull);
        await put(SettingKeys.schoolLogoLocal, mine);
        expect(await setting(SettingKeys.schoolLogoLocal, other), isFalse);
        expect(await value(SettingKeys.schoolLogoLocal), mine);
      });

      test('شعار بُدّل من جهاز آخر: يُترك المسار القديم', () async {
        await put(SettingKeys.schoolLogo, 'photos/school/logo-1.jpg');
        await put(SettingKeys.schoolLogoLocal, mine);
        await setting(SettingKeys.schoolLogo, 'photos/school/logo-1.jpg');
        expect(await value(SettingKeys.schoolLogoLocal), mine);
        await setting(SettingKeys.schoolLogo, 'photos/school/logo-2.jpg');
        expect(await value(SettingKeys.schoolLogoLocal), '');
        expect(await value(SettingKeys.schoolLogo), 'photos/school/logo-2.jpg');
      });
    });

    test('كل عمود مسار في الجداول المزامَنة معروف ومعه رابطه', () {
      for (final table in a.db.allTables) {
        if (localOnlyTables.contains(table.actualTableName)) continue;
        final names = {for (final c in table.$columns) c.name};
        for (final name in names.where((n) => n.endsWith('local_path'))) {
          expect(
            names,
            contains(deviceFileColumns[name]),
            reason: '${table.actualTableName}.$name',
          );
        }
      }
    });
  });

  group('الدفع', () {
    test('عمود غاب عن صف انتظر منذ نسخة أقدم لا يُمحى على الخادم', () async {
      await saveRoom(a, 'r1', 'القاعة 1', capacity: 30);
      await engineA.pushOutbox();
      a.time += 1000;
      await saveRoom(a, 'r1', 'القاعة 2', capacity: 30);
      // كتبته نسخة لا تعرف عمود السعة.
      final waiting = await (a.db.select(
        a.db.outbox,
      )..where((o) => o.targetTable.equals('rooms'))).getSingle();
      final payload = (jsonDecode(waiting.payload) as Map<String, Object?>)
        ..remove('capacity');
      await (a.db.update(a.db.outbox)..where((o) => o.seq.equals(waiting.seq)))
          .write(OutboxCompanion(payload: Value(jsonEncode(payload))));
      await engineA.pushOutbox();
      final sent = remote.row('rooms', 'r1')!;
      expect(sent['name'], 'القاعة 2');
      expect(sent['capacity'], 30);
    });

    test('يرسل الطابور بالترتيب ويفرغه', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await saveRoom(a, 'r2', 'القاعة 2');

      final report = await engineA.pushOutbox();

      expect(report.pushed, 4, reason: 'قاعتان وسجلا عمليات');
      expect(report.isClean, isTrue);
      expect(await a.db.select(a.db.outbox).get(), isEmpty);
      expect(remote.rows('rooms').map((r) => r['name']), [
        'القاعة 1',
        'القاعة 2',
      ]);
      expect(remote.rows('audit_log'), hasLength(2));
    });

    test('القيم المنطقية تُرسل true/false لا 0/1', () async {
      await a.writer.save(
        a.db.students,
        StudentsCompanion.insert(
          id: 's1',
          createdAt: 0,
          updatedAt: 0,
          firstName: 'أحمد',
          lastName: 'ب',
          parentPhone: '0550123456',
          qrCode: 'S-AAAAAAAAAA',
          usesTransport: const Value(true),
        ),
        key: const {'id': 's1'},
      );
      await engineA.pushOutbox();
      final sent = remote.row('students', 's1')!;
      expect(sent['uses_transport'], isTrue);
      expect(sent['transport_price'], 0);
      expect(sent['deleted_at'], isNull);
      expect(sent.containsKey('photo_url'), isTrue);
    });

    test('صفوف متتالية من نفس الجدول تُرسل في طلب واحد', () async {
      await a.db.batch((b) {
        for (var i = 0; i < 5; i++) {
          b.insert(
            a.db.outbox,
            OutboxCompanion.insert(
              targetTable: 'rooms',
              rowId: 'r$i',
              payload: jsonEncode({
                'id': 'r$i',
                'created_at': 1,
                'updated_at': 1,
                'deleted_at': null,
                'name': 'ق$i',
                'capacity': 5,
              }),
              createdAt: 1,
            ),
          );
        }
      });
      await engineA.pushOutbox();
      expect(remote.calls, ['upsert:rooms:5']);
    });

    test(
      'إضافة تلاميذ كثيرين دفعة واحدة: طلبات بالدفعات لا طلب لكل صف',
      () async {
        await a.writer.runUndoGroup('قاعات', () async {
          for (var i = 0; i < 250; i++) {
            await saveRoom(a, 'r$i', 'ق$i');
          }
        });
        final report = await engineA.pushOutbox();
        expect(report.pushed, 500, reason: '250 قاعة و250 سجل عمليات');
        expect(remote.rows('rooms'), hasLength(250));
        expect(remote.rows('audit_log'), hasLength(250));
        // 5 دفعات من مئة صف، في كل منها طلب للقاعات وطلب للسجل.
        expect(remote.calls, [
          for (var i = 0; i < 5; i++) ...[
            'upsert:rooms:50',
            'upsert:audit_log:50',
          ],
        ]);
      },
    );

    test('ترتيب الجداول محفوظ: الأب قبل ابنه، والسجل في آخر الدفعة', () async {
      Future<void> student(String id) => a.writer.save(
        a.db.students,
        StudentsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          firstName: 'أحمد',
          lastName: id,
          parentPhone: '0550123456',
          qrCode: 'S-$id',
        ),
        key: {'id': id},
      );
      await saveRoom(a, 'r1', 'ق1');
      await student('s1');
      await student('s2');
      await saveRoom(a, 'r2', 'ق2');
      await engineA.pushOutbox();
      expect(remote.calls, [
        'upsert:rooms:1',
        'upsert:students:2',
        'upsert:rooms:1',
        'upsert:audit_log:4',
      ]);
    });

    test('سجل واحد لا يجتمع مرتين في طلب', () async {
      await a.db.batch((b) {
        for (final (seq, id) in ['r1', 'r2', 'r1', 'r3'].indexed) {
          b.insert(
            a.db.outbox,
            OutboxCompanion.insert(
              targetTable: 'rooms',
              rowId: id,
              payload: jsonEncode({
                'id': id,
                'created_at': 1,
                'updated_at': 1 + seq,
                'deleted_at': null,
                'name': 'ق$seq',
                'capacity': 5,
              }),
              createdAt: 1,
            ),
          );
        }
      });
      await engineA.pushOutbox();
      expect(remote.calls, ['upsert:rooms:2', 'upsert:rooms:2']);
      expect(remote.row('rooms', 'r1')!['name'], 'ق2');
    });

    test('سجل رفضه الخادم لا يُركن معه غيره من دفعته', () async {
      remote.reject = (table, row) =>
          table == 'rooms' && row['id'] == 'r3' ? 'مرفوض' : null;
      for (var i = 0; i < 6; i++) {
        await saveRoom(a, 'r$i', 'ق$i');
      }
      final report = await engineA.pushOutbox();
      expect(report.rejected, 1);
      expect(report.pushed, 11);
      expect(remote.rows('rooms'), hasLength(5));
      expect(remote.rows('audit_log'), hasLength(6));
    });

    test('انقطاع الإنترنت: الطابور يبقى ويُعاد لاحقاً بتأخير متزايد', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      remote.offline = true;

      final failed = await engineA.pushOutbox();
      expect(failed.pushed, 0);
      expect(failed.error, 'لا يوجد اتصال');
      expect(failed.pending, 2);
      final waiting = (await a.db.select(a.db.outbox).get()).first;
      expect(waiting.attempts, 1);
      expect(waiting.nextAttemptAt, a.time + 5000);
      expect(waiting.lastError, 'لا يوجد اتصال');

      remote.offline = false;
      expect(
        (await engineA.pushOutbox()).pushed,
        0,
        reason: 'الصف المؤجَّل لا يُعاد قبل وقته، وما بعده لا يسبقه',
      );

      a.time += 5000;
      final retried = await engineA.pushOutbox();
      expect(retried.pushed, 2);
      expect(retried.isClean, isTrue);
      expect(remote.rows('rooms'), hasLength(1));
    });

    test('التأخير يتضاعف ولا يتجاوز 10 دقائق', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      remote.offline = true;
      final delays = <int>[];
      for (var i = 0; i < 12; i++) {
        await engineA.pushOutbox();
        final row = (await a.db.select(a.db.outbox).get()).first;
        delays.add(row.nextAttemptAt - a.time);
        a.time = row.nextAttemptAt;
      }
      expect(delays.take(4), [5000, 10000, 20000, 40000]);
      expect(delays.last, 600000);
    });

    // حصة قسم وحضورها كما يكتبهما الأستاذ: الخادم يرفض حضوراً لا يجد حصته.
    Future<void> queue(String table, String id, Map<String, Object?> extra) => a
        .db
        .into(a.db.outbox)
        .insert(
          OutboxCompanion.insert(
            targetTable: table,
            rowId: id,
            createdAt: ++a.time,
            payload: jsonEncode({
              'id': id,
              'created_at': a.time,
              'updated_at': a.time,
              'deleted_at': null,
              ...extra,
            }),
          ),
        );

    Future<void> classSession({int students = 40}) async {
      await queue('class_sessions', 'cs', {'class_id': 'c'});
      for (var i = 0; i < students; i++) {
        await queue('class_attendance', 'ca$i', {
          'session_id': 'cs',
          'student_id': 's$i',
          'status': 'present',
        });
      }
    }

    void refuseOrphans() => remote.reject = (table, row) =>
        table == 'class_attendance' &&
            remote.row('class_sessions', '${row['session_id']}') == null
        ? 'لا حصة'
        : null;

    test('تعذّر إرسال الحصة: حضورها لا يسبقها فلا يُرفض', () async {
      refuseOrphans();
      await classSession();
      var broken = true;
      remote.fail = (table, _) => table == 'class_sessions' && broken
          ? const RemoteException('خطأ في الخادم', permanent: false)
          : null;
      await engineA.pushOutbox();
      broken = false;
      a.time += 1000;
      expect((await engineA.pushOutbox()).pushed, 0);
      a.time += 5000;
      expect((await engineA.pushOutbox()).pushed, 41);
      expect(await engineA.rejectedCount(), 0);
      expect(remote.rows('class_attendance'), hasLength(40));
    });

    test('انقطع الإنترنت ورجع: يخرج كل شيء حالاً وبترتيبه', () async {
      refuseOrphans();
      await classSession();
      var broken = true;
      remote.fail = (_, _) => broken
          ? const RemoteException('لا إنترنت', permanent: false, linkDown: true)
          : null;
      for (var i = 0; i < 20; i++) {
        await engineA.pushOutbox();
      }
      final first = (await a.db.select(a.db.outbox).get()).first;
      expect((first.targetTable, first.nextAttemptAt), ('class_sessions', 0));
      broken = false;
      expect((await engineA.pushOutbox()).pushed, 41);
      expect(await engineA.rejectedCount(), 0);
    });

    test('صف يعطّله الخادم كل مرة لا يحبس الطابور إلى الأبد', () async {
      await saveRoom(a, 'r1', 'معطّلة');
      await a.db.customStatement(
        "DELETE FROM outbox WHERE target_table = 'audit_log'",
      );
      await classSession(students: 1);
      remote.fail = (table, _) => table == 'rooms'
          ? const RemoteException('خطأ في الخادم', permanent: false)
          : null;
      for (var i = 0; i < 6; i++) {
        expect((await engineA.pushOutbox()).pushed, 0);
        a.time += 5000 * (1 << i) - 1;
        if (i < 5) a.time += 1;
      }
      expect((await engineA.pushOutbox()).pushed, 2);
      expect(remote.rows('class_attendance'), hasLength(1));
    });

    test('شبكة لا تكفي مهلتها لطلب كبير: يصغر حتى يمرّ', () async {
      await classSession(students: 60);
      remote.fail = (_, rows) => rows.length > 1
          ? const RemoteException('مهلة', permanent: false, linkDown: true)
          : null;
      for (var i = 0; i < 400 && await engineA.pendingCount() > 0; i++) {
        await engineA.pushOutbox();
      }
      expect(await engineA.pendingCount(), 0);
      expect(remote.rows('class_attendance'), hasLength(60));
    });

    test('حصة عُدّلت وهي تنتظر تبقى قبل حضورها', () async {
      await saveRoom(a, 'r1', 'أول');
      await saveRoom(a, 'r2', 'ثان');
      await saveRoom(a, 'r1', 'أول معدَّل');
      final rows = await (a.db.select(
        a.db.outbox,
      )..where((o) => o.targetTable.equals('rooms'))).get();
      expect([for (final r in rows) r.rowId], ['r1', 'r2']);
      expect(rows.first.payload, contains('أول معدَّل'));
      expect(rows.first.attempts, 0);
    });

    test('تعديل كُتب أثناء إرسال سابقه لا يضيع', () async {
      await saveRoom(a, 'r1', 'قبل');
      var edited = false;
      remote.reject = (table, _) {
        if (table == 'rooms' && !edited) {
          edited = true;
          unawaited(saveRoom(a, 'r1', 'بعد'));
        }
        return null;
      };
      final slow = _SlowRemote(remote);
      final engine = SyncEngine(
        a.db,
        slow,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => a.time,
      );
      await engine.pushOutbox();
      await engine.pushOutbox();
      expect(remote.row('rooms', 'r1')!['name'], 'بعد');
      expect(await engine.pendingCount(), 0);
    });

    test('الصف المرفوض نهائياً يُركن وحده والباقي يمرّ', () async {
      await saveRoom(a, 'r1', 'مقبولة');
      await saveRoom(a, 'r2', 'ممنوعة');
      await saveRoom(a, 'r3', 'مقبولة أيضاً');
      // إزالة سجلات العمليات من الطابور لتبقى القاعات متتالية.
      await (a.db.delete(
        a.db.outbox,
      )..where((o) => o.targetTable.equals('audit_log'))).go();
      remote.reject = (table, row) =>
          row['name'] == 'ممنوعة' ? 'صلاحيات غير كافية' : null;

      final report = await engineA.pushOutbox();
      expect(report.pushed, 2);
      expect(report.rejected, 1);
      expect(report.pending, 0);
      expect(report.error, isNull);
      expect(remote.rows('rooms').map((r) => r['id']), ['r1', 'r3']);
      expect(await engineA.rejectedCount(), 1);
      final parkedRow = await a.db.select(a.db.outbox).getSingle();
      expect(parkedRow.rowId, 'r2');
      expect(parkedRow.lastError, 'صلاحيات غير كافية');

      expect(
        (await engineA.pushOutbox()).pushed,
        0,
        reason: 'المركون لا يُعاد',
      );

      remote.reject = null;
      await engineA.retryRejected();
      expect((await engineA.pushOutbox()).pushed, 1);
      expect(await engineA.rejectedCount(), 0);
    });

    test('سجل العمليات يُضاف فقط ولا يُستبدل', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await engineA.pushOutbox();
      final first = remote.rows('audit_log').single;
      await a.db
          .into(a.db.outbox)
          .insert(
            OutboxCompanion.insert(
              targetTable: 'audit_log',
              rowId: first['id']! as String,
              payload: jsonEncode({
                ...first,
                'action': 'مزوَّر',
                'updated_at': 99,
              }),
              createdAt: 1,
            ),
          );
      await engineA.pushOutbox();
      expect(remote.rows('audit_log').single['action'], 'create');
    });

    test('دفع أكبر من حجم الدفعة يكتمل على مراحل', () async {
      final small = engineFor(a, pushBatch: 3);
      for (var i = 0; i < 4; i++) {
        await saveRoom(a, 'r$i', 'ق$i');
      }
      final report = await small.pushOutbox();
      expect(report.pushed, 8);
      expect(report.pending, 0);
    });
  });

  group('السحب', () {
    // «synced_at» يؤخذ أثناء الكتابة، والدفعة الكبيرة قد تظهر بعد صف رقمه أعلى.
    test('دفعة تأخر ظهورها عن صف بعدها تصل في السحب التالي', () async {
      final b = TestEnv();
      addTearDown(b.close);
      final engineB = engineFor(b);
      await saveRoom(a, 'r0', 'قديمة');
      await engineA.pushOutbox();
      await engineB.pullAll();
      b.time += 60000;
      await engineB.pullAll();

      for (var i = 0; i < 100; i++) {
        await saveRoom(a, 'big$i', 'دفعة $i');
      }
      await engineA.pushOutbox();
      remote.uncommitted.addAll([for (var i = 0; i < 100; i++) 'big$i']);
      await saveRoom(a, 'late', 'بعدها');
      await engineA.pushOutbox();
      await engineB.pullAll();
      expect(await room(b, 'late'), isNotNull);
      expect(await room(b, 'big7'), isNull);

      remote.uncommitted.clear();
      b.time += 11000;
      final report = await engineB.pullAll();
      expect(await room(b, 'big7'), isNotNull);
      expect(
        report.pulled,
        greaterThanOrEqualTo(100),
        reason: 'ما كان غائباً وحده يُعدّ',
      );
    });

    test('مراجعة ما وصل مرة واحدة: لا يُنزَّل في كل جولة', () async {
      final b = TestEnv();
      addTearDown(b.close);
      final engineB = engineFor(b);
      for (var i = 0; i < 50; i++) {
        await saveRoom(a, 'r$i', 'قاعة $i');
      }
      await engineA.pushOutbox();
      await engineB.pullAll();
      b.time += 11000;
      final before = remote.pulledRows;
      final again = await engineB.pullAll();
      expect(again.pulled, 0, reason: 'موجود عندنا: لا يُكتب ولا يُعدّ');
      expect(remote.pulledRows - before, lessThanOrEqualTo(100));
      for (var i = 0; i < 5; i++) {
        b.time += 60000;
        final start = remote.pulledRows;
        await engineB.pullAll();
        expect(remote.pulledRows, start);
      }
    });

    test('سحب انقطع قبل أن يكمل: تبقى مراجعته للجولة التالية', () async {
      final b = TestEnv();
      addTearDown(b.close);
      final engineB = engineFor(b);
      await saveRoom(a, 'r1', 'قاعة');
      await engineA.pushOutbox();
      remote.uncommitted.add('r1');
      await saveRoom(a, 'r2', 'بعدها');
      await engineA.pushOutbox();
      await engineB.pullAll();
      remote.uncommitted.clear();
      b.time += 11000;
      remote.offline = true;
      await engineB.pullAll();
      remote.offline = false;
      await engineB.pullAll();
      expect(await room(b, 'r1'), isNotNull);
    });

    late TestEnv b;
    late SyncEngine engineB;

    setUp(() {
      b = TestEnv(idPrefix: 'b')..time = 1000;
      engineB = engineFor(b);
    });

    tearDown(() => b.close());

    test('جهاز ثانٍ يستلم ما دفعه الأول دون أن يعيده', () async {
      await saveRoom(a, 'r1', 'القاعة 1', capacity: 30);
      await engineA.syncOnce();

      final report = await engineB.syncOnce();
      expect(report.pulled, 2);
      final pulled = await room(b, 'r1');
      expect(pulled?.name, 'القاعة 1');
      expect(pulled?.capacity, 30);
      expect(await b.db.select(b.db.auditLog).get(), hasLength(1));
      expect(
        await b.db.select(b.db.outbox).get(),
        isEmpty,
        reason: 'المسحوب لا يدخل طابور الدفع',
      );

      remote.calls.clear();
      expect((await engineB.syncOnce()).pulled, 0, reason: 'المؤشر تقدّم');
    });

    test('خطأ قاعدة الجهاز أثناء السحب يُبلَّغ دون قيم الصف', () async {
      await remote.upsert('students', [
        {
          'id': 's1',
          'created_at': 1,
          'updated_at': 1,
          'deleted_at': null,
          'first_name': null,
          'last_name': 'بلقاسم',
          'parent_phone': '0550123456',
          'uses_transport': false,
          'transport_price': 0,
          'qr_code': 'S-AAAAAAAAAA',
        },
      ]);
      final report = await engineA.pullAll();
      expect(report.error, contains('students.first_name'));
      expect(report.error, isNot(contains('0550123456')));
      expect(report.error, isNot(contains('بلقاسم')));
    });

    test('القيم المنطقية والعشرية تُحوَّل عند السحب', () async {
      await remote.upsert('students', [
        {
          'id': 's1',
          'created_at': 1,
          'updated_at': 1,
          'deleted_at': null,
          'first_name': 'أحمد',
          'last_name': 'ب',
          'parent_phone': '0550123456',
          'uses_transport': true,
          'transport_price': 1500,
          'qr_code': 'S-AAAAAAAAAA',
        },
      ]);
      await remote.upsert('subjects', [
        {
          'id': 'sub',
          'created_at': 1,
          'updated_at': 1,
          'name': 'رياضيات',
          'monthly_price': 2000,
        },
      ]);
      await remote.upsert('teachers', [
        {
          'id': 't1',
          'created_at': 1,
          'updated_at': 1,
          'name': 'كريم',
          'phone': '0770000000',
          'email': 't1@school.local',
          'rate_per_student': 1000,
          'qr_code': 'T-AAAAAAAAAA',
        },
      ]);
      await remote.upsert('groups', [
        {
          'id': 'g1',
          'created_at': 1,
          'updated_at': 1,
          'number': 1,
          'subject_id': 'sub',
          'teacher_id': 't1',
          'sessions_per_cycle': 8,
          'current_cycle_number': 1,
        },
      ]);
      await remote.upsert('grades', [
        {
          'id': 'gr1',
          'created_at': 1,
          'updated_at': 1,
          'student_id': 's1',
          'group_id': 'g1',
          'title': 'فرض',
          'score': 15,
          'max_score': 20,
          'note': '',
          'date': '2026-11-14',
        },
      ]);
      await engineB.pullAll();

      final student = await b.db.select(b.db.students).getSingle();
      expect(student.usesTransport, isTrue);
      expect(student.transportPrice, 1500);
      expect(student.photoUrl, isNull);
      final grade = await b.db.select(b.db.grades).getSingle();
      expect(grade.score, 15.0);
    });

    test('السحب على دفعات حتى ينتهي', () async {
      for (var i = 0; i < 5; i++) {
        await saveRoom(a, 'r$i', 'ق$i');
      }
      await engineA.pushOutbox();
      final paged = engineFor(b, pullBatch: 2);
      await paged.pullAll();
      expect(await b.db.select(b.db.rooms).get(), hasLength(5));
      expect(
        remote.calls.where((c) => c == 'pull:rooms'),
        hasLength(3),
        reason: 'دفعتان كاملتان ثم دفعة ناقصة',
      );
    });

    test('الصفحات الأولى تُطلب معاً (6 في وقت واحد) وتُطبَّق كلها', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await engineA.pushOutbox();
      final gated = _GatedRemote(remote);
      final engine = SyncEngine(
        b.db,
        gated,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => b.time,
      );
      final report = await engine.pullAll();
      expect(report.error, isNull);
      expect(gated.maxInFlight, 6);
      expect(gated.started, [
        for (final t in SyncProfile.forRole(UserRole.owner)) t.remote,
      ], reason: 'تُطلب بترتيب السحب، كل جدول مرة (لا صفحة ثانية)');
      expect(await room(b, 'r1'), isNotNull);
      expect(report.pulled, 2, reason: 'القاعة وسجل عمليتها');

      // بلا توازٍ: طلب بعد طلب كما كان.
      final serial = _GatedRemote(remote);
      await SyncEngine(
        b.db,
        serial,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => b.time,
        pullParallel: 1,
      ).pullAll();
      expect(serial.maxInFlight, 1);
    });

    test('جدول يفشل يوقف التطبيق عنده ولا تتقدم مؤشرات ما بعده', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await a.writer.save(
        a.db.levels,
        LevelsCompanion.insert(
          id: 'l1',
          createdAt: 0,
          updatedAt: 0,
          name: 'م1',
          stage: 'primary',
          sortOrder: 1,
        ),
        key: {'id': 'l1'},
      );
      await engineA.pushOutbox();
      final gated = _GatedRemote(remote)..failOn = 'subjects';
      final engine = SyncEngine(
        b.db,
        gated,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => b.time,
      );
      final report = await engine.pullAll();
      expect(report.error, 'لا يوجد اتصال');
      final levels = await b.db.select(b.db.levels).get();
      expect(levels, hasLength(1), reason: 'المستويات قبل المواد فطُبّقت');
      expect(
        await room(b, 'r1'),
        isNull,
        reason: 'القاعات بعد المواد: طُلبت مسبقاً لكنها لا تُطبَّق',
      );
      final cursors = {
        for (final s in await b.db.select(b.db.syncState).get()) s.targetTable,
      };
      expect(cursors, contains('levels'));
      expect(cursors, isNot(contains('rooms')));

      gated.failOn = null;
      expect((await engine.pullAll()).error, isNull);
      expect(await room(b, 'r1'), isNotNull);
    });

    test('آخر تعديل يفوز: الأحدث محلياً لا يُستبدل بالأقدم', () async {
      await saveRoom(a, 'r1', 'نسخة قديمة');
      await engineA.pushOutbox();

      b.time = 5000;
      await saveRoom(b, 'r1', 'نسخة أحدث محلياً');
      await engineB.pullAll();
      expect((await room(b, 'r1'))?.name, 'نسخة أحدث محلياً');

      await engineB.pushOutbox();
      expect(remote.row('rooms', 'r1')?['name'], 'نسخة أحدث محلياً');
    });

    test('جهازان يعدّلان نفس السجل دون إنترنت: يتقاربان على الأحدث', () async {
      await saveRoom(a, 'r1', 'الأصل');
      await engineA.syncOnce();
      await engineB.syncOnce();

      a.time = 2000;
      await saveRoom(a, 'r1', 'تعديل الجهاز أ');
      b.time = 3000;
      await saveRoom(b, 'r1', 'تعديل الجهاز ب');

      // ب يزامن أولاً ثم أ: الأقدم لا يغلب الأحدث مهما كان ترتيب الوصول.
      await engineB.syncOnce();
      await engineA.syncOnce();
      await engineB.syncOnce();

      expect((await room(a, 'r1'))?.name, 'تعديل الجهاز ب');
      expect((await room(b, 'r1'))?.name, 'تعديل الجهاز ب');
      expect(remote.row('rooms', 'r1')?['name'], 'تعديل الجهاز ب');
    });

    test('الحذف الناعم ينتقل إلى الجهاز الآخر', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await engineA.syncOnce();
      await engineB.syncOnce();

      a.time = 2000;
      await a.writer.softDelete(a.db.rooms, key: const {'id': 'r1'});
      await engineA.syncOnce();
      await engineB.syncOnce();
      expect((await room(b, 'r1'))?.deletedAt, isNotNull);
    });

    test(
      'جهازان يسجّلان نفس الحضور دون إنترنت: سجل واحد بعد المزامنة',
      () async {
        Future<void> prepare(TestEnv env) async {
          await env.subject();
          await env.teacher();
          await env.group();
          await env.slot(id: 'sl1', weekday: 6);
          await env.student();
          await env.db.customUpdate(
            "UPDATE students SET qr_code = 'S-AAAAAAAAAA' WHERE id = 's1'",
          );
          await env.enroll(id: 'gs1', studentId: 's1');
        }

        Future<void> scan(TestEnv env, int minute) async {
          final scanner = ScanService(
            env.db,
            env.writer,
            CycleService(env.db, env.writer),
            DuesService(env.db, env.writer),
          );
          await scanner.loadIndex();
          await scanner.scan(
            'S-AAAAAAAAAA',
            now: DateTime(2026, 11, 14, 10, minute),
          );
        }

        await prepare(a);
        await prepare(b);
        await scan(a, 0);
        b.time = 4000;
        await scan(b, 2);

        await engineA.syncOnce();
        await engineB.syncOnce();
        await engineA.syncOnce();

        expect(remote.rows('attendance'), hasLength(1));
        expect(remote.rows('sessions'), hasLength(1));
        expect(await a.db.select(a.db.attendance).get(), hasLength(1));
        expect(await b.db.select(b.db.attendance).get(), hasLength(1));
        expect(
          (await a.db.select(a.db.attendance).getSingle()).id,
          (await b.db.select(b.db.attendance).getSingle()).id,
        );
      },
    );

    test('البث اللحظي يطبّق الصف مباشرة بنفس القاعدة', () async {
      final applied = await engineB.applyRemoteChange('rooms', {
        'id': 'r9',
        'created_at': 1,
        'updated_at': 500,
        'deleted_at': null,
        'name': 'من البث',
        'capacity': 12,
        'synced_at': 77,
      });
      expect(applied, isTrue);
      expect((await room(b, 'r9'))?.name, 'من البث');

      final stale = await engineB.applyRemoteChange('rooms', {
        'id': 'r9',
        'created_at': 1,
        'updated_at': 100,
        'name': 'أقدم',
        'capacity': 1,
      });
      expect(stale, isFalse);
      expect((await room(b, 'r9'))?.name, 'من البث');

      expect(await engineB.applyRemoteChange('nope', {'id': 'x'}), isFalse);
      expect(
        await engineB.applyRemoteChange('rooms', {'name': 'بلا مفتاح'}),
        isFalse,
      );
      expect(await b.db.select(b.db.outbox).get(), isEmpty);
    });

    test('انقطاع أثناء السحب يُبلَّغ ولا يُفسد المؤشر', () async {
      await saveRoom(a, 'r1', 'القاعة 1');
      await engineA.pushOutbox();
      remote.offline = true;
      final report = await engineB.syncOnce();
      expect(report.error, 'لا يوجد اتصال');
      expect(await room(b, 'r1'), isNull);

      remote.offline = false;
      await engineB.syncOnce();
      expect(await room(b, 'r1'), isNotNull);
    });

    test('جداول بمفتاح غير `id` تُزامَن', () async {
      await a.writer.save(
        a.db.settings,
        SettingsCompanion.insert(
          key: 'school_name',
          value: 'مدرسة النجاح',
          updatedAt: 0,
        ),
        key: const {'key': 'school_name'},
      );
      await engineA.syncOnce();
      await engineB.syncOnce();
      expect(
        (await b.db.select(b.db.settings).getSingle()).value,
        'مدرسة النجاح',
      );
    });
  });

  group('صلاحيات الخادم تُظهر جزءاً من البيانات', () {
    test('صف يشير إلى ما لا يراه الحساب لا يوقف السحب (أستاذ ووليّ)', () async {
      // الإدارة: مادة وأستاذان ومواد الأستاذين وفوج وحصة.
      await a.subject();
      await a.teacher();
      await a.teacher(id: 't2');
      for (final teacher in ['t1', 't2']) {
        await a.db
            .into(a.db.teacherSubjects)
            .insert(
              TeacherSubjectsCompanion.insert(
                teacherId: teacher,
                subjectId: 'sub',
                updatedAt: 1,
              ),
            );
      }
      await a.group();
      await a.db
          .into(a.db.sessions)
          .insert(
            SessionsCompanion.insert(
              id: 'se1',
              createdAt: 1,
              updatedAt: 1,
              groupId: 'g1',
              cycleNumber: 1,
              date: '2026-12-05',
              startMinutes: 600,
              endMinutes: 690,
            ),
          );
      for (final table in [
        'subjects',
        'teachers',
        'teacher_subjects',
        'groups',
        'sessions',
      ]) {
        final rows = await a.db.customSelect('SELECT * FROM "$table"').get();
        await remote.upsert(table, [for (final r in rows) r.data]);
      }
      // الأستاذ t1 لا يرى الأستاذ t2، لكنه يرى مواد كل الأساتذة.
      remote.views['teachers'] = () =>
          remote.rows('teachers').where((r) => r['id'] == 't1').toList();
      final teacher = TestEnv();
      addTearDown(teacher.close);
      final report = await engineFor(
        teacher,
        role: UserRole.teacher,
      ).syncOnce();
      expect(report.error, isNull);
      expect(await teacher.db.select(teacher.db.groups).get(), hasLength(1));
      expect(await teacher.db.select(teacher.db.sessions).get(), hasLength(1));
      expect(
        await teacher.db.select(teacher.db.teacherSubjects).get(),
        hasLength(2),
      );
      // الروابط تبقى مفروضة على الكتابة المحلية بعد السحب.
      final fk = await teacher.db
          .customSelect('PRAGMA foreign_keys')
          .getSingle();
      expect(fk.data.values.single, 1);
    });
  });

  group('ملف المزامنة لكل دور', () {
    test('كل الجداول المزامَنة مذكورة مرة واحدة ودون الجداول المحلية', () {
      final names = SyncProfile.tableNames;
      expect(names.toSet(), hasLength(names.length));
      final synced = a.db.allTables
          .map((t) => t.actualTableName)
          .where((n) => !localOnlyTables.contains(n))
          .toSet();
      expect(names.toSet(), synced);
    });

    test('الآباء قبل الأبناء في ترتيب السحب', () {
      final names = SyncProfile.tableNames;
      int at(String n) => names.indexOf(n);
      expect(at('levels') < at('students'), isTrue);
      expect(at('parents') < at('students'), isTrue);
      expect(at('subjects') < at('groups'), isTrue);
      expect(at('teachers') < at('groups'), isTrue);
      expect(at('groups') < at('sessions'), isTrue);
      expect(at('sessions') < at('attendance'), isTrue);
      expect(at('students') < at('payments'), isTrue);
      expect(at('chat_rooms') < at('chat_messages'), isTrue);
    });

    test(
      'الوليّ يسحب الأساتذة والأفواج من العروض المحجوبة ولا يدفعها',
      () async {
        final parent = SyncProfile.forRole(UserRole.parent);
        final teachers = parent.firstWhere((t) => t.local == 'teachers');
        expect(teachers.remote, 'teacher_cards');
        expect(teachers.push, isFalse);
        expect(
          parent.firstWhere((t) => t.local == 'groups').remote,
          'group_cards',
        );
        final parentAccounts = parent.firstWhere(
          (t) => t.local == 'user_accounts',
        );
        expect(parentAccounts.remote, 'chat_user_accounts');
        expect(parentAccounts.push, isTrue);
        expect(
          SyncProfile.forRole(UserRole.teacher)
              .firstWhere((t) => t.local == 'user_accounts')
              .remote,
          'chat_user_accounts',
        );
        expect(
          SyncProfile.forRole(UserRole.teacher)
              .firstWhere((t) => t.local == 'teachers')
              .remote,
          'teachers',
        );
        expect(
          SyncProfile.forRole(UserRole.teacher)
              .firstWhere((t) => t.local == 'groups')
              .remote,
          'groups',
        );

        // الخادم فيه أستاذ كامل؛ العرض يحجب بريده ورمزه ومبلغه.
        await remote.upsert('teachers', [
          {
            'id': 't1',
            'created_at': 1,
            'updated_at': 1,
            'name': 'كريم',
            'phone': '0770000000',
            'email': 't1@school.local',
            'rate_per_student': 1000,
            'qr_code': 'T-AAAAAAAAAA',
          },
        ]);
        remote.views['teacher_cards'] = () => [
          for (final t in remote.rows('teachers'))
            {
              ...t,
              'phone': '',
              'email': '',
              'rate_per_student': 0,
              'qr_code': 'X-${t['id']}',
            },
        ];
        remote.views['chat_user_accounts'] = () => [
          {
            'id': 'u-parent',
            'created_at': 1,
            'updated_at': 2,
            'deleted_at': null,
            'synced_at': 2,
            'email': 'parent@school.local',
            'role': UserRole.parent.code,
            'entity_id': 'p1',
            'display_name': 'ولي سمير',
            'must_change_password': true,
          },
          {
            'id': 'u-teacher',
            'created_at': 1,
            'updated_at': 2,
            'deleted_at': null,
            'synced_at': 2,
            'email': 'chat-contact+752d74656163686572@invalid.local',
            'role': UserRole.teacher.code,
            'entity_id': 't1',
            'display_name': 'الأستاذ كريم',
            'must_change_password': false,
          },
        ];
        final parentEngine = engineFor(a, role: UserRole.parent);
        await parentEngine.pullAll();
        final card = await a.db.select(a.db.teachers).getSingle();
        expect(card.name, 'كريم');
        expect(card.email, '');
        expect(card.ratePerStudent, 0);
        expect(card.qrCode, 'X-t1');
        final syncedAccounts = await a.db.select(a.db.userAccounts).get();
        expect(
          syncedAccounts.map((account) => (account.id, account.email)),
          unorderedEquals([
            ('u-parent', 'parent@school.local'),
            ('u-teacher', 'chat-contact+752d74656163686572@invalid.local'),
          ]),
        );

        // حتى لو دخل تعديل على الأساتذة في طابور الوليّ فلا يُدفع.
        await a.db
            .into(a.db.outbox)
            .insert(
              OutboxCompanion.insert(
                targetTable: 'teachers',
                rowId: 't1',
                payload: jsonEncode({
                  'id': 't1',
                  'updated_at': 99,
                  'name': 'x',
                }),
                createdAt: 1,
              ),
            );
        remote.calls.clear();
        await parentEngine.pushOutbox();
        expect(remote.calls, isEmpty);
        expect(await a.db.select(a.db.outbox).get(), isEmpty);
      },
    );
  });
}

/// يمرّر الطلبات إلى [inner] بعد تأخير قصير ويحصي أقصى عدد من طلبات السحب الجارية معاً.
class _GatedRemote implements RemoteStore {
  _GatedRemote(this.inner);

  final FakeRemote inner;
  final List<String> started = [];
  int _inFlight = 0;
  int maxInFlight = 0;

  /// جدول يفشل سحبه فشلاً مؤقتاً.
  String? failOn;

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    bool insertOnly = false,
  }) => inner.upsert(table, rows, insertOnly: insertOnly);

  @override
  Future<List<Map<String, Object?>>> pull(
    String table, {
    required int afterSyncedAt,
    required int limit,
  }) async {
    started.add(table);
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (table == failOn) {
        throw const RemoteException('لا يوجد اتصال', permanent: false);
      }
      return await inner.pull(
        table,
        afterSyncedAt: afterSyncedAt,
        limit: limit,
      );
    } finally {
      _inFlight--;
    }
  }
}
