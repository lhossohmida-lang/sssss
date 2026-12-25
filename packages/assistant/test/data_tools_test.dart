import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_assistant/school_assistant.dart';
import 'package:school_core/school_core.dart';

AuthSession owner() => AuthSession(
  const AccountRecord(
    id: 'owner-1',
    email: 'owner@school.local',
    role: UserRole.owner,
  ),
);

AuthSession worker(Map<PermissionModule, List<PermissionAction>> grants) {
  var permissions = WorkerPermissions.none;
  for (final entry in grants.entries) {
    for (final action in entry.value) {
      permissions = permissions.withAction(entry.key, action, allowed: true);
    }
  }
  return AuthSession(
    AccountRecord(
      id: 'worker-1',
      email: 'worker@school.local',
      role: UserRole.worker,
      permissions: permissions,
    ),
  );
}

AuthSession role(UserRole value) => AuthSession(
  AccountRecord(
    id: '${value.name}-1',
    email: '${value.name}@school.local',
    role: value,
  ),
);

void main() {
  late AppDatabase db;
  late SyncWriter writer;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    var next = 0;
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner-1', userName: 'المدير'),
      clock: () => 100,
      idGenerator: () => 'gen-${next++}',
    );
  });

  tearDown(() => db.close());

  AssistantTool tool(String name) =>
      createLocalAssistantTools().singleWhere((t) => t.definition.name == name);

  Future<Map<String, Object?>> run(
    String name,
    AuthSession session,
    Map<String, Object?> arguments,
  ) async {
    final result = await tool(name).execute(
      AssistantContext(
        db: db,
        writer: writer,
        session: session,
        now: DateTime(2026, 11, 14, 10),
      ),
      arguments,
    );
    return Map<String, Object?>.from(result.data! as Map);
  }

  Future<void> student(String id, String first, {bool deleted = false}) => db
      .into(db.students)
      .insert(
        StudentsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          firstName: first,
          lastName: 'بن علي',
          parentPhone: '0550123456',
          qrCode: 'QR-SECRET-$id',
          deletedAt: Value(deleted ? 5 : null),
        ),
      );

  group('التوفر بحسب الدور', () {
    Set<String> names(AuthSession session) => AssistantService(
      session: session,
      db: db,
      writer: writer,
      model: _NoModel(),
      tools: createLocalAssistantTools(),
    ).availableToolNames;

    test('صاحب المدرسة: كل أدوات المعرفة', () {
      expect(
        names(owner()),
        containsAll([
          'school_overview',
          'describe_schema',
          'query_database',
          'app_guide',
          'propose_school_name_change',
        ]),
      );
    });

    test('الأستاذ والوليّ: الدليل فقط من أدوات المعرفة', () {
      for (final user in [role(UserRole.teacher), role(UserRole.parent)]) {
        final available = names(user);
        expect(available, contains('app_guide'));
        for (final blocked in [
          'school_overview',
          'describe_schema',
          'query_database',
          'propose_school_name_change',
        ]) {
          expect(available, isNot(contains(blocked)), reason: blocked);
        }
      }
    });

    test('عامل بصلاحية عرض: يقرأ، ولا يغيّر الاسم إلا بصلاحية الإعدادات', () {
      final viewer = worker({
        PermissionModule.students: [PermissionAction.view],
      });
      expect(
        names(viewer),
        containsAll(['school_overview', 'describe_schema', 'query_database']),
      );
      expect(names(viewer), isNot(contains('propose_school_name_change')));

      final admin = worker({
        PermissionModule.students: [PermissionAction.view],
        PermissionModule.settings: [PermissionAction.edit],
      });
      expect(names(admin), contains('propose_school_name_change'));
    });

    test('عامل بلا أي صلاحية: لا قراءة', () {
      final nobody = worker({});
      expect(names(nobody), isNot(contains('query_database')));
      expect(names(nobody), isNot(contains('school_overview')));
    });
  });

  group('school_overview', () {
    test('يعدّ التلاميذ الأحياء فقط ويجيب سؤال المجموع', () async {
      await student('s1', 'أحمد');
      await student('s2', 'سعاد');
      await student('s3', 'محذوف', deleted: true);

      final result = await run('school_overview', owner(), {});

      expect(result['students'], 2);
      expect(result['today'], '2026-11-14');
      expect(result['unsynced_changes'], 0);
      expect(result['teachers'], 0);
      expect(result['received_today_dzd'], 0);
    });

    test('العامل يرى أقسام صلاحياته فقط', () async {
      await student('s1', 'أحمد');
      final result = await run(
        'school_overview',
        worker({
          PermissionModule.students: [PermissionAction.view],
        }),
        {},
      );
      expect(result['students'], 1);
      expect(result, isNot(contains('received_today_dzd')));
      expect(result, isNot(contains('teachers')));
      expect(result, isNot(contains('teacher_payouts_unpaid_dzd')));
    });
  });

  group('describe_schema', () {
    test('يعدّد الجداول المتاحة بوصفها وعدد صفوفها، ويحجب الحساس', () async {
      await student('s1', 'أحمد');
      final result = await run('describe_schema', owner(), {});
      final tables = (result['tables']! as List).cast<Map<String, Object?>>();
      final byName = {for (final t in tables) t['name']! as String: t};

      expect(byName['students']!['rows'], 1);
      expect(byName['students']!['description'], contains('التلاميذ'));
      expect(byName, contains('payments'));
      expect(byName, contains('staff_debts'), reason: 'للمالك');
      for (final hidden in [
        'user_accounts',
        'local_credentials',
        'outbox',
        'sync_state',
        'device_info',
        'chat_messages',
        'notifications',
      ]) {
        expect(byName, isNot(contains(hidden)), reason: hidden);
      }
      expect('${result['conventions']}', contains('deleted_at'));
      expect('${result['codes']}', contains('present = حاضر'));
    });

    test('أعمدة جدول: دون رمز QR ومعرّفات المصادقة، وبشرح الرموز', () async {
      final result = await run('describe_schema', owner(), {
        'table': 'students',
      });
      final columns = (result['columns']! as List).cast<Map<String, Object?>>();
      final names = columns.map((c) => c['name']).toList();
      expect(names, containsAll(['id', 'first_name', 'parent_phone']));
      expect(names, isNot(contains('qr_code')));
      expect(names, isNot(contains('photo_url')));
      expect(names, isNot(contains('photo_local_path')));
      expect(names, contains('parent_account_id'), reason: 'رابط بالوليّ ظاهر');
    });

    test('العامل لا يرى جدول المدفوعات دون صلاحيته، ولا يطلب أعمدته', () async {
      final viewer = worker({
        PermissionModule.students: [PermissionAction.view],
      });
      final list = await run('describe_schema', viewer, {});
      final names = [
        for (final t in (list['tables']! as List).cast<Map<String, Object?>>())
          t['name'],
      ];
      expect(names, contains('students'));
      expect(names, isNot(contains('payments')));
      expect(names, isNot(contains('staff_debts')));

      final direct = await run('describe_schema', viewer, {
        'table': 'payments',
      });
      expect('${direct['error']}', contains('غير متاح'));
    });
  });

  group('query_database', () {
    test('عدّ وتجميع للقراءة', () async {
      await student('s1', 'أحمد');
      await student('s2', 'أحمد');
      await student('s3', 'سعاد');
      final result = await run('query_database', owner(), {
        'sql':
            'SELECT first_name, COUNT(*) AS n FROM students '
            'WHERE deleted_at IS NULL GROUP BY first_name ORDER BY n DESC',
      });

      expect(result['columns'], ['first_name', 'n']);
      expect(result['row_count'], 2);
      expect(result['truncated'], false);
      final rows = (result['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.first, {'first_name': 'أحمد', 'n': 2});
    });

    test('يرفض الكتابة والحساس برسالة عربية ولا يغيّر شيئاً', () async {
      await student('s1', 'أحمد');
      for (final sql in [
        'DELETE FROM students',
        'SELECT * FROM user_accounts',
        'SELECT qr_code FROM students',
        'SELECT 1; SELECT 2',
      ]) {
        final result = await run('query_database', owner(), {'sql': sql});
        expect(result['error'], isNotNull, reason: sql);
        expect(result, isNot(contains('rows')), reason: sql);
      }
      expect(await db.select(db.students).get(), hasLength(1));
    });

    test('العامل بلا صلاحية المدفوعات لا يقرؤها', () async {
      final result = await run(
        'query_database',
        worker({
          PermissionModule.students: [PermissionAction.view],
        }),
        {'sql': 'SELECT SUM(amount) FROM payments'},
      );
      expect('${result['error']}', contains('payments'));
    });

    test('خطأ SQL يُعاد للنموذج ليصحّح استعلامه', () async {
      final result = await run('query_database', owner(), {
        'sql': 'SELECT no_such_column FROM students',
      });
      expect('${result['error']}', contains('خطأ في الاستعلام'));
    });

    test('سقف الصفوف والاقتطاع وطول القيم', () async {
      for (var i = 0; i < 130; i++) {
        await db
            .into(db.students)
            .insert(
              StudentsCompanion.insert(
                id: 's$i',
                createdAt: 1,
                updatedAt: 1,
                firstName: 'x' * 500,
                lastName: 'ل',
                parentPhone: '0550000000',
                qrCode: 'Q$i',
              ),
            );
      }
      final result = await run('query_database', owner(), {
        'sql': 'SELECT id, first_name FROM students',
      });
      expect(result['truncated'], isTrue);
      expect(result['note'], isNotNull);
      final rows = (result['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.length, lessThanOrEqualTo(ReadOnlySql.maxRows));
      expect((rows.first['first_name']! as String).length, 301);
      expect(jsonEncode(result).length, lessThan(60000));
    });
  });

  group('query_database: ما يصل النموذج', () {
    Future<List<Map<String, Object?>>> rows(
      String sql, {
      AuthSession? session,
    }) async {
      final result = await run('query_database', session ?? owner(), {
        'sql': sql,
      });
      expect(result['error'], isNull, reason: sql);
      return (result['rows']! as List).cast<Map<String, Object?>>();
    }

    Future<void> audit(
      String id,
      String entity, {
      Map<String, Object?>? before,
      Map<String, Object?>? after,
    }) => db
        .into(db.auditLog)
        .insert(
          AuditLogCompanion.insert(
            id: id,
            userId: 'u',
            action: 'update',
            entity: entity,
            entityId: 'x',
            before: Value(before == null ? null : jsonEncode(before)),
            after: Value(after == null ? null : jsonEncode(after)),
            createdAt: 1,
            updatedAt: 1,
          ),
        );

    test(
      'الأعمدة المحجوبة غائبة عن SELECT * أيضاً، ومهما أُعيدت تسميتها',
      () async {
        await student('s1', 'أحمد');
        final all = await rows('SELECT * FROM students');
        expect(all.single.keys, containsAll(['id', 'first_name', 'level_id']));
        for (final hidden in AssistantSchema.hiddenColumns) {
          expect(all.single.keys, isNot(contains(hidden)));
        }
        final names = [for (final key in all.single.keys) 'c$key'].join(', ');
        final renamed = await rows(
          'WITH t($names) AS (SELECT * FROM students) SELECT * FROM t',
        );
        expect('$renamed', isNot(contains('QR-SECRET-s1')));
        final joined = await rows(
          'SELECT a.*, b.* FROM students a JOIN students b ON a.id = b.id',
        );
        expect('$joined', isNot(contains('QR-SECRET-s1')));
      },
    );

    test('جدول غير متاح لا يُقرأ بأي صيغة لاسمه', () async {
      await db
          .into(db.localCredentials)
          .insert(
            LocalCredentialsCompanion.insert(
              accountId: 'a',
              salt: 'salt-value',
              hash: 'hash-value',
              iterations: 1,
              updatedAt: 1,
            ),
          );
      await student('s1', 'أحمد');
      for (final name in [
        'local_credentials',
        '"local_credentials"',
        "'local_credentials'",
        '[local_credentials]',
        '`Local_Credentials`',
        "main.'local_credentials'",
      ]) {
        for (final sql in [
          'SELECT * FROM $name',
          'SELECT * FROM students, $name',
          'SELECT * FROM students LEFT JOIN $name ON 1 = 1',
          'SELECT (SELECT COUNT(*) FROM $name) AS n',
        ]) {
          final result = await run('query_database', owner(), {'sql': sql});
          expect(jsonEncode(result), isNot(contains('-value')), reason: sql);
          expect('${result['rows']}', isNot(contains('n: 1')), reason: sql);
        }
      }
    });

    test('رسائل بيانات الدخول تُعدّ ولا يُقرأ نصها', () async {
      for (final (id, kind) in [
        ('m1', 'account_created'),
        ('m2', 'password_reset'),
        ('m3', 'absence'),
      ]) {
        await db
            .into(db.smsQueue)
            .insert(
              SmsQueueCompanion.insert(
                id: id,
                createdAt: 1,
                updatedAt: 1,
                phone: '+213550000000',
                message: 'نص الرسالة $id',
                kind: Value(kind),
                createdBy: const Value('u'),
              ),
            );
      }
      final found = await rows('SELECT id, message FROM sms_queue ORDER BY id');
      expect(found, hasLength(3));
      expect(found[0]['message'], isNot(contains('m1')));
      expect(found[1]['message'], isNot(contains('m2')));
      expect(found[2]['message'], 'نص الرسالة m3');
      expect(
        await rows("SELECT id FROM sms_queue WHERE message LIKE '%m1%'"),
        isEmpty,
      );
    });

    test(
      'سجل العمليات: بلا رموز البطاقات، ودفتر الديون لصاحب المدرسة',
      () async {
        await audit(
          'a1',
          'students',
          before: {'first_name': 'أحمد', 'qr_code': 'S-HIDDEN'},
          after: {'first_name': 'محمد', 'qr_code': 'S-HIDDEN'},
        );
        await audit('a2', 'staff_debts', after: {'amount': 5000});
        final auditor = worker({
          PermissionModule.audit: [PermissionAction.view],
        });

        final all = await rows('SELECT * FROM audit_log ORDER BY id');
        expect(all, hasLength(2));
        expect('${all.first['before']}', contains('أحمد'));
        expect('${all.first['after']}', contains('محمد'));
        expect('$all', isNot(contains('S-HIDDEN')));

        final seen = await rows(
          'SELECT entity FROM audit_log',
          session: auditor,
        );
        expect(seen, [
          {'entity': 'students'},
        ]);
      },
    );

    test('الربط والتجميع وCTE تعمل على الجداول المتاحة كما كانت', () async {
      await student('s1', 'أحمد');
      await student('s2', 'سعاد');
      expect(
        await rows(
          'WITH named AS (SELECT s.id, s.first_name AS name FROM students s '
          'WHERE s.deleted_at IS NULL) '
          'SELECT n.name, COUNT(p.id) AS paid FROM named n '
          'LEFT JOIN payments p ON p.student_id = n.id '
          'GROUP BY n.id ORDER BY n.name DESC',
        ),
        [
          {'name': 'سعاد', 'paid': 0},
          {'name': 'أحمد', 'paid': 0},
        ],
      );
    });
  });

  group('query_database على ملف القاعدة', () {
    late Directory directory;
    late File file;
    late AppDatabase fileDb;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('assistant_query');
      file = File('${directory.path}/school.sqlite');
      fileDb = openAppDatabase(file);
      await fileDb.batch((batch) {
        batch.insertAll(fileDb.students, [
          for (var i = 0; i < 2000; i++)
            StudentsCompanion.insert(
              id: 's$i',
              createdAt: 1,
              updatedAt: 1,
              firstName: 'أحمد',
              lastName: 'ل',
              parentPhone: '0550000000',
              qrCode: 'Q$i',
            ),
        ]);
      });
    });

    tearDown(() async {
      await fileDb.close();
      await directory.delete(recursive: true);
    });

    Future<Map<String, Object?>> query(String sql, {Duration? timeout}) async {
      final result =
          await createDataAssistantTools(
            queryTimeout: timeout ?? const Duration(seconds: 10),
          ).firstWhere((t) => t.definition.name == 'query_database').execute(
            AssistantContext(
              db: fileDb,
              databaseFile: file,
              writer: writer,
              session: owner(),
              now: DateTime(2026, 11, 14),
            ),
            {'sql': sql},
          );
      return (result.data! as Map).cast<String, Object?>();
    }

    test('يقرأ ما كُتب للتو، بالسقف نفسه', () async {
      final count = await query(
        'SELECT COUNT(*) AS n FROM students WHERE deleted_at IS NULL',
      );
      expect(count['rows'], [
        {'n': 2000},
      ]);
      final many = await query('SELECT id FROM students');
      expect(many['row_count'], ReadOnlySql.maxRows);
      expect(many['truncated'], isTrue);
    });

    test(
      'الثقيل يعود بمهلة يفهمها النموذج، وقاعدة التطبيق حرة في أثنائه',
      () async {
        final answer = query(
          'SELECT COUNT(*) AS n FROM students a, students b, students c',
          timeout: const Duration(milliseconds: 1200),
        );
        await Future<void>.delayed(const Duration(milliseconds: 400));
        final watch = Stopwatch()..start();
        await fileDb.customStatement(
          "UPDATE students SET last_name = 'م' WHERE id = 's1'",
        );
        expect(watch.elapsedMilliseconds, lessThan(700));
        expect('${(await answer)['error']}', contains('استغرق الاستعلام'));
      },
    );

    test('خطأ SQL يصل النموذج باسم العمود الخاطئ', () async {
      final result = await query('SELECT no_such_column FROM students');
      expect('${result['error']}', contains('خطأ في الاستعلام'));
      expect('${result['error']}', contains('no_such_column'));
    });
  });

  group('app_guide', () {
    test('قائمة المواضيع بحسب الدور', () async {
      final staff = await run('app_guide', owner(), {});
      final staffIds = [
        for (final t in (staff['topics']! as List).cast<Map<String, Object?>>())
          t['id'],
      ];
      expect(
        staffIds,
        containsAll(['overview', 'payments', 'payouts', 'codes']),
      );

      final parent = await run('app_guide', role(UserRole.parent), {});
      final parentIds = [
        for (final t
            in (parent['topics']! as List).cast<Map<String, Object?>>())
          t['id'],
      ];
      expect(parentIds, contains('overview'));
      expect(parentIds, contains('attendance'));
      expect(parentIds, isNot(contains('payouts')));
      expect(parentIds, isNot(contains('codes')));
    });

    test('قراءة موضوع، والمجهول يعيد قائمة المواضيع', () async {
      final topic = await run('app_guide', owner(), {'topic': 'payments'});
      expect(topic['title'], 'المدفوعات والمستحقات');
      expect('${topic['text']}', contains('وصل مرقّم'));

      final codes = await run('app_guide', owner(), {'topic': 'codes'});
      expect('${codes['text']}', contains('absent = غائب'));

      final unknown = await run('app_guide', owner(), {'topic': 'zzz'});
      expect('${unknown['error']}', contains('overview'));

      final forbidden = await run('app_guide', role(UserRole.parent), {
        'topic': 'payouts',
      });
      expect(forbidden['error'], isNotNull);
    });
  });

  group('propose_school_name_change', () {
    test('يجهّز مسودة ولا يكتب قبل التأكيد، ثم يغيّر الاسم بعده', () async {
      await SettingsService(
        db,
        writer,
      ).save(const SchoolSettings(schoolName: 'مدرسة النجاح'));
      final before = await tool('propose_school_name_change').execute(
        AssistantContext(
          db: db,
          writer: writer,
          session: owner(),
          now: DateTime(2026, 11, 14),
        ),
        {'new_name': 'مدرسة الأمل'},
      );

      final draft = before.action!;
      expect(draft.title, 'نبدّلو اسم المدرسة؟');
      expect(draft.summary, contains('مدرسة النجاح'));
      expect(draft.summary, contains('مدرسة الأمل'));
      expect(
        (await SettingsService(db, writer).load()).schoolName,
        'مدرسة النجاح',
        reason: 'لا كتابة قبل التأكيد',
      );

      await draft.confirm();
      expect(
        (await SettingsService(db, writer).load()).schoolName,
        'مدرسة الأمل',
      );
    });

    test('ما غيّره جهاز آخر أثناء انتظار التأكيد يبقى', () async {
      final service = SettingsService(db, writer);
      await service.save(
        const SchoolSettings(
          schoolName: 'مدرسة النجاح',
          schoolAddress: 'العنوان القديم',
        ),
      );
      final proposed = await tool('propose_school_name_change').execute(
        AssistantContext(
          db: db,
          writer: writer,
          session: owner(),
          now: DateTime(2026, 11, 14),
        ),
        {'new_name': 'مدرسة الأمل'},
      );
      await service.save(
        (await service.load()).copyWith(
          schoolAddress: 'العنوان الجديد',
          privateClassesEnabled: true,
        ),
      );

      await proposed.action!.confirm();

      final now = await service.load();
      expect(now.schoolName, 'مدرسة الأمل');
      expect(now.schoolAddress, 'العنوان الجديد');
      expect(now.privateClassesEnabled, isTrue);
    });

    test('الاسم نفسه: لا تغيير، وطول غير صالح مرفوض', () async {
      await SettingsService(
        db,
        writer,
      ).save(const SchoolSettings(schoolName: 'مدرسة النجاح'));
      final same = await tool('propose_school_name_change').execute(
        AssistantContext(
          db: db,
          writer: writer,
          session: owner(),
          now: DateTime(2026, 11, 14),
        ),
        {'new_name': 'مدرسة النجاح'},
      );
      expect(same.action, isNull);
      expect((same.data! as Map)['unchanged'], isTrue);

      for (final bad in ['ا', 'ا' * 81]) {
        await expectLater(
          tool('propose_school_name_change').execute(
            AssistantContext(
              db: db,
              writer: writer,
              session: owner(),
              now: DateTime(2026, 11, 14),
            ),
            {'new_name': bad},
          ),
          throwsArgumentError,
        );
      }
    });
  });

  group('الخدمة', () {
    test('خطأ التحقق يصل النموذج بنصه ليصحّح (لا «تعذر» مبهمة)', () async {
      final model = _ScriptedModel([
        const AssistantModelResponse(
          toolCalls: [
            AssistantToolCall(
              id: 'c1',
              name: 'search_students',
              arguments: {'query': 'ا'},
            ),
          ],
        ),
        const AssistantModelResponse(content: 'حاولت'),
      ]);
      final assistant = AssistantService(
        session: owner(),
        db: db,
        writer: writer,
        model: model,
        tools: createLocalAssistantTools(),
      );

      await assistant.ask('كم عدد التلاميذ؟');

      final toolMessage = model.lastMessages.lastWhere((m) => m.role == 'tool');
      expect(toolMessage.content, contains('school_overview'));
      expect(toolMessage.content, isNot(contains('تعذر تنفيذ الأداة')));
    });

    test('سؤال العدد عبر الأدوات: نظرة عامة ثم جواب', () async {
      await student('s1', 'أحمد');
      await student('s2', 'سعاد');
      final model = _ScriptedModel([
        const AssistantModelResponse(
          toolCalls: [
            AssistantToolCall(id: 'c1', name: 'school_overview', arguments: {}),
          ],
        ),
        const AssistantModelResponse(content: 'لديك تلميذان.'),
      ]);
      final assistant = AssistantService(
        session: owner(),
        db: db,
        writer: writer,
        model: model,
        tools: createLocalAssistantTools(),
      );

      final reply = await assistant.ask('ما مجموع التلاميذ؟');

      expect(reply.text, 'لديك تلميذان.');
      final result = jsonDecode(
        model.lastMessages.lastWhere((m) => m.role == 'tool').content!,
      );
      expect((result as Map)['students'], 2);
    });
  });
}

class _NoModel implements AssistantModelClient {
  @override
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  }) => throw StateError('No model call expected');
}

class _ScriptedModel implements AssistantModelClient {
  _ScriptedModel(this.replies);

  final List<AssistantModelResponse> replies;
  List<AssistantMessage> lastMessages = const [];

  @override
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  }) async {
    lastMessages = List.of(messages);
    return replies.removeAt(0);
  }
}
