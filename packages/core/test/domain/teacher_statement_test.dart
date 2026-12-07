import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// R22 و10.68: وصل دفع الأستاذ يُظهر حق الأستاذ عن كل تلميذ في الأشهر المغطاة ومجموعه، ولا
/// شيء مما دفعه التلميذ أو أخذه المدير.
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
    expect(statement.students, hasLength(2));
    final shares = [for (final s in statement.students) s.amount];
    expect(shares.every((amount) => amount > 0), isTrue);
    expect(shares, isNot(contains(2000)), reason: 'ما دفعه التلميذ لا يظهر');
    expect(shares.reduce((a, b) => a + b), account.earned);
    expect(statement.teacher, account.earned);
    expect(row.details, isNot(contains('manager')));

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
    // وصل ثم صفحة حق الأستاذ عن كل تلميذ.
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text), hasLength(2));
  });

  test('دفعة قديمة بلا تفصيل', () {
    expect(TeacherStatement.tryParse(null), isNull);
    expect(TeacherStatement.tryParse('x'), isNull);
  });

  test('تفصيل قديم بما دفعه التلاميذ لا يُعرض', () {
    final old = TeacherStatement.tryParse(
      jsonEncode({
        'cycles': [1],
        'students': [
          {'name': 'أحمد', 'amount': 2000},
        ],
        'teacher': 600,
      }),
    )!;
    expect(old.cycles, [1]);
    expect(old.teacher, 600);
    expect(old.students, isEmpty);
  });
}
