import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late String trialPath;
  late AppDatabase target;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('trial_transfer_');
    trialPath = '${dir.path}/school_admin.sqlite';
    target = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await target.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// قاعدة تجربة فيها مستوى ومادة وأستاذ بحساب محلي وولي وتلميذ مربوط به وإعداد.
  Future<void> seedTrial() async {
    final trial = openAppDatabase(File(trialPath));
    await trial
        .into(trial.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'l1',
            createdAt: 1,
            updatedAt: 2,
            name: 'سنة أولى',
            stage: 'primary',
            sortOrder: 1,
          ),
        );
    await trial
        .into(trial.subjects)
        .insert(
          SubjectsCompanion.insert(
            id: 'sub1',
            createdAt: 1,
            updatedAt: 2,
            name: 'رياضيات',
            levelId: const Value('l1'),
            monthlyPrice: const Value(2000),
          ),
        );
    await trial
        .into(trial.teachers)
        .insert(
          TeachersCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 2,
            name: 'الأستاذ كمال',
            phone: '0550000001',
            email: 'kamal@school.local',
            qrCode: 'T-AAAAAAAAAA',
            authUserId: const Value('local-account-1'),
          ),
        );
    await trial
        .into(trial.parents)
        .insert(
          ParentsCompanion.insert(
            id: 'p1',
            createdAt: 1,
            updatedAt: 2,
            phone: '0550000002',
            email: 'p1@school.local',
            authUserId: const Value('local-account-2'),
          ),
        );
    await trial
        .into(trial.students)
        .insert(
          StudentsCompanion.insert(
            id: 's1',
            createdAt: 1,
            updatedAt: 2,
            firstName: 'أحمد',
            lastName: 'بن علي',
            parentPhone: '0550000002',
            qrCode: 'S-AAAAAAAAAA',
            levelId: const Value('l1'),
            parentAccountId: const Value('p1'),
          ),
        );
    await trial
        .into(trial.settings)
        .insert(
          SettingsCompanion.insert(
            key: 'school_name',
            value: 'مدرسة التجربة',
            updatedAt: 2,
          ),
        );
    await trial
        .into(trial.settings)
        .insert(
          SettingsCompanion.insert(
            key: 'registration_fee',
            value: '1500',
            updatedAt: 2,
          ),
        );
    await trial.customStatement(
      'INSERT INTO user_accounts (id, created_at, updated_at, email, role, '
      "display_name) VALUES ('u1', 1, 2, 'owner@school.local', 'owner', 'المالك')",
    );
    await trial.customStatement(
      'INSERT INTO user_accounts (id, created_at, updated_at, email, role, '
      'entity_id, display_name) VALUES '
      "('local-account-1', 2, 2, 'kamal@school.local', 'teacher', 't1', 'الأستاذ كمال'), "
      "('local-account-2', 3, 3, 'p1@school.local', 'parent', 'p1', 'وليّ أحمد'), "
      "('local-account-3', 4, 4, 'gone@school.local', 'teacher', 't9', 'محذوف')",
    );
    await trial.customStatement(
      "UPDATE user_accounts SET deleted_at = 5 WHERE id = 'local-account-3'",
    );
    await trial.close();
  }

  Future<List<QueryRow>> outbox() =>
      target.customSelect('SELECT * FROM outbox ORDER BY seq').get();

  test('ينقل كل بيانات المدرسة ويضعها في طابور الإرسال، والحسابات تُنشأ على الخادم', () async {
    await seedTrial();
    await target
        .into(target.settings)
        .insert(
          SettingsCompanion.insert(
            key: 'school_name',
            value: 'مدرسة النور',
            updatedAt: 5,
          ),
        );

    final result = await TrialTransfer.run(
      target,
      trialDatabasePath: trialPath,
    );

    expect(result.outcome, TrialTransferOutcome.transferred);
    // مستوى ومادة ووليّ وأستاذ وتلميذ وإعداد واحد (اسم المدرسة لا يُنقل).
    expect(result.rows, 6);
    final student = await target.select(target.students).getSingle();
    expect(student.firstName, 'أحمد');
    expect(student.levelId, 'l1');
    expect(student.parentAccountId, 'p1', reason: 'الوليّ ينتقل معه');
    final teacher = await target.select(target.teachers).getSingle();
    expect(teacher.name, 'الأستاذ كمال');
    expect(
      teacher.authUserId,
      'local-account-1',
      reason: 'حسابه يُنشأ على الخادم بالمعرّف نفسه',
    );
    final parent = await target.select(target.parents).getSingle();
    expect(parent.phone, '0550000002');
    expect(parent.authUserId, 'local-account-2');
    final settings = {
      for (final row in await target.select(target.settings).get())
        row.key: row.value,
    };
    expect(settings['school_name'], 'مدرسة النور');
    expect(settings['registration_fee'], '1500');
    expect(await target.select(target.userAccounts).get(), isEmpty);
    // حسابا الأستاذ والوليّ (لا المالك ولا المحذوف) ينتظران الإنشاء على الخادم بكلمات سر جديدة.
    final pending = await (target.select(
      target.pendingAccounts,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    expect(
      [for (final a in pending) a.id],
      ['local-account-1', 'local-account-2'],
    );
    expect(pending.first.kind, 'create');
    expect(pending.first.email, 'kamal@school.local');
    expect(pending.first.role, 'teacher');
    expect(pending.first.entityId, 't1');
    expect(pending.first.displayName, 'الأستاذ كمال');
    expect(LoginCredentials.passwordProblem(pending.first.password), isNull);
    expect(pending.last.role, 'parent');

    final queued = await outbox();
    expect(queued.length, 6);
    final byTable = {
      for (final row in queued) row.read<String>('target_table'): row,
    };
    expect(queued.map((r) => r.read<String>('target_table')).toList(), [
      'settings',
      'levels',
      'subjects',
      'parents',
      'teachers',
      'students',
    ], reason: 'الآباء قبل الأبناء');
    final payload = jsonDecode(
      byTable['students']!.read<String>('payload'),
    ) as Map<String, Object?>;
    expect(payload['id'], 's1');
    expect(payload['parent_account_id'], 'p1');
    expect(byTable['settings']!.read<String>('row_id'), 'registration_fee');
    expect(byTable['students']!.read<String>('row_id'), 's1');
  });

  test(
    'الفعاليات ومشاركوها ودفعاتها ومصاريفها تُنقل مع بقية البيانات',
    () async {
      await seedTrial();
      final trial = openAppDatabase(File(trialPath));
      await trial
          .into(trial.schoolEvents)
          .insert(
            SchoolEventsCompanion.insert(
              id: 'ev1',
              createdAt: 1,
              updatedAt: 2,
              title: 'رحلة التجربة',
              startDate: '2027-01-10',
              fee: 1000,
              createdBy: 'u1',
            ),
          );
      await trial
          .into(trial.eventParticipants)
          .insert(
            EventParticipantsCompanion.insert(
              id: 'ep1',
              createdAt: 1,
              updatedAt: 2,
              eventId: 'ev1',
              studentId: 's1',
              status: 'confirmed',
              source: 'admin',
              feeDue: 1000,
            ),
          );
      await trial
          .into(trial.eventPayments)
          .insert(
            EventPaymentsCompanion.insert(
              id: 'ey1',
              createdAt: 1,
              updatedAt: 2,
              eventId: 'ev1',
              participantId: 'ep1',
              studentId: 's1',
              amount: 1000,
              receiptNumber: 'ABC-E000001',
              paidAt: 2,
              paidBy: 'u1',
            ),
          );
      await trial
          .into(trial.eventExpenses)
          .insert(
            EventExpensesCompanion.insert(
              id: 'ex1',
              createdAt: 1,
              updatedAt: 2,
              eventId: 'ev1',
              amount: 300,
              date: '2026-12-20',
              note: 'حافلة',
              createdBy: 'u1',
            ),
          );
      await trial.close();

      final result = await TrialTransfer.run(
        target,
        trialDatabasePath: trialPath,
      );

      expect(result.outcome, TrialTransferOutcome.transferred);
      expect(result.rows, 6 + 4);
      expect(
        (await target.select(target.schoolEvents).getSingle()).title,
        'رحلة التجربة',
      );
      expect(await target.select(target.eventParticipants).get(), hasLength(1));
      expect(await target.select(target.eventPayments).get(), hasLength(1));
      expect(await target.select(target.eventExpenses).get(), hasLength(1));
      final tables = [
        for (final row in await outbox()) row.read<String>('target_table'),
      ];
      expect(tables.sublist(tables.length - 4), [
        'school_events',
        'event_participants',
        'event_payments',
        'event_expenses',
      ]);
    },
  );

  test('لا ينقل إلى مدرسة فيها بيانات', () async {
    await seedTrial();
    await target
        .into(target.rooms)
        .insert(
          RoomsCompanion.insert(
            id: 'r1',
            createdAt: 1,
            updatedAt: 1,
            name: 'قاعة',
          ),
        );
    final result = await TrialTransfer.run(
      target,
      trialDatabasePath: trialPath,
    );
    expect(result.outcome, TrialTransferOutcome.schoolHasData);
    expect(await target.select(target.students).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('بلا ملف تجربة: لا شيء يُنقل', () async {
    final result = await TrialTransfer.run(
      target,
      trialDatabasePath: '${dir.path}/missing.sqlite',
    );
    expect(result.outcome, TrialTransferOutcome.nothingToTransfer);
  });

  test('تجربة بلا بيانات تُحتسب لا شيء يُنقل', () async {
    final trial = openAppDatabase(File(trialPath));
    await trial.close();
    final result = await TrialTransfer.run(
      target,
      trialDatabasePath: trialPath,
    );
    expect(result.outcome, TrialTransferOutcome.nothingToTransfer);
    expect(await outbox(), isEmpty);
  });

  test('الصف المنقول مرتين لا يتكرر (استبدال لا إضافة)', () async {
    await seedTrial();
    await TrialTransfer.run(target, trialDatabasePath: trialPath);
    await target.customStatement('DELETE FROM outbox');
    // مدرسة فيها تلميذ منقول الآن «فيها بيانات»، فلا إعادة نقل.
    final again = await TrialTransfer.run(target, trialDatabasePath: trialPath);
    expect(again.outcome, TrialTransferOutcome.schoolHasData);
    expect((await target.select(target.students).get()).length, 1);
  });

  test('discard يحذف الملف ومرافقاته ويتجاوز غير الموجود', () async {
    await seedTrial();
    File('$trialPath-wal').writeAsStringSync('x');
    await TrialTransfer.discard(trialPath);
    expect(File(trialPath).existsSync(), isFalse);
    expect(File('$trialPath-wal').existsSync(), isFalse);
    await TrialTransfer.discard(trialPath);
  });

  group('transferTrialToSchool', () {
    late MemoryJsonBox box;
    late TrialStore store;
    late _Licenses licenses;
    var imports = 0;
    var outcome = TrialTransferOutcome.transferred;

    setUp(() async {
      box = MemoryJsonBox();
      store = TrialStore(MemoryJsonBox());
      await store.start();
      licenses = _Licenses(
        LicenseInfo(
          kind: LicenseKind.deposit,
          until: DateTime.utc(2030),
          serverNow: DateTime.utc(2026),
        ),
      );
      imports = 0;
      outcome = TrialTransferOutcome.transferred;
    });

    Future<bool> run() => transferTrialToSchool(
      box: box,
      store: store,
      licenses: licenses,
      schoolUrl: 'https://school.supabase.co',
      importTrial: () async {
        imports++;
        return TrialTransferResult(outcome, 7);
      },
    );

    test('مدرسة عربون جديدة: تُنقل البيانات وتُنهى التجربة ويُسجَّل', () async {
      expect(await run(), isTrue);
      expect(imports, 1);
      expect((await store.status()).phase, TrialPhase.ended);
      expect(box.value?['done'], isTrue);
      expect(box.value?['rows'], 7);
      expect(licenses.urls, ['https://school.supabase.co']);
      // مرة واحدة: لا نقل ثانٍ ولا سؤال للدليل.
      expect(await run(), isTrue);
      expect(imports, 1);
      expect(licenses.urls.length, 1);
    });

    test('مدرسة فيها بيانات: تبقى التجربة ولا يُعاد النقل', () async {
      outcome = TrialTransferOutcome.schoolHasData;
      expect(await run(), isTrue);
      expect(box.value?['outcome'], 'schoolHasData');
      expect((await store.status()).phase, TrialPhase.active);
      expect(await run(), isTrue);
      expect(imports, 1);
    });

    test('مدرسة مدفوعة كاملة أو غير مسجَّلة: لا نقل ولا إنهاء', () async {
      licenses.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: DateTime.utc(2026),
      );
      expect(await run(), isTrue);
      licenses.info = null;
      expect(await run(), isTrue);
      expect(imports, 0);
      expect(box.value, isNull);
      expect((await store.status()).phase, TrialPhase.active);
    });

    test('جهاز بلا تجربة أو بناء بلا دليل: لا شيء', () async {
      store = TrialStore(MemoryJsonBox());
      expect(await run(), isTrue);
      expect(imports, 0);
      store = TrialStore(MemoryJsonBox());
      await store.start();
      licenses = _Licenses(null);
      final noDirectory = await transferTrialToSchool(
        box: box,
        store: store,
        licenses: null,
        schoolUrl: 'https://school.supabase.co',
        importTrial: () async => fail('لا نقل'),
      );
      expect(noDirectory, isTrue);
    });

    test('تعذّر سؤال الدليل يرمي ليُعاد لاحقاً ولا يُسجَّل شيء', () async {
      licenses.failure = const DirectoryException(DirectoryFailure.offline);
      await expectLater(run(), throwsA(isA<DirectoryException>()));
      expect(imports, 0);
      expect(box.value, isNull);
      expect((await store.status()).phase, TrialPhase.active);
    });
  });
}

class _Licenses implements LicenseService {
  _Licenses(this.info);

  LicenseInfo? info;
  Object? failure;
  final List<String> urls = [];

  @override
  Future<LicenseInfo?> fetch(String schoolUrl, {String? app}) async {
    urls.add(schoolUrl);
    final failure = this.failure;
    if (failure != null) throw failure;
    return info;
  }
}
