import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';

/// حساب الوليّ وأبناؤه، وطلبات التسجيل، والمحتوى العام للزائر.
void main() {
  late TestEnv env;
  late FakeAccountProvisioner provisioner;
  late GuardianService guardians;
  late JoinRequestService requests;

  setUp(() async {
    env = TestEnv();
    provisioner = FakeAccountProvisioner();
    final accounts = AccountService(env.db, env.writer, provisioner);
    guardians = GuardianService(env.db, env.writer, accounts);
    final cycles = CycleService(env.db, env.writer);
    requests = JoinRequestService(
      env.db,
      env.writer,
      EnrolmentService(
        env.db,
        env.writer,
        DuesService(env.db, env.writer),
        cycles,
      ),
    );
    await env.subject();
    await env.teacher();
    await env.group(price: 2200);
    await env.student(id: 's1');
    await env.student(id: 's2');
    await env.student(id: 's3');
  });
  tearDown(() => env.close());

  Future<String> createDad(Set<String> children) async {
    await guardians.create(
      name: 'أبو أحمد',
      phone: '0550123456',
      studentIds: children,
    );
    return (await guardians.list()).single.id;
  }

  test('حساب الوليّ يرى أبناءه المربوطين، ولا تتغيّر سجلاتهم', () async {
    final before = await env.db.select(env.db.students).get();
    final dad = await createDad({'s1', 's2'});
    final item = (await guardians.list()).single;
    expect(item.parent.isGuardian, isTrue);
    expect(item.account?.role, UserRole.parent.code);
    expect(item.account?.entityId, dad);
    expect(await env.db.watchChildren(dad).first, hasLength(2));
    expect(await env.db.select(env.db.students).get(), before);

    await guardians.setChildren(dad, {'s2', 's3'});
    expect(
      (await env.db.watchChildren(dad).first).map((s) => s.id),
      unorderedEquals(['s2', 's3']),
    );
    // إعادة ربط من فُكّ تحيي السجل نفسه.
    await guardians.setChildren(dad, {'s1', 's2', 's3'});
    expect(await env.db.select(env.db.guardianStudents).get(), hasLength(3));
  });

  test('اسم الوليّ لا يتكرر مع أي شخص، ولا يأخذه غيره', () async {
    final dad = await createDad(const {});
    expect(await PersonNames.problem(env.db, 'ابو احمد'), contains('وليّ'));
    expect(
      await PersonNames.problem(env.db, 'أبو أحمد', personId: dad),
      isNull,
    );
    final student = (await env.db.select(env.db.students).get()).first;
    await expectLater(
      guardians.update(
        dad,
        name: '${student.firstName} ${student.lastName}',
        phone: '0550123456',
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('حذف حساب الوليّ يعطّل دخوله ويترك الأبناء', () async {
    final dad = await createDad({'s1'});
    await guardians.remove(dad);
    expect(await guardians.list(), isEmpty);
    expect(await env.db.watchChildren(dad).first, isEmpty);
    expect(
      await AccountService(
        env.db,
        env.writer,
        provisioner,
      ).findByEmail(LoginCredentials.emailForName('أبو أحمد')),
      isNull,
    );
    expect(
      (await env.db.select(env.db.students).get()).where(
        (s) => s.deletedAt == null,
      ),
      hasLength(3),
    );
  });

  test('طلب الوليّ يوضع في الفوج بسعره، ولا يتكرر', () async {
    final dad = await createDad({'s1'});
    Future<void> send() => requests.requestForChild(
      parentId: dad,
      studentId: 's1',
      subjectId: 'sub',
    );
    await send();
    await expectLater(send(), throwsA(isA<ValidationException>()));
    var item = (await requests.watch().first).single;
    expect(item.isPending, isTrue);
    expect(item.phone, '0550123456');
    final groups = await requests.groups('sub');
    expect(groups.single.isWaiting, isFalse);
    expect(await requests.remove(item.id), isFalse, reason: 'ينتظر قراراً');

    await requests.placeInGroup(item.id, 'g1');
    item = (await requests.watch(parentId: dad).first).single;
    expect(item.request.status, JoinStatus.accepted);
    expect(item.groupNumber, 1);
    final enrolment = (await env.db.select(env.db.groupStudents).get()).single;
    expect(enrolment.studentId, 's1');
    expect(enrolment.monthlyPrice, 2200);
    await expectLater(send(), throwsA(isA<ValidationException>()));
    await expectLater(
      requests.reject(item.id),
      throwsA(isA<ValidationException>()),
    );
    expect(await requests.remove(item.id), isTrue);
    expect(await requests.watch().first, isEmpty);
  });

  test('طلب بلا فوج مناسب يذهب إلى قائمة الانتظار', () async {
    final dad = await createDad({'s2'});
    await requests.requestForChild(
      parentId: dad,
      studentId: 's2',
      subjectId: 'sub',
    );
    final item = (await requests.watch().first).single;
    await requests.placeInWaitingList(item.id);
    expect(
      (await env.db.select(env.db.waitingEntries).get()).single.studentId,
      's2',
    );
    expect((await env.db.select(env.db.groupStudents).get()), isEmpty);
  });

  test('ابن رُبط بعد أول سحب: يُعاد سحب بياناته القديمة', () async {
    final remote = FakeRemote();
    final device = TestEnv(idPrefix: 'dev');
    addTearDown(device.close);
    Map<String, Object?> row(String id, Map<String, Object?> more) => {
      'id': id,
      'created_at': 1,
      'updated_at': 1,
      'deleted_at': null,
      ...more,
    };
    await remote.upsert('students', [
      row('kid', {
        'first_name': 'ابن',
        'last_name': 'أول',
        'parent_phone': '0550123456',
        'uses_transport': false,
        'transport_price': 0,
        'qr_code': 'S-KID0000001',
        'single_use': false,
      }),
    ]);
    // قبل الربط لا يرى الخادمُ الوليَّ سجلَّ التلميذ.
    var linked = false;
    remote.views['students'] = () => linked ? remote.rows('students') : [];
    final engine = SyncEngine(
      device.db,
      remote,
      tables: SyncProfile.forRole(UserRole.parent),
      clock: () => device.time,
    );
    await remote.upsert('settings', [
      {'key': 'school_name', 'value': 'م', 'updated_at': 1, 'deleted_at': null},
    ]);
    await engine.pullAll();
    // سجل التلميذ مرّ رقمه (كأن غيره من سجلاته سُحب بعده).
    await device.db
        .into(device.db.syncState)
        .insertOnConflictUpdate(
          SyncStateCompanion.insert(
            targetTable: 'students',
            lastPulledAt: const Value(1000),
          ),
        );
    linked = true;
    await remote.upsert('guardian_students', [
      row('l1', {'guardian_id': 'dad', 'student_id': 'kid'}),
    ]);
    final report = await engine.pullAll();
    expect(report.error, isNull);
    expect(await device.db.watchChildren('dad').first, hasLength(1));
  });

  test('المحتوى العام يُقرأ بالمفتاح العام، وطلب الزائر يعيد حالته', () async {
    final bodies = <String, Object?>{};
    final catalog = HttpPublicCatalog(
      const AppConfig(
        supabaseUrl: 'https://x.supabase.co',
        supabaseAnonKey: 'sb_publishable_k',
      ),
      client: MockClient((request) async {
        expect(request.headers['apikey'], 'sb_publishable_k');
        expect(request.headers.containsKey('Authorization'), isFalse);
        final function = request.url.pathSegments.last;
        bodies[function] = jsonDecode(request.body);
        final reply = function == 'public_catalog'
            ? {
                'school': 'النجاح',
                'subjects': [
                  {
                    'id': 'sub',
                    'name': 'رياضيات',
                    'level': 'متوسط',
                    'price_min': 2000,
                    'price_max': 2500,
                  },
                ],
                'groups': [
                  {
                    'subject_id': 'sub',
                    'number': 1,
                    'slots': [
                      {'weekday': 6, 'start': 600, 'end': 690},
                    ],
                  },
                ],
                'activities': [
                  {
                    'id': 'a',
                    'title': 'رحلة',
                    'body': '',
                    'date': null,
                    'image': null,
                  },
                ],
              }
            : 'busy';
        return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
      }),
    );
    final data = await catalog.fetch();
    expect(data.subjects.single.label, 'رياضيات (متوسط)');
    expect(data.groupsOf('sub').single.slots.single.weekday, 6);
    expect(data.activities.single.image, isNull);
    expect(
      await catalog.sendVisitRequest(subjectId: 'sub', phone: '0550123456'),
      VisitRequestResult.busy,
    );
    expect((bodies['submit_visit_request']! as Map)['p_subject_id'], 'sub');
  });

  test('نشاط بلا عنوان مرفوض، والحذف يخفيه', () async {
    final activities = ActivityService(env.db, env.writer);
    expect(
      () => activities.save(title: '  '),
      throwsA(isA<ValidationException>()),
    );
    await activities.save(title: 'دورة صيفية', body: 'في جويلية');
    final item = (await activities.watch().first).single;
    await activities.save(id: item.id, title: 'دورة الصيف');
    expect((await activities.watch().first).single.title, 'دورة الصيف');
    await activities.remove(item.id);
    expect(await activities.watch().first, isEmpty);
  });
}
