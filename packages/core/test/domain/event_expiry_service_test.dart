import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late EventExpiryService sweeper;
  const t = 1000000;

  Future<void> participant(
    String id,
    String studentId, {
    required String status,
    int? expiresAt,
  }) => env.db
      .into(env.db.eventParticipants)
      .insert(
        EventParticipantsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          eventId: 'ev',
          studentId: studentId,
          status: status,
          source: 'parent',
          expiresAt: Value(expiresAt),
          feeDue: 1000,
        ),
      );

  Future<void> payment(String participantId, String studentId) => env.db
      .into(env.db.eventPayments)
      .insert(
        EventPaymentsCompanion.insert(
          id: 'pay-$participantId',
          createdAt: 1,
          updatedAt: 1,
          eventId: 'ev',
          participantId: participantId,
          studentId: studentId,
          amount: 300,
          receiptNumber: 'ABC-E00000$studentId',
          paidAt: 1,
          paidBy: 'u1',
        ),
      );

  Future<String> status(String id) async => (await (env.db.select(
    env.db.eventParticipants,
  )..where((p) => p.id.equals(id))).getSingle()).status;

  setUp(() async {
    env = TestEnv();
    sweeper = EventExpiryService(env.db, env.writer);
    for (final id in ['1', '2', '3', '4', '5']) {
      await env.student(id: id);
    }
    await env.db
        .into(env.db.schoolEvents)
        .insert(
          SchoolEventsCompanion.insert(
            id: 'ev',
            createdAt: 1,
            updatedAt: 1,
            title: 'رحلة',
            startDate: '2027-01-10',
            fee: 1000,
            createdBy: 'u1',
          ),
        );
  });

  tearDown(() => env.close());

  test('الكنس ينهي المؤقت الفائت بلا دفعة ويصلح السباق', () async {
    await participant('a', '1', status: 'pending', expiresAt: t - 1);
    await participant('b', '2', status: 'pending', expiresAt: t + 1);
    await participant('c', '3', status: 'pending', expiresAt: t - 1);
    await payment('c', '3');
    // دفعة سُجّلت دون إنترنت قبل الموعد ووصلت بعد أن كنس جهاز آخر الصف.
    await participant('d', '4', status: 'expired', expiresAt: t - 5);
    await payment('d', '4');
    await participant('e', '5', status: 'confirmed');

    expect(await sweeper.sweep(t), 3);
    expect(await status('a'), 'expired');
    expect(await status('b'), 'pending');
    expect(await status('c'), 'confirmed');
    expect(await status('d'), 'confirmed');
    expect(await status('e'), 'confirmed');
    // لا شيء يتغير في كنس ثانٍ.
    expect(await sweeper.sweep(t), 0);
    // يظهر في سجل التراجع مجموعة واحدة.
    final undo = await env.db
        .customSelect(
          'SELECT COUNT(DISTINCT operation_id) AS n FROM undo_entries '
          "WHERE label = 'انتهاء مهل الفعاليات'",
        )
        .getSingle();
    expect(undo.read<int>('n'), 1);
  });
}
