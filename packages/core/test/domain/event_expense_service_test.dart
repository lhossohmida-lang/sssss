import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late EventService events;
  late EventParticipantService participants;
  late EventExpenseService expenses;
  final now = DateTime(2026, 12, 20, 10);

  Matcher fails(String field, String text) => isA<ValidationException>().having(
    (e) => e.errors[field],
    field,
    contains(text),
  );

  setUp(() async {
    env = TestEnv();
    events = EventService(env.db, env.writer, clock: () => now);
    participants = EventParticipantService(
      env.db,
      env.writer,
      clock: () => now,
    );
    expenses = EventExpenseService(env.db, env.writer);
    await env.student(id: 's1');
  });

  tearDown(() => env.close());

  test('المبلغ والتاريخ والملاحظة إلزامية', () async {
    final id = await events.save(
      title: 'حفل',
      startDate: '2027-01-10',
      fee: 1000,
    );
    await expectLater(
      expenses.add(eventId: id, amount: 0, date: '2027-01-10', note: 'كراء'),
      throwsA(fails(EventExpenseService.fieldAmount, 'مبلغ')),
    );
    await expectLater(
      expenses.add(eventId: id, amount: 100, date: '2027-02-30', note: 'كراء'),
      throwsA(fails(EventExpenseService.fieldDate, 'تاريخ')),
    );
    await expectLater(
      expenses.add(eventId: id, amount: 100, date: '2027-01-10', note: ' x '),
      throwsA(fails(EventExpenseService.fieldNote, 'ملاحظة')),
    );
    await expectLater(
      expenses.add(
        eventId: id,
        amount: 100,
        date: '2027-01-10',
        note: 'x' * (EventExpenseService.maxNote + 1),
      ),
      throwsA(fails(EventExpenseService.fieldNote, 'أطول')),
    );
    expect(await expenses.watch(id).first, isEmpty);
  });

  test('الإضافة والتعديل والحذف تحرّك الفائدة', () async {
    final id = await events.save(
      title: 'رحلة',
      startDate: '2027-01-10',
      fee: 3000,
    );
    await participants.addStudents(id, ['s1']);
    final p = StableId.eventParticipant(id, 's1');
    await participants.recordPayment(p, 3000);

    final bus = await expenses.add(
      eventId: id,
      amount: 1200,
      date: '2027-01-09',
      note: '  كراء الحافلة  ',
    );
    await expenses.add(
      eventId: id,
      amount: 500,
      date: '2027-01-10',
      note: 'تذاكر الدخول',
    );
    var list = await expenses.watch(id).first;
    expect(list.map((x) => x.note), ['تذاكر الدخول', 'كراء الحافلة']);
    var summary = (await participants.watchSummary(id).first)!;
    expect(summary.expenses, 1700);
    expect(summary.profitNow, 3000 - 1700);

    await expenses.update(
      bus,
      amount: 1500,
      date: '2027-01-09',
      note: 'كراء الحافلة ذهاباً وإياباً',
    );
    summary = (await participants.watchSummary(id).first)!;
    expect(summary.expenses, 2000);
    expect(summary.profitNow, 1000);

    await expenses.remove(bus);
    list = await expenses.watch(id).first;
    expect(list, hasLength(1));
    summary = (await participants.watchSummary(id).first)!;
    expect(summary.profitNow, 2500);
  });

  test('تعديل مصروف غير موجود يُرفض', () async {
    await expectLater(
      expenses.update('nope', amount: 1, date: '2027-01-10', note: 'كراء'),
      throwsA(isA<ValidationException>()),
    );
  });
}
