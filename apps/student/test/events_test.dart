import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';
import 'package:student/screens/events_screen.dart';

import 'home_test.dart' hide main;

/// خادم وهمي لدوال التسجيل المؤقت: يحفظ النداءات ويجيب بما يُضبط له.
class FakeHoldServer {
  final calls = <(String, Map<String, Object?>)>[];

  /// جواب `register_event_hold` و`cancel_event_hold`: نص، أو [EventHoldResult] يُرمى فشلاً.
  Object? reply = 'ok';

  /// الأماكن الباقية؛ `null` كأن الجهاز دون اتصال.
  Map<String, int>? seats = const {};

  /// ما يفعله الخادم قبل الجواب (كإضافة الصف كأن المزامنة جلبته).
  Future<void> Function(String function, Map<String, Object?> params)? onCall;

  Future<Object?> call(String function, Map<String, Object?> params) async {
    calls.add((function, params));
    if (function == 'event_seats_left') {
      if (seats == null) throw const EventHoldFailure(EventHoldResult.offline);
      return seats;
    }
    await onCall?.call(function, params);
    final value = reply;
    if (value is EventHoldResult) throw EventHoldFailure(value);
    return value;
  }

  List<String> get holdCalls => [
    for (final (function, _) in calls)
      if (function != 'event_seats_left') function,
  ];
}

var clock = DateTime(2026, 12, 20, 10);

/// يفتح تطبيق الوليّ بساعة ثابتة وخادم وهمي، ويبذر فعاليتين منشورتين (الرحلة بسعة 30 لمستوى الابنين،
/// والحفل بلا سعة لمستوى آخر) وفعالية غير منشورة لا تظهر.
Future<({AppRuntime runtime, String trip, String party})> openEvents(
  WidgetTester tester,
  FakeHoldServer server, {
  FakePdfPresenter? presenter,
}) async {
  clock = DateTime(2026, 12, 20, 10);
  final runtime = await openParent(
    tester,
    pdfPresenter: presenter,
    overrides: [
      parentEventClockProvider.overrideWithValue(() => clock),
      eventHoldServiceProvider.overrideWithValue(EventHoldService(server.call)),
    ],
  );
  final events = EventService(runtime.db, runtime.writer, clock: () => clock);
  late String trip;
  late String party;
  await runDb(tester, () async {
    trip = await events.save(
      title: 'رحلة إلى الحامة',
      startDate: '2026-12-25',
      location: 'الحامة',
      fee: 2000,
      capacity: 30,
      holdHours: 48,
      levelIds: ['l1'],
      published: true,
    );
    party = await events.save(
      title: 'حفل نهاية الفصل',
      startDate: '2026-12-28',
      fee: 0,
      levelIds: ['l9'],
      published: true,
    );
    await events.save(
      title: 'فعالية قيد الإعداد',
      startDate: '2026-12-29',
      fee: 500,
    );
  });
  server.seats = {trip: 3};
  return (runtime: runtime, trip: trip, party: party);
}

/// تسجيل مؤقت كأن الخادم أضافه ثم جلبته المزامنة.
Future<String> hold(
  AppRuntime runtime,
  String eventId,
  String studentId, {
  Duration left = const Duration(hours: 5, minutes: 12),
  String status = 'pending',
}) async {
  final id = StableId.eventParticipant(eventId, studentId);
  await runtime.db
      .into(runtime.db.eventParticipants)
      .insertOnConflictUpdate(
        EventParticipantsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          eventId: eventId,
          studentId: studentId,
          status: status,
          source: 'parent',
          requestedBy: const Value('p1'),
          expiresAt: Value(clock.add(left).millisecondsSinceEpoch),
          feeDue: 2000,
          holdCount: const Value(1),
        ),
      );
  return id;
}

Future<void> openEventsPage(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('home-events'));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

/// زر الحوار (عنوانه يحمل النص نفسه).
Finder dialogButton(String label) => find
    .descendant(of: find.byType(ClayDialog), matching: find.text(label))
    .last;

Finder snack(String message) =>
    find.descendant(of: find.byType(SnackBar), matching: find.text(message));

void main() {
  appTest('زر «الفعاليات» في الرئيسية يعرض المنشور فقط، بحقوقه وأماكنه', (
    tester,
  ) async {
    final server = FakeHoldServer();
    final ctx = await openEvents(tester, server);

    // الشارة تعدّ الفعاليتين المفتوحتين المنشورتين.
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('2')),
      findsOneWidget,
    );
    await openEventsPage(tester);

    expect(find.text('رحلة إلى الحامة'), findsOneWidget);
    expect(find.text('حفل نهاية الفصل'), findsOneWidget);
    expect(find.text('فعالية قيد الإعداد'), findsNothing);
    expect(find.text('الحقوق ${Money.format(2000)}'), findsOneWidget);
    expect(find.text('مجانية'), findsOneWidget);
    expect(find.text('الأماكن الباقية 3'), findsOneWidget);
    expect(server.calls.first.$1, 'event_seats_left');
    expect(server.calls.first.$2['p_event_ids'], [ctx.trip]);

    // الرحلة لمستوى الابنين فيظهران فيها، والحفل لمستوى آخر فلا يظهر فيه أحد.
    final trip = find.byKey(ValueKey('parent-event-${ctx.trip}'));
    final party = find.byKey(ValueKey('parent-event-${ctx.party}'));
    expect(
      find.descendant(of: trip, matching: find.text('غير مسجّل')),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: party, matching: find.text('غير مسجّل')),
      findsNothing,
    );
  });

  appTest('التسجيل المؤقت: نص الإقرار، ثم الحالة والعدّ التنازلي والإلغاء', (
    tester,
  ) async {
    final server = FakeHoldServer();
    final ctx = await openEvents(tester, server);
    server.onCall = (function, params) async {
      if (function == 'register_event_hold') {
        await hold(ctx.runtime, ctx.trip, 's1');
      } else if (function == 'cancel_event_hold') {
        await ctx.runtime.writer.patch(
          ctx.runtime.db.eventParticipants,
          key: {'id': StableId.eventParticipant(ctx.trip, 's1')},
          values: {'status': 'cancelled'},
        );
      }
    };
    await openEventsPage(tester);

    await tester.tap(find.byKey(ValueKey('register-${ctx.trip}-s1')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'سيُحجز مكان نور في «رحلة إلى الحامة» لمدة 48 ساعة. ادفع حقوق '
        'الفعالية (${Money.format(2000)}) في المدرسة خلال هذه المدة، وإلا '
        'يُحذف اسمه من المجموعة تلقائياً.',
      ),
      findsOneWidget,
    );
    await tester.tap(dialogButton('تسجيل مؤقت'));
    await tester.pumpAndSettle();

    final (function, params) = server.calls.firstWhere(
      (c) => c.$1 == 'register_event_hold',
    );
    expect(function, 'register_event_hold');
    expect(params, {
      'p_event_id': ctx.trip,
      'p_student_id': 's1',
      'p_participant_id': StableId.eventParticipant(ctx.trip, 's1'),
    });
    expect(snack(EventHoldResult.ok.message), findsOneWidget);
    expect(find.textContaining('يبقى 5 س 12 د'), findsOneWidget);
    expect(
      find.textContaining('ادفع ${Money.format(2000)} في المدرسة'),
      findsOneWidget,
    );

    // العدّ التنازلي يتقدّم مع الساعة كل دقيقة.
    clock = clock.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining('يبقى 5 س 10 د'), findsOneWidget);

    // الإلغاء (لم يُدفع شيء).
    await tester.tap(find.byKey(ValueKey('cancel-${ctx.trip}-s1')));
    await tester.pumpAndSettle();
    expect(find.text('إلغاء تسجيل نور المؤقت في «رحلة إلى الحامة»؟'), findsOne);
    await tester.tap(dialogButton('إلغاء التسجيل'));
    await tester.pumpAndSettle();
    expect(server.holdCalls, ['register_event_hold', 'cancel_event_hold']);
    expect(snack(EventHoldResult.cancelled.message), findsOneWidget);
    expect(find.text('أُلغي التسجيل'), findsOneWidget);
    // يمكن التسجيل من جديد.
    expect(find.byKey(ValueKey('register-${ctx.trip}-s1')), findsOneWidget);
  });

  appTest('كل رفض من الخادم يظهر برسالته، ودون اتصال تُخفى الأماكن', (
    tester,
  ) async {
    final server = FakeHoldServer()..seats = null;
    final ctx = await openEvents(tester, server);
    server.seats = null;
    await openEventsPage(tester);
    expect(find.textContaining('الأماكن الباقية'), findsNothing);

    for (final reply in <Object>[
      'full',
      'closed',
      'level',
      'limit',
      'denied',
      'exists',
      EventHoldResult.offline,
      'شيء غريب',
    ]) {
      server.reply = reply;
      await tester.tap(find.byKey(ValueKey('register-${ctx.trip}-s2')));
      await tester.pumpAndSettle();
      await tester.tap(dialogButton('تسجيل مؤقت'));
      await tester.pumpAndSettle();
      final expected = reply is EventHoldResult
          ? reply
          : EventHoldResult.fromCode(reply);
      expect(snack(expected.message), findsOneWidget, reason: '$reply');
    }
    expect(EventHoldResult.fromCode('شيء غريب'), EventHoldResult.unavailable);
  });

  appTest(
    'المؤكد والمنتهي: الحالة، ولا إلغاء بعد الدفع، وإعادة التسجيل بعد الحذف',
    (tester) async {
      final server = FakeHoldServer();
      final ctx = await openEvents(tester, server);
      final participants = EventParticipantService(
        ctx.runtime.db,
        ctx.runtime.writer,
        clock: () => clock,
      );
      await runDb(tester, () async {
        final id = await hold(ctx.runtime, ctx.trip, 's1');
        await participants.recordPayment(id, 500, confirm: false);
        await hold(
          ctx.runtime,
          ctx.trip,
          's2',
          left: const Duration(hours: -1),
        );
      });
      await openEventsPage(tester);

      // دفعة جزئية تثبّت المكان: مؤكد بلا زر إلغاء.
      expect(
        find.text('مؤكد — دُفع ${Money.format(500)} من ${Money.format(2000)}'),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('cancel-${ctx.trip}-s1')), findsNothing);
      expect(find.byKey(ValueKey('register-${ctx.trip}-s1')), findsNothing);
      // فاتت مهلة سمير دون دفع: حُذف ويمكن تسجيله من جديد.
      expect(find.text('انتهت المهلة فحُذف التسجيل'), findsOneWidget);
      expect(find.byKey(ValueKey('register-${ctx.trip}-s2')), findsOneWidget);
    },
  );

  appTest('«حقوق الفعاليات» في المدفوعات: الباقي والدفعات بوصولاتها', (
    tester,
  ) async {
    final server = FakeHoldServer();
    final presenter = FakePdfPresenter();
    final ctx = await openEvents(tester, server, presenter: presenter);
    final participants = EventParticipantService(
      ctx.runtime.db,
      ctx.runtime.writer,
      clock: () => clock,
    );
    late String receipt;
    await runDb(tester, () async {
      final id = await hold(ctx.runtime, ctx.trip, 's1');
      receipt = await participants.recordPayment(id, 500, confirm: false);
    });
    await tester.tap(find.text('المدفوعات').last);
    await tester.pumpAndSettle();
    // ابن بلا فعاليات لا يظهر له القسم؛ نختار نور.
    if (find.byKey(const ValueKey('event-fees')).evaluate().isEmpty) {
      await tester.tap(find.text('نور').first);
      await tester.pumpAndSettle();
    }
    final section = find.byKey(const ValueKey('event-fees'));
    expect(section, findsOneWidget);
    expect(find.text('الباقي ${Money.format(1500)}'), findsOneWidget);

    await tester.tap(find.text('حقوق الفعاليات'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: section, matching: find.text('رحلة إلى الحامة')),
      findsWidgets,
    );
    final payment = find.descendant(
      of: section,
      matching: find.textContaining(receipt),
    );
    expect(payment, findsOneWidget);
    await tester.tap(payment);
    await tester.pumpAndSettle();
    expect(presenter.shown.single.fileName, 'event-receipt-$receipt.pdf');
  });
}
