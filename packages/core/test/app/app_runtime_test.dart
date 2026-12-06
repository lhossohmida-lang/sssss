import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';

/// منسّق مزامنة يسجّل بدايته وإيقافه.
class RecordingCoordinator extends SyncCoordinator {
  RecordingCoordinator(AppDatabase db, this.log, this.accountId)
    : super(
        db,
        SyncEngine(db, FakeRemote(), tables: const []),
        interval: const Duration(hours: 1),
      );

  final List<String> log;
  final String accountId;

  @override
  void start() {
    log.add('start:$accountId');
    super.start();
  }

  @override
  Future<void> stop() {
    log.add('stop:$accountId');
    return super.stop();
  }
}

void main() {
  final photos = Directory.systemTemp.createTempSync('school_photos_');
  tearDownAll(() => photos.deleteSync(recursive: true));

  late TestEnv env;
  late FakeAuthGateway gateway;

  Future<void> account(String id, String email, UserRole role) => env.db
      .into(env.db.userAccounts)
      .insert(
        UserAccountsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          email: email,
          role: role.code,
          mustChangePassword: const Value(false),
        ),
      );

  setUp(() async {
    env = TestEnv();
    gateway = FakeAuthGateway({
      'a@school.local': (id: 'u-a', password: 'password-a'),
      'b@school.local': (id: 'u-b', password: 'password-b'),
    });
    await account('u-a', 'a@school.local', UserRole.owner);
    await account('u-b', 'b@school.local', UserRole.teacher);
  });

  tearDown(() => env.close());

  group('AppRuntime', () {
    test('إعدادات الخادم غائبة: تطبيق الإدارة بالوضع المحلي', () async {
      final runtime = await AppRuntime.start(
        app: AppIdentity.admin,
        photosDirectory: photos,
        database: env.db,
      );
      expect(runtime.isLocalMode, isTrue);
      expect(runtime.sync, isNull);
      expect(runtime.auth.current, isNull);
      // لا نغلق env.db هنا: يُغلق في tearDown.
      await runtime.auth.dispose();
    });

    test('إعدادات الخادم غائبة: الأستاذ والوليّ لا يدخلان', () async {
      for (final app in [AppIdentity.teacher, AppIdentity.student]) {
        final runtime = await AppRuntime.start(
          app: app,
          database: env.db,
          photosDirectory: photos,
        );
        expect(runtime.isLocalMode, isFalse);
        await expectLater(
          runtime.auth.signIn(email: 'a@school.local', password: 'x-password'),
          throwsA(
            isA<AuthFailureException>().having(
              (e) => e.message,
              'message',
              UnconfiguredAuthGateway.message,
            ),
          ),
        );
        await runtime.auth.dispose();
      }
    });

    test('يستعيد الجلسة المحفوظة عند التشغيل', () async {
      gateway.restoreIdentity(
        const AuthIdentity(id: 'u-a', email: 'a@school.local'),
      );
      await DatabaseSessionStore(env.db).write(
        AuthSession(
          const AccountRecord(
            id: 'u-a',
            email: 'a@school.local',
            role: UserRole.owner,
            mustChangePassword: false,
          ),
        ),
      );
      final runtime = await AppRuntime.start(
        app: AppIdentity.admin,
        photosDirectory: photos,
        database: env.db,
        gateway: gateway,
      );
      expect(runtime.auth.current?.accountId, 'u-a');
      expect(runtime.auth.isReady, isTrue);
      await runtime.auth.dispose();
    });

    test('الكتابة تُنسب إلى المستخدم المسجَّل وتُرفض قبل الدخول', () async {
      final runtime = await AppRuntime.start(
        app: AppIdentity.admin,
        photosDirectory: photos,
        database: env.db,
        gateway: gateway,
      );
      Future<void> save() => runtime.writer.save(
        env.db.rooms,
        RoomsCompanion.insert(
          id: 'r1',
          createdAt: 0,
          updatedAt: 0,
          name: 'قاعة',
        ),
        key: {'id': 'r1'},
      );
      await expectLater(save(), throwsA(isA<StateError>()));
      await runtime.auth.signIn(
        email: 'a@school.local',
        password: 'password-a',
      );
      await save();
      final audit = await env.db.select(env.db.auditLog).get();
      expect(audit.single.userId, 'u-a');
      await runtime.auth.dispose();
    });

    test('المزامنة تبدأ بعد الدخول وتتوقف عند الخروج', () async {
      final log = <String>[];
      final runtime = await AppRuntime.start(
        app: AppIdentity.admin,
        photosDirectory: photos,
        database: env.db,
        gateway: gateway,
        syncFactory: (session) =>
            RecordingCoordinator(env.db, log, session.accountId),
      );
      expect(runtime.sync, isNull);
      await runtime.auth.signIn(
        email: 'a@school.local',
        password: 'password-a',
      );
      await Future<void>.delayed(Duration.zero);
      expect(log, ['start:u-a']);
      expect(runtime.sync, isNotNull);
      await runtime.auth.signOut();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['start:u-a', 'stop:u-a']);
      expect(runtime.sync, isNull);
      await runtime.auth.dispose();
    });
  });

  group('DefaultsSeeder', () {
    Future<int> levelCount(AppDatabase db) async =>
        (await db.select(db.levels).get()).length;

    Future<void> until(Future<bool> Function() condition) async {
      for (var i = 0; i < 200; i++) {
        if (await condition()) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        await condition(),
        isTrue,
        reason: 'لم يتحقق الشرط في الوقت المحدد',
      );
    }

    test('الوضع المحلي: المستويات تُضاف فور دخول صاحب المدرسة', () async {
      final runtime = await startTestRuntime(localMode: true);
      addTearDown(runtime.auth.dispose);
      expect(await levelCount(runtime.db), 0);
      await runtime.localGateway!.createFirstOwner(
        email: 'owner@school.com',
        displayName: 'المدير',
        password: 'owner-pass-1',
      );
      await runtime.auth.signIn(
        email: 'owner@school.com',
        password: 'owner-pass-1',
      );
      await until(() async => await levelCount(runtime.db) == 12);
    });

    test(
      'الأفواج المرقَّمة عالمياً تُرقَّم لكل مادة بعد دخول المالك',
      () async {
        final runtime = await startTestRuntime(localMode: true);
        addTearDown(runtime.auth.dispose);
        final db = runtime.db;
        for (final (id, name) in [('s1', 'رياضيات'), ('s2', 'فيزياء')]) {
          await db
              .into(db.subjects)
              .insert(
                SubjectsCompanion.insert(
                  id: id,
                  createdAt: 1,
                  updatedAt: 1,
                  name: name,
                ),
              );
        }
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
        for (final (id, number, subject) in [
          ('g1', 1, 's1'),
          ('g2', 2, 's2'),
          ('g3', 3, 's1'),
        ]) {
          await db
              .into(db.groups)
              .insert(
                GroupsCompanion.insert(
                  id: id,
                  createdAt: number,
                  updatedAt: number,
                  number: number,
                  subjectId: subject,
                  teacherId: 't1',
                ),
              );
        }
        await runtime.localGateway!.createFirstOwner(
          email: 'owner@school.com',
          displayName: 'المدير',
          password: 'owner-pass-1',
        );
        await runtime.auth.signIn(
          email: 'owner@school.com',
          password: 'owner-pass-1',
        );
        Future<Map<String, int>> numbers() async => {
          for (final g in await db.select(db.groups).get()) g.id: g.number,
        };
        await until(() async => (await numbers())['g3'] == 2);
        expect(await numbers(), {'g1': 1, 'g2': 1, 'g3': 2});
      },
    );

    test('مع الخادم: لا إضافة قبل أول مزامنة ناجحة ثم تُضاف', () async {
      final remote = FakeRemote()..offline = true;
      late SyncCoordinator coordinator;
      final runtime = await startTestRuntime(
        gateway: gateway,
        syncFactory: (session) => coordinator = SyncCoordinator(
          env.db,
          SyncEngine(env.db, remote, tables: SyncProfile.forRole(session.role)),
          debounce: const Duration(milliseconds: 5),
          interval: const Duration(hours: 1),
        ),
        database: env.db,
      );
      addTearDown(runtime.dispose);
      await runtime.auth.signIn(
        email: 'a@school.local',
        password: 'password-a',
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(await levelCount(env.db), 0, reason: 'الخادم غير متاح بعد');
      remote.offline = false;
      await coordinator.syncNow();
      await until(() async => await levelCount(env.db) == 12);
    });

    test('غير صاحب المدرسة لا تُضاف له مستويات', () async {
      final runtime = await startTestRuntime(
        accounts: const [
          TestAccount(
            id: 'u-w',
            email: 'w@school.local',
            password: 'password-w',
            role: UserRole.worker,
            entityId: 'w1',
          ),
        ],
        database: env.db,
      );
      addTearDown(runtime.auth.dispose);
      await runtime.auth.signIn(
        email: 'w@school.local',
        password: 'password-w',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await levelCount(env.db), 0);
    });
  });

  group('TrialTransferWatcher', () {
    Future<void> until(Future<bool> Function() condition) async {
      for (var i = 0; i < 200; i++) {
        if (await condition()) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        await condition(),
        isTrue,
        reason: 'لم يتحقق الشرط في الوقت المحدد',
      );
    }

    test('لا محاولة قبل أول مزامنة ناجحة، وتتوقف بعد النجاح', () async {
      final remote = FakeRemote()..offline = true;
      late SyncCoordinator coordinator;
      var attempts = 0;
      final runtime = await startTestRuntime(
        gateway: gateway,
        syncFactory: (session) => coordinator = SyncCoordinator(
          env.db,
          SyncEngine(env.db, remote, tables: SyncProfile.forRole(session.role)),
          debounce: const Duration(milliseconds: 5),
          interval: const Duration(hours: 1),
        ),
        database: env.db,
      );
      addTearDown(runtime.dispose);
      final watcher = TrialTransferWatcher(
        auth: runtime.auth,
        coordinator: () => runtime.sync,
        attempt: () async {
          attempts++;
          return true;
        },
      );
      addTearDown(watcher.dispose);
      await runtime.auth.signIn(
        email: 'a@school.local',
        password: 'password-a',
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(attempts, 0, reason: 'الخادم غير متاح بعد');
      remote.offline = false;
      await coordinator.syncNow();
      await until(() async => attempts == 1);
      await coordinator.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(attempts, 1, reason: 'انتهى الأمر فلا تُعاد المحاولة');
    });

    test('محاولة فاشلة تُعاد بعد المزامنة الناجحة التالية', () async {
      final remote = FakeRemote();
      late SyncCoordinator coordinator;
      var attempts = 0;
      final runtime = await startTestRuntime(
        gateway: gateway,
        syncFactory: (session) => coordinator = SyncCoordinator(
          env.db,
          SyncEngine(env.db, remote, tables: SyncProfile.forRole(session.role)),
          debounce: const Duration(milliseconds: 5),
          interval: const Duration(hours: 1),
        ),
        database: env.db,
      );
      addTearDown(runtime.dispose);
      final watcher = TrialTransferWatcher(
        auth: runtime.auth,
        coordinator: () => runtime.sync,
        attempt: () async {
          attempts++;
          if (attempts == 1) throw StateError('لا اتصال بالدليل');
          return true;
        },
      );
      addTearDown(watcher.dispose);
      await runtime.auth.signIn(
        email: 'a@school.local',
        password: 'password-a',
      );
      await until(() async => runtime.sync != null);
      await coordinator.syncNow();
      await until(() async => attempts >= 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await coordinator.syncNow();
      await until(() async => attempts == 2);
    });

    test('غير صاحب المدرسة لا محاولة', () async {
      var attempts = 0;
      final runtime = await startTestRuntime(
        accounts: const [
          TestAccount(
            id: 'u-w',
            email: 'w@school.local',
            password: 'password-w',
            role: UserRole.worker,
            entityId: 'w1',
          ),
        ],
        database: env.db,
      );
      addTearDown(runtime.auth.dispose);
      final watcher = TrialTransferWatcher(
        auth: runtime.auth,
        coordinator: () => runtime.sync,
        attempt: () async {
          attempts++;
          return true;
        },
      );
      addTearDown(watcher.dispose);
      await runtime.auth.signIn(
        email: 'w@school.local',
        password: 'password-w',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(attempts, 0);
    });
  });

  group('SyncLifecycle', () {
    late AuthService auth;
    late List<String> log;
    late SyncLifecycle lifecycle;

    setUp(() async {
      log = [];
      auth = AuthService(
        gateway: gateway,
        store: DatabaseSessionStore(env.db),
        directories: [LocalAccountDirectory(env.db)],
        writer: () => env.writer,
      );
      lifecycle = SyncLifecycle(
        auth,
        (s) => RecordingCoordinator(env.db, log, s.accountId),
      );
    });

    tearDown(() async {
      await lifecycle.dispose();
      await auth.dispose();
    });

    test('تغيّر الصلاحيات أو الاسم لا يعيد المزامنة', () async {
      await auth.signIn(email: 'a@school.local', password: 'password-a');
      await env.db.customStatement(
        "UPDATE user_accounts SET display_name = 'جديد' WHERE id = 'u-a'",
      );
      await auth.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['start:u-a']);
    });

    test('تبديل الحساب يوقف مزامنة الأول ويبدأ الثاني', () async {
      await auth.signIn(email: 'a@school.local', password: 'password-a');
      await auth.signIn(email: 'b@school.local', password: 'password-b');
      await Future<void>.delayed(Duration.zero);
      expect(log, ['start:u-a', 'stop:u-a', 'start:u-b']);
    });

    test('dispose يوقف المنسّق الحالي', () async {
      await auth.signIn(email: 'a@school.local', password: 'password-a');
      await Future<void>.delayed(Duration.zero);
      await lifecycle.dispose();
      expect(log, ['start:u-a', 'stop:u-a']);
      expect(lifecycle.coordinator, isNull);
    });
  });
}
