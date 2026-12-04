import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R22: وصل دفع الأستاذ يُظهر ما دفعه كل تلميذ عن الأشهر المغطاة ومجموعه وما أخذه المدير.
void main() {
  late TestEnv env;
  late PaymentService payments;
  late PayoutService payouts;

  setUp(() async {
    env = TestEnv();
    final dues = DuesService(env.db, env.writer);
    final cycles = CycleService(env.db, env.writer);
    final attendance = AttendanceService(env.db, env.writer, cycles, dues);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(7)),
    );
    payouts = PayoutService(env.db, env.writer, dues);
    await env.subject();
    await env.teacher();
    await env.group(sessionsPerCycle: 2);
    await env.slot(id: 'sl-sat', weekday: 6);
    await env.slot(id: 'sl-tue', weekday: 2);
    await env.student();
    await env.student(id: 's2');
    await env.enroll(id: 'e1', studentId: 's1', price: 2000);
    await env.enroll(id: 'e2', studentId: 's2', price: 2000);
    await cycles.topUp('g1', fromDate: '2026-11-14');
    for (final session in await cycles.cycleSessions('g1', 1)) {
      for (final id in ['s1', 's2']) {
        await attendance.mark(
          sessionId: session.id,
          studentId: id,
          status: AttendanceStatus.present,
        );
      }
    }
    for (final (id, amount) in [('s1', 2000), ('s2', 1000)]) {
      await payments.record(
        studentId: id,
        type: PaymentType.month,
        groupId: 'g1',
        cycleNumber: 1,
        amount: amount,
      );
    }
  });
  tearDown(() => env.close());

  test('التفصيل يُحفظ مع الدفعة ويظهر في الوصل', () async {
    final account = await payouts.teacherAccount('g1');
    final row = await payouts.payTeacher(
      groupId: 'g1',
      amount: account.remaining,
      receiptPrefix: 'A',
    );
    final statement = TeacherStatement.tryParse(row.details)!;
    expect(statement.cycles, [1]);
    expect([for (final s in statement.students) s.amount]..sort(), [
      1000,
      2000,
    ]);
    expect(statement.total, 3000);
    expect(statement.teacher, account.earned);
    expect(statement.manager, 3000 - account.earned);

    final bytes = await ReceiptPdf.build(
      ReceiptData.teacher(
        schoolName: 'مدرسة النجاح',
        receiptNumber: row.receiptNumber,
        dateText: '2026-11-18',
        teacherName: 'أستاذ',
        description: 'رياضيات · الفوج 1',
        amount: row.amount,
        remainingAfter: 0,
        paidByName: 'المدير',
        statement: statement,
      ),
      fontData: File('../ui/assets/fonts/Cairo.ttf').readAsBytesSync(),
    );
    final text = latin1.decode(bytes, allowInvalid: true);
    // وصل ثم صفحة ما دفعه التلاميذ.
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text), hasLength(2));
  });

  test('دفعة قديمة بلا تفصيل', () {
    expect(TeacherStatement.tryParse(null), isNull);
    expect(TeacherStatement.tryParse('x'), isNull);
  });
}
