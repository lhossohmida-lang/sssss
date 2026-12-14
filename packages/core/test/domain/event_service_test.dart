import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late EventService events;
  late EventParticipantService participants;
  late EventExpenseService expenses;
  var now = DateTime(2026, 12, 20, 10);

  Matcher fails(String field, String text) => isA<ValidationException>().having(
    (e) => e.errors[field],
    field,
    contains(text),
  );

  Future<String> trip({int fee = 2000, int? capacity, int hold = 48}) =>
      events.save(
        title: 'رحلة إلى تيمقاد',
        startDate: '2027-01-10',
        fee: fee,
        capacity: capacity,
        holdHours: hold,
        published: true,
      );

  setUp(() async {
    env = TestEnv();
    now = DateTime(2026, 12, 20, 10);
    events = EventService(env.db, env.writer, clock: () => now);
    participants = EventParticipantService(
      env.db,
      env.writer,
      clock: () => now,
    );
    expenses = EventExpenseService(env.db, env.writer);
    for (final id in ['s1', 's2', 's3', 's4']) {
      await env.student(id: id);
    }
  });

  tearDown(() => env.close());

  group('الحفظ والتحقق', () {
    test('عنوان فارغ وتاريخ ناقص وحقوق سالبة ومهلة خارج الحد', () async {
      await expectLater(
        events.save(title: ' ', startDate: '2027-01-10', fee: 0),
        throwsA(fails(EventService.fieldTitle, 'عنوان')),
      );
      await expectLater(
        events.save(title: 'x', startDate: '2027-13-40', fee: 0),
        throwsA(fails(EventService.fieldDate, 'تاريخ')),
      );
      await expectLater(
        events.save(title: 'x', startDate: '2027-01-10', fee: -1),
        throwsA(fails(EventService.fieldFee, 'سالبة')),
      );
      await expectLater(
        events.save(
          title: 'x',
          startDate: '2027-01-10',
          fee: 0,
          holdHours: 721,
        ),
        throwsA(fails(EventService.fieldHold, '720')),
      );
      await expectLater(
        events.save(
          title: 'x',
          startDate: '2027-01-10',
          endDate: '2027-01-09',
          fee: 0,
        ),
        throwsA(fails(EventService.fieldDate, 'قبل')),
      );
      await expectLater(
        events.save(
          title: 'x',
          startDate: '2027-01-10',
          fee: 0,
          registrationDeadline: '2027-01-11',
        ),
        throwsA(fails(EventService.fieldDeadline, 'بعد')),
      );
    });

    test(
      'تُحفظ الفعالية مفتوحة بمستوياتها، وتعديل الحقوق لا يمسّ المشاركين',
      () async {
        final id = await events.save(
          title: '  رحلة  ',
          startDate: '2027-01-10',
          fee: 2000,
          levelIds: ['l1', '', 'l2'],
          published: true,
        );
        var event = (await events.find(id))!;
        expect(event.title, 'رحلة');
        expect(event.status, 'open');
        expect(event.published, isTrue);
        expect(EventService.levelIdsOf(event), ['l1', 'l2']);
        expect(event.createdBy, 'u1');

        await participants.addStudents(id, ['s1']);
        await events.save(
          id: id,
          title: 'رحلة',
          startDate: '2027-01-10',
          fee: 2500,
        );
        event = (await events.find(id))!;
        expect(event.fee, 2500);
        final items = await participants.watchParticipants(id).first;
        expect(items.single.feeDue, 2000);
      },
    );

    test('لا تقل السعة عن الحاليين، ولا تُحذف فعالية لها مال', () async {
      final id = await trip();
      await participants.addStudents(id, ['s1', 's2']);
      await expectLater(
        events.save(
          id: id,
          title: 'رحلة',
          startDate: '2027-01-10',
          fee: 2000,
          capacity: 1,
        ),
        throwsA(fails(EventService.fieldCapacity, '2')),
      );
      final p = StableId.eventParticipant(id, 's1');
      await participants.recordPayment(p, 500);
      await expectLater(
        events.remove(id),
        throwsA(fails(EventService.fieldEvent, 'ألغِ')),
      );
      await events.setStatus(id, SchoolEventStatus.cancelled);
      expect((await events.find(id))!.status, 'cancelled');

      final empty = await trip();
      await participants.addStudents(empty, ['s3']);
      await events.remove(empty);
      expect(await events.find(empty), isNull);
    });
  });

  test('الملخص والفائدة بأرقام محسوبة يدوياً', () async {
    final id = await trip(fee: 2000, capacity: 10, hold: 24);
    await participants.addStudents(id, ['s1', 's2', 's3']);
    final p1 = StableId.eventParticipant(id, 's1');
    final p2 = StableId.eventParticipant(id, 's2');
    final p3 = StableId.eventParticipant(id, 's3');
    await participants.recordPayment(p1, 2000);
    await participants.recordPayment(p2, 500);
    await participants.setFeeDue(p3, 1000);
    // s4 مسجّل مؤقتاً من وليّه (كما تكتبه دالة الخادم).
    await env.db
        .into(env.db.eventParticipants)
        .insert(
          EventParticipantsCompanion.insert(
            id: StableId.eventParticipant(id, 's4'),
            createdAt: 1,
            updatedAt: 1,
            eventId: id,
            studentId: 's4',
            status: 'pending',
            source: 'parent',
            expiresAt: Value(now.millisecondsSinceEpoch + 3600000),
            feeDue: 2000,
            holdCount: const Value(1),
          ),
        );
    await expenses.add(
      eventId: id,
      amount: 1200,
      date: '2026-12-20',
      note: 'كراء الحافلة',
    );
    await expenses.add(
      eventId: id,
      amount: 300,
      date: '2026-12-21',
      note: 'تذاكر',
    );

    final summary = (await participants.watchSummary(id).first)!;
    expect(summary.confirmed, 3);
    expect(summary.pendingActive, 1);
    expect(summary.collected, 2500);
    // باقي المؤكدين: 0 + 1500 + 1000؛ والمؤقت 2000.
    expect(summary.outstanding, 2500);
    expect(summary.pendingDue, 2000);
    expect(summary.expectedTotal, 7000);
    expect(summary.expenses, 1500);
    expect(summary.profitNow, 1000);
    expect(summary.profitExpected, 5500);
    expect(summary.seatsLeft, 6);
    expect(summary.paidFully, 1);
    expect(summary.paidPartly, 1);
    expect(summary.unpaid, 2);

    final list = await events.watchAll().first;
    final item = list.single;
    expect(item.confirmed, 3);
    expect(item.pending, 1);
    expect(item.collected, 2500);
    expect(item.expected, 7000);
    expect(item.expenses, 1500);
    expect(item.profit, 1000);

    // بعد المهلة: المؤقت منتهٍ فعلياً ولو لم يُكنس.
    now = now.add(const Duration(hours: 2));
    final later = (await participants.watchSummary(id).first)!;
    expect(later.pendingActive, 0);
    expect(later.expired, 1);
    expect(later.expectedTotal, 5000);
  });

  group('المصاريف', () {
    test('الملاحظة إلزامية والمبلغ موجب', () async {
      final id = await trip();
      await expectLater(
        expenses.add(eventId: id, amount: 100, date: '2026-12-20', note: ' '),
        throwsA(fails(EventExpenseService.fieldNote, 'ملاحظة')),
      );
      await expectLater(
        expenses.add(eventId: id, amount: 0, date: '2026-12-20', note: 'أكل'),
        throwsA(fails(EventExpenseService.fieldAmount, 'مبلغ')),
      );
      final x = await expenses.add(
        eventId: id,
        amount: 400,
        date: '2026-12-20',
        note: 'أكل',
      );
      await expenses.update(x, amount: 450, date: '2026-12-20', note: 'غداء');
      var rows = await expenses.watch(id).first;
      expect(rows.single.amount, 450);
      expect(rows.single.note, 'غداء');
      await expenses.remove(x);
      rows = await expenses.watch(id).first;
      expect(rows, isEmpty);
    });
  });

  test(
    'ما يراه الوليّ: المنشورة الجارية، وما لابنه فيه تسجيل، بحالته الفعلية',
    () async {
      final open = await trip();
      final hidden = await events.save(
        title: 'غير منشورة',
        startDate: '2027-01-05',
        fee: 500,
      );
      final finished = await events.save(
        title: 'انتهت',
        startDate: '2026-12-01',
        fee: 500,
        published: true,
      );
      await events.setStatus(finished, SchoolEventStatus.finished);
      final mine = await events.save(
        title: 'سابقة لابني',
        startDate: '2026-11-01',
        fee: 1000,
        published: true,
      );
      await participants.addStudents(mine, ['s1']);
      await participants.recordPayment(
        StableId.eventParticipant(mine, 's1'),
        400,
      );
      await events.setStatus(mine, SchoolEventStatus.finished);
      // تسجيل مؤقت فاتت مهلته لابن آخر.
      await env.db
          .into(env.db.eventParticipants)
          .insert(
            EventParticipantsCompanion.insert(
              id: StableId.eventParticipant(open, 's2'),
              createdAt: 1,
              updatedAt: 1,
              eventId: open,
              studentId: 's2',
              status: 'pending',
              source: 'parent',
              expiresAt: Value(now.millisecondsSinceEpoch - 1),
              feeDue: 2000,
            ),
          );

      final list = await events.watchForParent(['s1', 's2']).first;
      expect(list.map((e) => e.event.title), [
        'سابقة لابني',
        'رحلة إلى تيمقاد',
      ]);
      expect(list.any((e) => e.event.id == hidden), isFalse);
      expect(list.any((e) => e.event.id == finished), isFalse);
      final past = list.first.children['s1']!;
      expect(past.state, EventParticipantState.confirmed);
      expect(past.paid, 400);
      expect(past.remaining, 600);
      expect(list.last.children['s2']!.state, EventParticipantState.expired);
      // وليّ آخر لا يرى تسجيلات غير أبنائه.
      final other = await events.watchForParent(['s3']).first;
      expect(other.single.children, isEmpty);
      expect(await events.watchForParent(const []).first, hasLength(1));
    },
  );
}
