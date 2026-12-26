import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late EventService events;
  late EventParticipantService participants;
  var now = DateTime(2026, 12, 20, 10);

  Matcher fails(String field, String text) => isA<ValidationException>().having(
    (e) => e.errors[field],
    field,
    contains(text),
  );

  Future<EventParticipantRow> row(String id) => (env.db.select(
    env.db.eventParticipants,
  )..where((p) => p.id.equals(id))).getSingle();

  Future<void> parentHold(String eventId, String studentId, {int hours = 1}) =>
      env.db
          .into(env.db.eventParticipants)
          .insert(
            EventParticipantsCompanion.insert(
              id: StableId.eventParticipant(eventId, studentId),
              createdAt: 1,
              updatedAt: 1,
              eventId: eventId,
              studentId: studentId,
              status: 'pending',
              source: 'parent',
              requestedBy: const Value('p1'),
              expiresAt: Value(
                now.millisecondsSinceEpoch +
                    hours * Duration.millisecondsPerHour,
              ),
              feeDue: 2000,
              holdCount: const Value(1),
            ),
          );

  setUp(() async {
    env = TestEnv();
    now = DateTime(2026, 12, 20, 10);
    events = EventService(env.db, env.writer, clock: () => now);
    participants = EventParticipantService(
      env.db,
      env.writer,
      device: DeviceInfoStore(env.db, random: Random(3)),
      clock: () => now,
    );
    for (final id in ['s1', 's2', 's3']) {
      await env.student(id: id);
    }
  });

  tearDown(() => env.close());

  test('الحالة الفعلية: الدفعة تؤكد دائماً، والمهلة الفائتة تنهي', () {
    const t = 1000;
    expect(
      EventParticipantState.effective(
        status: 'expired',
        expiresAt: 10,
        paid: 1,
        nowMs: t,
      ),
      EventParticipantState.confirmed,
    );
    expect(
      EventParticipantState.effective(
        status: 'pending',
        expiresAt: t,
        paid: 0,
        nowMs: t,
      ),
      EventParticipantState.expired,
    );
    expect(
      EventParticipantState.effective(
        status: 'pending',
        expiresAt: t + 1,
        paid: 0,
        nowMs: t,
      ),
      EventParticipantState.pending,
    );
    expect(
      EventParticipantState.effective(
        status: 'cancelled',
        expiresAt: null,
        paid: 0,
        nowMs: t,
      ),
      EventParticipantState.cancelled,
    );
  });

  test('الإضافة بمعرّف محسوم، والسعة، وإعادة الملغى بصفه نفسه', () async {
    final id = await events.save(
      title: 'رحلة',
      startDate: '2027-01-10',
      fee: 2000,
      capacity: 2,
    );
    expect(await participants.addStudents(id, ['s1', 's1']), 1);
    final p1 = StableId.eventParticipant(id, 's1');
    expect((await row(p1)).status, 'confirmed');
    expect((await row(p1)).feeDue, 2000);
    // الشاغل لا يُضاف مرتين.
    expect(await participants.addStudents(id, ['s1']), 0);
    await expectLater(
      participants.addStudents(id, ['s2', 's3']),
      throwsA(fails(EventParticipantService.fieldCapacity, '1')),
    );
    await participants.cancel(p1);
    expect((await row(p1)).status, 'cancelled');
    expect(await participants.addStudents(id, ['s2', 's3']), 2);
    await expectLater(
      participants.addStudents(id, ['s1']),
      throwsA(fails(EventParticipantService.fieldCapacity, 'اكتملت')),
    );
  });

  test('المدير يضيف تلميذاً سجّله وليّه مؤقتاً: يلتقيان على صف واحد', () async {
    final id = await events.save(
      title: 'رحلة',
      startDate: '2027-01-10',
      fee: 2000,
    );
    await parentHold(id, 's1', hours: -1); // انتهت مهلته
    expect(await participants.addStudents(id, ['s1']), 1);
    final rows = await env.db.select(env.db.eventParticipants).get();
    expect(rows, hasLength(1));
    expect(rows.single.status, 'confirmed');
    expect(rows.single.source, 'parent');
    expect(rows.single.holdCount, 1);
  });

  test('الدفع بوصل -E متسلسل يؤكد المؤقت، والحد هو الباقي', () async {
    final id = await events.save(
      title: 'رحلة',
      startDate: '2027-01-10',
      fee: 2000,
    );
    await parentHold(id, 's1');
    final p = StableId.eventParticipant(id, 's1');
    await expectLater(
      participants.recordPayment(p, 0),
      throwsA(fails(EventParticipantService.fieldAmount, 'المبلغ')),
    );
    await expectLater(
      participants.recordPayment(p, 2500),
      throwsA(fails(EventParticipantService.fieldAmount, '2000')),
    );
    final first = await participants.recordPayment(p, 500);
    expect(first, matches(RegExp(r'^[A-Z]{3}-E000001$')));
    final after = await row(p);
    expect(after.status, 'confirmed');
    expect(after.expiresAt, isNull);
    expect(after.confirmedAt, isNotNull);
    final sms = await env.db.select(env.db.smsQueue).getSingle();
    expect(sms.kind, SmsTemplateKeys.paymentReceipt);
    expect(sms.phone, '+213550123456');
    expect(sms.message, contains('500 دج للتلميذ'));
    expect(sms.message, contains('فعالية رحلة'));
    final second = await participants.recordPayment(p, 1500);
    expect(second, endsWith('-E000002'));
    await expectLater(
      participants.recordPayment(p, 1),
      throwsA(fails(EventParticipantService.fieldAmount, 'كاملة')),
    );
    // الرقم المحذوف يبقى محجوزاً.
    final payments = await participants.watchPayments(id).first;
    await participants.deletePayment(payments.first.payment.id);
    final third = await participants.recordPayment(p, 100);
    expect(third, endsWith('-E000003'));
    final mine = await participants.watchStudentPayments('s1').first;
    expect(mine, hasLength(2));
    expect(mine.first.eventTitle, 'رحلة');
    // الوصل: ما بقي بعد كل دفعة بترتيبها (الثانية دُفعت ثم أُلغيت).
    final receipt = (await participants.receiptOf(first))!;
    expect(receipt.payment.amount, 500);
    expect(receipt.eventTitle, 'رحلة');
    expect(receipt.eventDate, '2027-01-10');
    expect(receipt.remainingAfter, 1500);
    expect((await participants.receiptOf(third))!.remainingAfter, 1400);
    expect(await participants.receiptOf('nope'), isNull);
  });

  test(
    'عامل بلا «تعديل» يسجّل دفعة دون كتابة التأكيد، ويُعرض مؤكداً',
    () async {
      final id = await events.save(
        title: 'رحلة',
        startDate: '2027-01-10',
        fee: 2000,
      );
      await parentHold(id, 's1');
      final p = StableId.eventParticipant(id, 's1');
      await participants.recordPayment(p, 500, confirm: false);
      expect((await row(p)).status, 'pending');
      final items = await participants.watchParticipants(id).first;
      expect(items.single.state, EventParticipantState.confirmed);
      expect(items.single.paid, 500);
    },
  );

  test('التمديد والتخفيض والتأكيد دون دفع', () async {
    final id = await events.save(
      title: 'رحلة',
      startDate: '2027-01-10',
      fee: 2000,
    );
    await parentHold(id, 's1', hours: -2);
    final p = StableId.eventParticipant(id, 's1');
    await participants.extendHold(p, 24);
    var current = await row(p);
    expect(current.status, 'pending');
    expect(
      current.expiresAt,
      now.millisecondsSinceEpoch + 24 * Duration.millisecondsPerHour,
    );
    await expectLater(
      participants.extendHold(p, 0),
      throwsA(fails(EventParticipantService.fieldHours, '720')),
    );
    await participants.recordPayment(p, 800);
    await expectLater(
      participants.setFeeDue(p, 700),
      throwsA(fails(EventParticipantService.fieldAmount, '800')),
    );
    await participants.setFeeDue(p, 800);
    var items = await participants.watchParticipants(id).first;
    expect(items.single.remaining, 0);
    expect(items.single.state, EventParticipantState.confirmed);
    await expectLater(
      participants.extendHold(p, 24),
      throwsA(fails(EventParticipantService.fieldParticipant, 'مؤكد')),
    );

    await parentHold(id, 's2');
    final p2 = StableId.eventParticipant(id, 's2');
    await participants.confirmWithoutPayment(p2);
    current = await row(p2);
    expect(current.status, 'confirmed');
    expect(current.expiresAt, isNull);
    items = await participants.watchParticipants(id).first;
    expect(items.map((i) => i.studentName), everyElement(startsWith('تلميذ')));
    expect(items.first.parentPhone, '0550123456');
  });
}
