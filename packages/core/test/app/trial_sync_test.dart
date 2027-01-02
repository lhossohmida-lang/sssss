import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

/// مرحّل في الذاكرة بقواعد دالتي الدليل `trial_sync_push` و`trial_sync_pull` (ترحيل 0010): صف لكل (حساب، جدول، مفتاح)،
/// «آخر تعديل يفوز» (المساوي يستبدل)، ورقم متزايد عام، والدمج ينقل الصفوف إلى الحساب الباقي بأرقام جديدة.
class _Server {
  final Map<String, String> accountOf = {};
  final Map<
    String,
    Map<String, ({Map<String, Object?> data, int updated, int seq})>
  >
  rows = {};
  int _seq = 0;
  bool offline = false;

  void push(String device, List<TrialRelayChange> changes) {
    final account = accountOf[device]!;
    final mine = rows.putIfAbsent(account, () => {});
    for (final change in changes) {
      final key = '${change.table}|${change.key}';
      final old = mine[key];
      if (old != null && change.updatedAt < old.updated) continue;
      mine[key] = (data: change.data, updated: change.updatedAt, seq: ++_seq);
    }
  }

  TrialRelayPage pull(String device, int after, int limit) {
    final account = accountOf[device]!;
    final found =
        (rows[account] ?? {}).entries.where((e) => e.value.seq > after).toList()
          ..sort((a, b) => a.value.seq.compareTo(b.value.seq));
    final page = found.take(limit).toList();
    return TrialRelayPage(
      account: account,
      more: page.length == limit,
      rows: [
        for (final e in page)
          TrialRelayRow(
            table: e.key.split('|').first,
            data: e.value.data,
            seq: e.value.seq,
          ),
      ],
    );
  }

  /// ربط برمز: يبقى حساب [keep] وتنتقل إليه صفوف [gone] وأجهزته.
  void merge(String keep, String gone) {
    final target = rows.putIfAbsent(keep, () => {});
    for (final e in (rows.remove(gone) ?? {}).entries) {
      final old = target[e.key];
      if (old != null && e.value.updated <= old.updated) continue;
      target[e.key] = (
        data: e.value.data,
        updated: e.value.updated,
        seq: ++_seq,
      );
    }
    for (final device in accountOf.keys.toList()) {
      if (accountOf[device] == gone) accountOf[device] = keep;
    }
  }
}

class _Relay implements TrialRelay {
  _Relay(this.server, this.device);

  final _Server server;
  final String device;

  /// ما يحدث على الجهاز والإرسال جارٍ: مرة واحدة.
  Future<void> Function()? during;

  @override
  Future<void> push(List<TrialRelayChange> changes) async {
    final edit = during;
    during = null;
    await edit?.call();
    if (server.offline) {
      throw const RemoteException('offline', permanent: false);
    }
    server.push(device, changes);
  }

  @override
  Future<TrialRelayPage> pull({required int after, required int limit}) async {
    if (server.offline) {
      throw const RemoteException('offline', permanent: false);
    }
    return server.pull(device, after, limit);
  }
}

/// بريد دخول صاحب المدرسة المبني من رقم هاتفه.
final String ownerEmail = LoginCredentials.emailFromIdentifier('0551234567')!;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late _Server server;
  late AppDatabase pc;
  late AppDatabase phone;
  var clock = 1000;

  setUp(() {
    server = _Server()
      ..accountOf['pc'] = 'A'
      ..accountOf['phone'] = 'B';
    pc = AppDatabase(NativeDatabase.memory());
    phone = AppDatabase(NativeDatabase.memory());
    clock = 1000;
  });

  tearDown(() async {
    await pc.close();
    await phone.close();
  });

  TrialSyncEngine engine(AppDatabase db, String device) =>
      TrialSyncEngine(db, _Relay(server, device), clock: () => clock);

  SyncWriter writerOf(AppDatabase db) => SyncWriter(
    db,
    actor: () => const Actor(userId: 'u', userName: 'المالك'),
    clock: () => clock += 10,
  );

  Future<void> addStudent(AppDatabase db, String id, String name) =>
      writerOf(db).save(
        db.students,
        StudentsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          firstName: name,
          lastName: 'التجربة',
          parentPhone: '0550000002',
          qrCode: 'S-$id',
        ),
        key: {'id': id},
      );

  Future<List<String>> names(AppDatabase db) async => [
    for (final s in await (db.select(
      db.students,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get())
      s.firstName,
  ];

  Future<LocalAuthGateway> gateway(AppDatabase db) =>
      LocalAuthGateway.open(db, iterations: 1000, clock: () => clock += 10);

  /// تجربتان بدأتا على الحاسوب والهاتف (لكلٍّ صاحبه وتلاميذه)، ثم رُبط الهاتف بالحاسوب (الأقدم).
  Future<void> twoTrialsThenLink() async {
    await (await gateway(pc)).createFirstOwner(
      email: '0551234567',
      displayName: 'ديكو',
      password: 'pc-pass-1',
    );
    await (await gateway(phone)).createFirstOwner(
      email: '0551234567',
      displayName: 'ديكو',
      password: 'phone-pass-1',
    );
    await addStudent(pc, 's1', 'أحمد');
    await addStudent(phone, 's2', 'سارة');
    server.merge('A', 'B');
  }

  test('بعد الربط يرى الجهازان التلاميذ أنفسهم وما أُضيف قبل الربط', () async {
    await twoTrialsThenLink();
    final pcSync = engine(pc, 'pc');
    final phoneSync = engine(phone, 'phone');

    expect((await pcSync.syncOnce()).error, isNull);
    expect((await phoneSync.syncOnce()).error, isNull);
    await pcSync.syncOnce();

    expect(await names(pc), ['أحمد', 'سارة']);
    expect(await names(phone), ['أحمد', 'سارة']);
    expect(await pcSync.pendingCount(), 0);

    // تلميذ يُضاف على الحاسوب بعد الربط يصل الهاتف.
    await addStudent(pc, 's3', 'ليلى');
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    expect(await names(phone), ['أحمد', 'سارة', 'ليلى']);
  });

  test('آخر تعديل يفوز، والحذف الناعم يصل', () async {
    await twoTrialsThenLink();
    final pcSync = engine(pc, 'pc');
    final phoneSync = engine(phone, 'phone');
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    await pcSync.syncOnce();

    await writerOf(phone).patch(
      phone.students,
      key: {'id': 's1'},
      values: {'first_name': 'أحمد ب'},
    );
    await phoneSync.syncOnce();
    await pcSync.syncOnce();
    expect(await names(pc), ['أحمد ب', 'سارة']);

    await writerOf(pc)
        .patch(pc.students, key: {'id': 's2'}, values: {'deleted_at': 5});
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    final s2 = await (phone.select(
      phone.students,
    )..where((t) => t.id.equals('s2'))).getSingle();
    expect(s2.deletedAt, isNotNull);
  });

  test('الحسابات وكلمات سرها تتزامن، وحسابا المالك برقم واحد يصيران حساب الجهاز الأقدم', () async {
    await twoTrialsThenLink();
    final phoneOwner = await phone.select(phone.userAccounts).getSingle();
    await phone
        .into(phone.deviceSession)
        .insert(
          DeviceSessionCompanion.insert(
            id: const Value(1),
            accountId: phoneOwner.id,
            email: phoneOwner.email,
            role: 'owner',
            savedAt: 1,
          ),
        );
    final pcSync = engine(pc, 'pc');
    final phoneSync = engine(phone, 'phone');
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    await pcSync.syncOnce();

    final pcOwner = await pc.select(pc.userAccounts).getSingle();
    final phoneAccounts = await phone.select(phone.userAccounts).get();
    expect([for (final a in phoneAccounts) a.id], [pcOwner.id]);
    expect(
      (await phone.select(phone.deviceSession).getSingle()).accountId,
      pcOwner.id,
      reason: 'صاحب الهاتف يبقى داخلاً بالحساب الأقدم',
    );

    final onPhone = await gateway(phone);
    final onPc = await gateway(pc);
    expect(
      (await onPhone.signIn(email: ownerEmail, password: 'pc-pass-1')).id,
      pcOwner.id,
    );
    await expectLater(
      onPc.signIn(email: ownerEmail, password: 'phone-pass-1'),
      throwsA(isA<AuthFailureException>()),
    );

    // كلمة سر جديدة على الهاتف تصل الحاسوب.
    await onPhone.setPassword(pcOwner.id, 'new-pass-22');
    await phoneSync.syncOnce();
    await pcSync.syncOnce();
    expect(
      (await onPc.signIn(email: ownerEmail, password: 'new-pass-22')).id,
      pcOwner.id,
    );

    // نُسيت، وكانت قد كُتبت على جهاز ساعته سابقة بيوم: الأخيرة كتابةً تفوز على الجهازين.
    final ahead = await LocalAuthGateway.open(
      pc,
      iterations: 1000,
      clock: () => clock + const Duration(days: 1).inMilliseconds,
    );
    await ahead.setPassword(pcOwner.id, 'forgotten-33');
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    await onPhone.setPassword(pcOwner.id, 'chosen-again-44');
    await phoneSync.syncOnce();
    await pcSync.syncOnce();
    for (final device in [onPc, onPhone]) {
      expect(
        (await device.signIn(
          email: ownerEmail,
          password: 'chosen-again-44',
        )).id,
        pcOwner.id,
      );
    }

    // حساب أستاذ أُنشئ على الحاسوب يدخل على الهاتف بكلمة سره نفسها.
    const teacherId = 'teacher-account';
    await writerOf(pc).save(
      pc.userAccounts,
      UserAccountsCompanion.insert(
        id: teacherId,
        createdAt: clock,
        updatedAt: clock,
        email: LoginCredentials.emailForName('كمال'),
        role: 'teacher',
      ),
      key: {'id': teacherId},
    );
    await onPc.setPassword(teacherId, 'kamal-pass-1');
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    expect(
      (await onPhone.signIn(
        email: LoginCredentials.emailForName('كمال'),
        password: 'kamal-pass-1',
      )).id,
      teacherId,
    );
  });

  test('دمج جديد يغيّر حساب الجهاز: يُسحب كل شيء من أوله', () async {
    await addStudent(pc, 's1', 'أحمد');
    await addStudent(phone, 's2', 'سارة');
    final pcSync = engine(pc, 'pc');
    final phoneSync = engine(phone, 'phone');
    // كلٌّ على حسابه أولاً (قبل الربط على هذا المرحّل) فيتقدّم مؤشر الهاتف.
    await pcSync.syncOnce();
    await phoneSync.syncOnce();
    await addStudent(phone, 's4', 'هدى');
    await phoneSync.syncOnce();
    expect(await names(phone), ['سارة', 'هدى']);

    server.merge('A', 'B');
    await phoneSync.syncOnce();
    expect(await names(phone), ['أحمد', 'سارة', 'هدى']);
    await pcSync.syncOnce();
    expect(await names(pc), ['أحمد', 'سارة', 'هدى']);
  });

  test('تلميذ عُدّل والإرسال جارٍ يصل تعديله بعده', () async {
    await twoTrialsThenLink();
    final relay = _Relay(server, 'pc')
      ..during = () => writerOf(
        pc,
      ).patch(pc.students, key: {'id': 's1'}, values: {'first_name': 'أحمد ب'});
    final pcSync = TrialSyncEngine(pc, relay, clock: () => clock);
    expect((await pcSync.syncOnce()).error, isNull);
    expect(await pcSync.pendingCount(), 0);
    expect(server.rows['A']!['students|s1']!.data['first_name'], 'أحمد ب');
  });

  test('دون إنترنت يبقى الطابور ويُرسل عند العودة', () async {
    await twoTrialsThenLink();
    final pcSync = engine(pc, 'pc');
    server.offline = true;
    final report = await pcSync.syncOnce();
    expect(report.error, isNotNull);
    expect(await pcSync.pendingCount(), greaterThan(0));
    server.offline = false;
    clock += 10 * 60 * 1000;
    expect((await pcSync.syncOnce()).error, isNull);
    expect(await pcSync.pendingCount(), 0);
  });

  test('isEnabled بعد أول جولة فقط', () async {
    expect(await TrialSyncEngine.isEnabled(pc), isFalse);
    await engine(pc, 'pc').syncOnce();
    expect(await TrialSyncEngine.isEnabled(pc), isTrue);
  });

  test('syncTrialDatabase يكمل قاعدة التجربة قبل نقلها', () async {
    final dir = Directory.systemTemp.createTempSync('trial_sync_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/school_admin.sqlite';
    final trial = openAppDatabase(File(path));
    await addStudent(trial, 's1', 'أحمد');
    await engine(trial, 'pc').syncOnce();
    await trial.close();
    // جهاز آخر في الحساب نفسه أضاف تلميذاً.
    server.accountOf['phone'] = 'A';
    await addStudent(phone, 's2', 'سارة');
    await engine(phone, 'phone').syncOnce();

    await syncTrialDatabase(path, _Relay(server, 'pc'));

    final target = AppDatabase(NativeDatabase.memory());
    addTearDown(target.close);
    final result = await TrialTransfer.run(target, trialDatabasePath: path);
    expect(result.outcome, TrialTransferOutcome.transferred);
    expect(await names(target), ['أحمد', 'سارة']);
  });

  test('syncTrialDatabase لا يفعل شيئاً لتجربة لم تُربط', () async {
    final dir = Directory.systemTemp.createTempSync('trial_sync_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/school_admin.sqlite';
    final trial = openAppDatabase(File(path));
    await addStudent(trial, 's1', 'أحمد');
    await trial.close();
    await syncTrialDatabase(path, _Relay(server, 'pc'));
    expect(server.rows, isEmpty);
  });
}
