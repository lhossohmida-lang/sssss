import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fixtures.dart';

/// الدخول بالاسم (R28–R31).
void main() {
  late TestEnv env;
  late FakeAccountProvisioner provisioner;
  late AccountService accounts;
  late TeacherService teachers;

  setUp(() {
    env = TestEnv();
    provisioner = FakeAccountProvisioner();
    accounts = AccountService(env.db, env.writer, provisioner);
    teachers = TeacherService(env.db, env.writer, accounts);
  });
  tearDown(() => env.close());

  Future<TeacherCreated> add(String name, {String phone = '0550123456'}) =>
      teachers.add(
        name: name,
        phone: phone,
        subjectIds: const {},
        ratePerStudent: 0,
      );

  String? idFor(String typed, String password) {
    final email = LoginCredentials.emailFromIdentifier(typed);
    for (final entry in provisioner.created.entries) {
      final current = provisioner.resets[entry.key] ?? entry.value.password;
      if (entry.value.email == email && current == password) {
        return entry.key;
      }
    }
    return null;
  }

  test('شخصان بنفس كلمة السر ونفس الهاتف: كلٌّ يدخل إلى حسابه (R31)', () async {
    final a = await add('كمال زروقي');
    final b = await add('سعيد مرابط');
    for (final entry in provisioner.created.entries.toList()) {
      await provisioner.resetPassword(
        accountId: entry.key,
        password: 'SAME2345',
      );
    }
    expect(idFor('كمال زروقي', 'SAME2345'), a.account.accountId);
    expect(idFor('  سعيد   مرابط ', 'SAME2345'), b.account.accountId);
    expect(idFor('غريب', 'SAME2345'), isNull);
  });

  test('تعديل الاسم يغيّر اسم الدخول، والاسم القديم يتاح (R28)', () async {
    final a = await add('كمال');
    await teachers.update(
      a.teacher.id,
      name: 'كمال بن علي',
      phone: '0550123456',
      subjectIds: const {},
      ratePerStudent: 0,
    );
    expect(
      (await accounts.findByEmail(LoginCredentials.emailForName('كمال بن علي')))
          ?.id,
      a.account.accountId,
    );
    expect(
      await accounts.findByEmail(LoginCredentials.emailForName('كمال')),
      isNull,
    );
  });

  test(
    'رسالة دخول واحدة لكل حساب: القديمة تُلغى مع كلمة سر جديدة أو تعطيل',
    () async {
      Future<List<String?>> waiting() async => [
        for (final m in await env.db.select(env.db.smsQueue).get())
          if (m.deletedAt == null && m.status == SmsStatus.pending.code)
            m.eventKey?.split(':')[1],
      ];
      final a = await add('كمال');
      final b = await add('سعيد');
      // كما يصل من الخادم بعد 0028: النص ليس في الطابور فلا يُعرف صاحبه منه.
      await env.db.customStatement("UPDATE sms_queue SET message = ''");
      expect(await waiting(), [a.account.accountId, b.account.accountId]);
      await accounts.resetPassword(a.account.accountId);
      expect(await waiting(), [b.account.accountId, a.account.accountId]);
      await accounts.disable(b.account.accountId);
      expect(await waiting(), [a.account.accountId]);
    },
  );

  test('حذف الأستاذ يحرّر اسمه لغيره', () async {
    final a = await add('كمال');
    await teachers.remove(a.teacher.id);
    expect(
      await accounts.findByEmail(LoginCredentials.emailForName('كمال')),
      isNull,
    );
  });

  test('حذف التلميذ يحرّر اسمه فيُسجَّل من جديد', () async {
    final dues = DuesService(env.db, env.writer);
    final students = StudentService(env.db, env.writer, dues);
    await env.db.customStatement(
      'INSERT INTO parents (id, created_at, updated_at, phone, email, name) '
      "VALUES ('p1', 1, 1, '0661234567', 'x', 'ولي')",
    );
    await accounts.create(
      role: UserRole.parent,
      entityId: 'p1',
      displayName: 'أمين علي',
      phone: '0661234567',
    );
    await env.db.customStatement(
      'INSERT INTO students (id, created_at, updated_at, first_name, '
      'last_name, parent_phone, qr_code, parent_account_id) '
      "VALUES ('s1', 1, 1, 'أمين', 'علي', '0661234567', 'S-1', 'p1')",
    );
    expect(await students.remove('s1'), isTrue);
    expect(
      await accounts.findByEmail(LoginCredentials.emailForName('أمين علي')),
      isNull,
    );
  });

  group('تحويل الحسابات القائمة', () {
    Future<void> oldAccount(String id, String role, String entity) =>
        env.db.customStatement(
          'INSERT INTO user_accounts (id, created_at, updated_at, email, role, '
          'entity_id, display_name, must_change_password) '
          "VALUES (?, 1, 1, ?, ?, ?, 'قديم', 0)",
          [id, '055000000${id.length}@school.local', role, entity],
        );

    Future<void> student(String id, String first, String parent) =>
        env.db.customStatement(
          'INSERT INTO students (id, created_at, updated_at, first_name, '
          'last_name, parent_phone, qr_code, parent_account_id) '
          "VALUES (?, 1, 1, ?, 'علي', '0661234567', ?, ?)",
          [id, first, 'S-$id', parent],
        );

    test('غير المحدَّث: يُرفض دون أي تغيير', () async {
      provisioner.nameLoginReady = false;
      await expectLater(
        accounts.convertToNameLogin(),
        throwsA(isA<ValidationException>()),
      );
    });

    test('أستاذ يحتفظ بحسابه، وإخوة بحساب مشترك يأخذ كلٌّ حسابه', () async {
      await env.teacher(id: 't1');
      await env.db.customStatement(
        "UPDATE teachers SET name = 'كمال' WHERE id = 't1'",
      );
      await oldAccount('acc-t', 'teacher', 't1');
      await env.db.customStatement(
        'INSERT INTO parents (id, created_at, updated_at, phone, email, name) '
        "VALUES ('p-old', 1, 1, '0661234567', '0661234567@school.local', "
        "'ادم')",
      );
      await oldAccount('acc-parent', 'parent', 'p-old');
      await student('s1', 'أمين', 'p-old');
      await student('s2', 'سارة', 'p-old');
      // تلميذ سُجِّل بلا وليّ ولا هاتف: لا حساب له ولا يُعدّ متجاوَزاً.
      await env.db.customStatement(
        'INSERT INTO students (id, created_at, updated_at, first_name, '
        "last_name, parent_phone, qr_code) VALUES ('s3', 1, 1, 'نادر', "
        "'علي', '', 'S-s3')",
      );

      final report = await accounts.convertToNameLogin();
      expect(report.staff, ['كمال']);
      expect(report.students.map((s) => s.name), hasLength(2));
      expect(report.skipped, isEmpty);

      final rows = await env.db.select(env.db.userAccounts).get();
      final teacher = rows.singleWhere((a) => a.id == 'acc-t');
      expect(teacher.email, LoginCredentials.emailForName('كمال'));
      expect(
        rows.singleWhere((a) => a.id == 'acc-parent').deletedAt,
        isNotNull,
      );
      final students = await env.db.select(env.db.students).get();
      expect(
        students
            .where((s) => s.id != 's3')
            .map((s) => s.parentAccountId)
            .toSet(),
        hasLength(2),
      );
      expect(students.singleWhere((s) => s.id == 's3').parentAccountId, isNull);

      // إعادة التشغيل لا تغيّر شيئاً.
      final again = await accounts.convertToNameLogin();
      expect(again.staff, isEmpty);
      expect(again.students, isEmpty);
    });
  });
}
