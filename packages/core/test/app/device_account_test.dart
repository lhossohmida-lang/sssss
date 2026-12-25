import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';

/// تبديل الحساب على جهاز واحد: لا يرى أحد بيانات غيره، ولا تنقصه بياناته، ولا يضيع عمل لم يُرسل.
void main() {
  late TestEnv env;
  late FakeAuthGateway gateway;
  late Directory photos;

  /// خادم لكل حساب: الخادم الحقيقي يعطي كل حساب صفوفه وحدها.
  late Map<String, FakeRemote> remotes;
  AppRuntime? runtime;

  Map<String, Object?> room(String id, String name) => {
    'id': id,
    'created_at': 1,
    'updated_at': 1,
    'name': name,
  };

  setUp(() async {
    env = TestEnv();
    photos = Directory.systemTemp.createTempSync('device_account_');
    gateway = FakeAuthGateway({
      'a@school.local': (id: 'u-a', password: 'password-a'),
      'b@school.local': (id: 'u-b', password: 'password-b'),
    });
    remotes = {'u-a': FakeRemote(), 'u-b': FakeRemote()};
    // الأول عنده 3 صفوف وعلامته تسبق صف الثاني الوحيد.
    await remotes['u-a']!.upsert('rooms', [
      room('a1', 'أ1'),
      room('a2', 'أ2'),
      room('a3', 'أ3'),
    ]);
    await remotes['u-b']!.upsert('rooms', [room('b1', 'ب1')]);
  });

  tearDown(() async {
    await runtime?.auth.dispose();
    runtime = null;
    await env.close();
    photos.deleteSync(recursive: true);
  });

  Future<void> accounts(UserRole role) async {
    for (final (id, name) in [('u-a', 'أمين'), ('u-b', 'باية')]) {
      await env.db
          .into(env.db.userAccounts)
          .insertOnConflictUpdate(
            UserAccountsCompanion.insert(
              id: id,
              createdAt: 1,
              updatedAt: 1,
              email: '${id.substring(2)}@school.local',
              role: role.code,
              displayName: Value(name),
              mustChangePassword: const Value(false),
            ),
          );
    }
  }

  Future<AppRuntime> start(AppIdentity app) async =>
      runtime = await AppRuntime.start(
        app: app,
        database: env.db,
        gateway: gateway,
        photosDirectory: photos,
        syncFactory: (session) => SyncCoordinator(
          env.db,
          SyncEngine(
            env.db,
            remotes[session.accountId]!,
            tables: const [SyncTable('rooms')],
          ),
          debounce: const Duration(hours: 1),
          interval: const Duration(hours: 1),
        ),
      );

  Future<void> signIn(String who) async {
    await runtime!.auth.signIn(
      email: '$who@school.local',
      password: 'password-$who',
    );
    // المزامنة تبدأ مع خبر الدخول (بث غير متزامن).
    await Future<void>.delayed(Duration.zero);
  }

  Future<Set<String>> rooms() async => {
    for (final r in await env.db.select(env.db.rooms).get()) r.id,
  };

  Future<void> offlineRoom(String id) => runtime!.writer.save(
    env.db.rooms,
    RoomsCompanion.insert(id: id, createdAt: 0, updatedAt: 0, name: id),
    key: {'id': id},
  );

  for (final app in [AppIdentity.teacher, AppIdentity.student]) {
    final role = app == AppIdentity.teacher
        ? UserRole.teacher
        : UserRole.parent;

    test('${app.name}: الخروج يمسح بيانات المدرسة وصورها من الجهاز', () async {
      await accounts(role);
      await start(app);
      await signIn('a');
      await runtime!.sync!.syncNow();
      File('${photos.path}/x.jpg').writeAsStringSync('صورة');
      expect(await rooms(), {'a1', 'a2', 'a3'});

      await runtime!.auth.signOut();

      expect(await rooms(), isEmpty);
      expect(await env.db.select(env.db.syncState).get(), isEmpty);
      expect(await env.db.select(env.db.userAccounts).get(), isEmpty);
      expect(photos.listSync(), isEmpty);
    });

    test(
      '${app.name}: الحساب الثاني يرى كل ما يخصه ولا شيء من الأول',
      () async {
        await accounts(role);
        await start(app);
        await signIn('a');
        await runtime!.sync!.syncNow();
        await runtime!.auth.signOut();
        await accounts(role);
        await signIn('b');
        await runtime!.sync!.syncNow();
        expect(await rooms(), {'b1'});
      },
    );
  }

  test('الأستاذ: ما سُجّل دون إنترنت يُرسل قبل الخروج', () async {
    await accounts(UserRole.teacher);
    await start(AppIdentity.teacher);
    await signIn('a');
    await offlineRoom('new');
    await runtime!.auth.signOut();
    expect(remotes['u-a']!.row('rooms', 'new'), isNotNull);
    expect(await rooms(), isEmpty);
  });

  test('الأستاذ: عمل لم يُرسل لا يُمسح، ويمنع غيره حتى يعود صاحبه', () async {
    await accounts(UserRole.teacher);
    await start(AppIdentity.teacher);
    remotes['u-a']!.offline = true;
    await signIn('a');
    await offlineRoom('new');
    await runtime!.auth.signOut();
    expect(await rooms(), {'new'});

    await expectLater(
      signIn('b'),
      throwsA(
        isA<AuthFailureException>().having(
          (e) => e.message,
          'message',
          allOf(contains('أمين'), contains('لم يصل إلى المدرسة')),
        ),
      ),
    );
    expect(runtime!.auth.current, isNull);
    expect(gateway.currentIdentity, isNull, reason: 'جلسته على الخادم أُغلقت');
    expect(await rooms(), {'new'});

    remotes['u-a']!.offline = false;
    await signIn('a');
    await runtime!.sync!.syncNow();
    expect(remotes['u-a']!.row('rooms', 'new'), isNotNull);
    await runtime!.auth.signOut();
    await accounts(UserRole.teacher);
    await signIn('b');
    await runtime!.sync!.syncNow();
    expect(await rooms(), {'b1'});
    expect(remotes['u-b']!.row('rooms', 'new'), isNull);
  });

  test('ما رفضه الخادم نهائياً لا يحبس الجهاز', () async {
    await accounts(UserRole.teacher);
    await start(AppIdentity.teacher);
    remotes['u-a']!.reject = (_, _) => 'مرفوض';
    await signIn('a');
    await offlineRoom('bad');
    await runtime!.auth.signOut();
    await accounts(UserRole.teacher);
    await signIn('b');
    await runtime!.sync!.syncNow();
    expect(await rooms(), {'b1'});
  });

  test('أُغلق التطبيق أثناء الخروج: المسح يكتمل عند التشغيل', () async {
    await accounts(UserRole.parent);
    await start(AppIdentity.student);
    await signIn('a');
    await runtime!.sync!.syncNow();
    await runtime!.auth.dispose();
    await DatabaseSessionStore(env.db).clear();
    gateway.restoreIdentity(null);
    await DevicePreferences(env.db).write(DeviceAccount.ownerKey, '-');
    await start(AppIdentity.student);
    expect(await rooms(), isEmpty);
  });

  test('جهاز محدَّث من نسخة قديمة: جلسته تبقى ببياناتها، ومن يدخل بعده يبدأ نظيفاً', () async {
    await accounts(UserRole.parent);
    await start(AppIdentity.student);
    await signIn('a');
    await runtime!.sync!.syncNow();
    await runtime!.auth.dispose();
    await DevicePreferences(env.db).write(DeviceAccount.ownerKey, null);
    await start(AppIdentity.student);
    expect(runtime!.auth.current?.accountId, 'u-a');
    expect(await rooms(), {'a1', 'a2', 'a3'});
    expect(await DevicePreferences(env.db).read(DeviceAccount.ownerKey), 'u-a');
  });

  test(
    'الإدارة: البيانات تبقى، ولكل حساب مؤشر سحبه فلا تنقصه بيانات',
    () async {
      await accounts(UserRole.worker);
      await start(AppIdentity.admin);
      await signIn('a');
      await runtime!.sync!.syncNow();
      await runtime!.auth.signOut();
      expect(await rooms(), {'a1', 'a2', 'a3'});

      await signIn('b');
      await runtime!.sync!.syncNow();
      expect(await rooms(), {'a1', 'a2', 'a3', 'b1'});
      await runtime!.auth.signOut();

      // الأول يعود: لا يعيد سحب ما عنده، ويصله الجديد.
      final a = remotes['u-a']!..pulledRows = 0;
      await a.upsert('rooms', [room('a4', 'أ4')]);
      await signIn('a');
      await runtime!.sync!.syncNow();
      expect(await rooms(), {'a1', 'a2', 'a3', 'a4', 'b1'});
    },
  );
}
