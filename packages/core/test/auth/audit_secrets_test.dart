import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fixtures.dart';

void main() {
  test('سجل العمليات وسجل التراجع لا يحملان كلمة سر أي حساب', () async {
    final env = TestEnv();
    addTearDown(env.close);
    await env.teacher();
    final accounts = AccountService(
      env.db,
      env.writer,
      FakeAccountProvisioner(),
    );
    final created = await accounts.create(
      role: UserRole.teacher,
      entityId: 't1',
      displayName: 'كمال بن علي',
      phone: '0770000000',
    );
    final reset = await accounts.resetPassword(created.accountId);
    expect(created.password, isNotEmpty);
    expect(reset.password, isNot(created.password));

    // كلمة السر موجودة فعلاً في الجهاز (رسالتها تنتظر الإرسال)، فالبحث عنها في السجلين له معنى.
    final queued = await env.db.select(env.db.smsQueue).get();
    expect(queued.map((m) => m.message).join(), contains(created.password));

    for (final table in ['audit_log', 'undo_entries']) {
      final rows = await env.db.customSelect('SELECT * FROM $table').get();
      expect(rows, isNotEmpty, reason: table);
      final text = rows.map((row) => '${row.data}').join('\n');
      for (final password in [created.password, reset.password]) {
        expect(text.contains(password), isFalse, reason: table);
      }
      expect(text, isNot(contains('password_hash')), reason: table);
    }
  });
}
