import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fake_remote.dart';
import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late PaymentService payments;

  Future<PaymentRow> pay(int amount) => payments.record(
    studentId: 's1',
    type: PaymentType.month,
    groupId: 'g1',
    cycleNumber: 1,
    amount: amount,
  );

  Future<bool> purge(TestEnv e, String id) =>
      e.writer.purge(e.db.payments, key: {'id': id});

  Future<List<PaymentRow>> all(TestEnv e) => e.db.select(e.db.payments).get();

  setUp(() async {
    env = TestEnv();
    final dues = DuesService(env.db, env.writer);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(7)),
    );
    await env.subject();
    await env.teacher();
    await env.group();
    await env.student();
    await env.enroll(id: 'e1', studentId: 's1', price: 2000);
  });
  tearDown(() => env.close());

  group('الحذف النهائي (R27)', () {
    test('يمحو السجل ويترك أثراً وسطراً في سجل العمليات', () async {
      final payment = await pay(500);

      expect(await purge(env, payment.id), isTrue);

      expect(await all(env), isEmpty);
      final trace = (await env.db.select(env.db.deletedRecords).get()).single;
      expect(trace.entity, 'payments');
      expect(trace.targetId, payment.id);
      expect(trace.receiptNumber, payment.receiptNumber);
      expect(trace.deletedBy, 'u1');
      expect(trace.deletedAt, isNull);
      final audit = (await env.db.select(env.db.auditLog).get()).singleWhere(
        (a) => a.action == 'purge',
      );
      expect(audit.userName, 'المدير');
      expect((jsonDecode(audit.before!) as Map)['amount'], 500);
      // لا يُرسل السجل نفسه إلى الخادم، بل أثر حذفه.
      final outbox = await env.db.select(env.db.outbox).get();
      expect(outbox.where((o) => o.targetTable == 'payments'), isEmpty);
      expect(
        outbox.where((o) => o.targetTable == 'deleted_records'),
        hasLength(1),
      );
      expect(await purge(env, payment.id), isFalse);
    });

    test('رقم الوصل المحذوف لا يُعاد استعماله', () async {
      final first = await pay(500);
      await purge(env, first.id);
      final next = await pay(500);
      expect(next.receiptNumber, isNot(first.receiptNumber));
      expect(next.receiptNumber, endsWith('000002'));
    });

    test('التراجع يعيد السجل كما كان ويلغي الأثر', () async {
      final payment = await pay(500);
      final undo = UndoService(env.db, env.writer);
      await env.writer.runUndoGroup('حذف دفعة', () => purge(env, payment.id));

      final result = await undo.undoLatest();

      expect(result.status, UndoWriteStatus.undone);
      final restored = (await all(env)).single;
      expect(restored.id, payment.id);
      expect(restored.amount, 500);
      expect(restored.receiptNumber, payment.receiptNumber);
      final trace = (await env.db.select(env.db.deletedRecords).get()).single;
      expect(trace.deletedAt, isNotNull);
    });

    test('جهاز آخر يمحو السجل بوصول أثره، ولا يعود بسحب متأخر', () async {
      final remote = FakeRemote();
      final other = TestEnv(idPrefix: 'b');
      addTearDown(other.close);
      SyncEngine engine(TestEnv e) => SyncEngine(
        e.db,
        remote,
        tables: SyncProfile.forRole(UserRole.owner),
        clock: () => e.time,
      );
      final payment = await pay(500);
      await engine(env).syncOnce();
      await engine(other).syncOnce();
      expect(await all(other), hasLength(1));

      env.time += 10;
      await purge(env, payment.id);
      // سحب قبل دفع الحذف: لا يعود السجل إلى الجهاز الذي حذفه.
      await engine(env)
          .applyRemoteChange('payments', remote.row('payments', payment.id)!);
      expect(await all(env), isEmpty);
      await engine(env).syncOnce();
      await engine(other).syncOnce();

      expect(await all(other), isEmpty);
    });
  });

  group('ترقية قاعدة من النسخة 11', () {
    test('تُضاف الأعمدة والجدول ولا يضيع سجل', () async {
      final dir = await Directory.systemTemp.createTemp('mig11');
      // آخر ما يُنفَّذ: بعد إغلاق القاعدة.
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/school.sqlite');

      // قاعدة كاملة ثم تُعاد إلى شكلها في النسخة 11.
      var db = AppDatabase(NativeDatabase(file));
      await db.customStatement(
        'INSERT INTO parents (id, created_at, updated_at, name, phone, email) '
        "VALUES ('p1', 1, 1, 'ولي', '0550000000', 'a@x')",
      );
      for (final sql in [
        'ALTER TABLE attendance DROP COLUMN attended_group_id',
        'ALTER TABLE payments DROP COLUMN start_date',
        'ALTER TABLE teacher_payments DROP COLUMN details',
        'DROP TABLE deleted_records',
        'DROP INDEX idx_parents_phone',
        'CREATE UNIQUE INDEX idx_parents_phone ON parents (phone)',
        // ما أضافته النسخة 13.
        'ALTER TABLE parents DROP COLUMN is_guardian',
        'DROP TABLE guardian_students',
        'DROP TABLE activities',
        'DROP TABLE join_requests',
        // ما أضافته النسخة 14.
        for (final table in [
          'school_classes',
          'class_periods',
          'class_students',
          'class_sessions',
          'class_attendance',
          'class_fee_periods',
          'class_fee_payments',
          'teacher_pay_rules',
          'class_teacher_payments',
          'student_notes',
        ])
          'DROP TABLE $table',
        // ما أضافته النسخة 15.
        for (final table in [
          'event_expenses',
          'event_payments',
          'event_participants',
          'school_events',
        ])
          'DROP TABLE $table',
        'PRAGMA user_version = 11',
      ]) {
        await db.customStatement(sql);
      }
      await db.close();

      db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await db.select(db.parents).get(), hasLength(1));
      expect(await db.select(db.deletedRecords).get(), isEmpty);
      expect(await db.select(db.guardianStudents).get(), isEmpty);
      expect(await db.select(db.joinRequests).get(), isEmpty);
      expect(await db.select(db.schoolClasses).get(), isEmpty);
      expect((await db.select(db.parents).get()).single.isGuardian, isNull);
      expect(await db.select(db.payments).get(), isEmpty);
      expect(await db.select(db.attendance).get(), isEmpty);
      expect(await db.select(db.teacherPayments).get(), isEmpty);
      // الهاتف لم يعد فريداً (R29).
      await db.customStatement(
        'INSERT INTO parents (id, created_at, updated_at, name, phone, email) '
        "VALUES ('p2', 1, 1, 'ولي آخر', '0550000000', 'b@x')",
      );
      expect(await db.select(db.parents).get(), hasLength(2));
    });
  });
}
