import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'groups_screens_test.dart' hide main;
import 'support/groups_nav.dart';

const _card = ValueKey('course-hours');

TestAccount _worker(String permissions) => TestAccount(
  id: 'u-hours',
  email: 'hours@school.local',
  password: 'hours-pass-1',
  role: UserRole.worker,
  entityId: 'w9',
  displayName: 'عامل الساعات',
  permissions: permissions,
);

/// فوج أستاذه بـ800 دج للساعة، حصصه السبت 14:00–15:30 ابتداءً من 2026-11-07، انعقدت كلها، وفيه تلميذ.
Future<(AppRuntime, List<SessionRow>)> _openCourse(
  WidgetTester tester, {
  TestAccount account = owner,
  int sessions = 2,
  int hourlyRate = 800,
  GroupPayModel payModel = GroupPayModel.perHour,
  Future<void> Function(AppDatabase db, GroupRow group)? seed,
}) async {
  final runtime = await openGroups(tester, account: account);
  tester.view.physicalSize = const Size(420, 2400);
  final db = runtime.db;
  final rows = await runDb(tester, () async {
    final group =
        await GroupService(
          db,
          runtime.writer,
          ScheduleService(db),
          CycleService(db, runtime.writer),
        ).create(
          subjectId: 'math',
          teacherId: 't1',
          slots: const [
            GroupSlotInput(weekday: 6, startMinutes: 840, endMinutes: 930),
          ],
          startDate: '2026-11-07',
          sessionsPerCycle: sessions,
          monthlyPrice: 9000,
          ratePerStudent: payModel == GroupPayModel.perHour ? null : 500,
          payModel: payModel,
          hourlyRate: payModel == GroupPayModel.perHour ? hourlyRate : null,
        );
    await db
        .update(db.sessions)
        .write(const SessionsCompanion(closedAt: Value(5)));
    await db
        .into(db.students)
        .insert(
          StudentsCompanion.insert(
            id: 's1',
            createdAt: 1,
            updatedAt: 1,
            firstName: 'سمير',
            lastName: 'بن علي',
            parentPhone: '0550123456',
            qrCode: 'S-s1',
          ),
        );
    await db
        .into(db.groupStudents)
        .insert(
          GroupStudentsCompanion.insert(
            id: 'gs1',
            createdAt: 1,
            updatedAt: 1,
            groupId: group.id,
            studentId: 's1',
            joinedAt: 1,
            monthlyPrice: 9000,
          ),
        );
    await seed?.call(db, group);
    return (db.select(
      db.sessions,
    )..orderBy([(s) => OrderingTerm(expression: s.date)])).get();
  });
  await openGroupList(tester);
  await tester.tap(find.textContaining('فوج 1'));
  await tester.pumpAndSettle();
  return (runtime, rows);
}

Finder _line(String sessionId) =>
    find.byKey(ValueKey('course-hours-$sessionId'));

Finder _in(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.textContaining(text));

Future<void> _tapLine(WidgetTester tester, String sessionId) async {
  await tester.ensureVisible(_line(sessionId));
  await tester.tap(_line(sessionId));
  await tester.pumpAndSettle();
}

/// يفتح منتقي [key] ويختار [hour]:[minute] (أو الساعة وحدها) ويؤكّد.
Future<void> _setTime(
  WidgetTester tester,
  String key,
  String hour, [
  String? minute,
]) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await pick(tester, 'الساعة', hour);
  if (minute != null) await pick(tester, 'الدقيقة', minute);
  await tester.tap(find.widgetWithText(ClayButton, 'تأكيد'));
  await tester.pumpAndSettle();
}

void main() {
  appTest(
    'حصص الدورة بأوقاتها ومبالغها، وتسجيل وقت حصة يصل إلى الخلاص والوصل',
    (tester) async {
      final (runtime, sessions) = await _openCourse(tester);
      final db = runtime.db;
      final [first, second] = sessions;
      final card = find.byKey(_card);
      expect(card, findsOneWidget);
      expect(_in(_line(first.id), 'السبت 07/11'), findsOneWidget);
      expect(_in(_line(first.id), '14:00–15:30'), findsOneWidget);
      expect(_in(_line(first.id), '1 سا 30 د · كما بُرمجت'), findsOneWidget);
      expect(_in(_line(first.id), Money.format(1200)), findsOneWidget);
      expect(_in(card, Money.format(2400)), findsOneWidget);

      await _tapLine(tester, second.id);
      expect(find.text('السبت 14/11 · مبرمجة 14:00–15:30'), findsOneWidget);
      // الحصة ليست من اليوم: لا «الآن».
      expect(find.text('الآن'), findsNothing);
      expect(find.text('كما هو مبرمج'), findsNothing);
      await _setTime(tester, 'session-start', '14', '10');
      await _setTime(tester, 'session-end', '16', '10');
      expect(
        find.text('المدة 2 سا · حق الأستاذ ${Money.format(1600)}'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('session-time-save')));
      await tester.pumpAndSettle();
      expect(find.byType(ClayDialog), findsNothing);
      expect(find.text('سُجّل وقت حصة السبت 14/11'), findsOneWidget);

      final saved = await runDb(
        tester,
        () => (db.select(
          db.sessions,
        )..where((s) => s.id.equals(second.id))).getSingle(),
      );
      expect((saved.actualStartMinutes, saved.actualEndMinutes), (850, 970));
      expect((saved.startMinutes, saved.endMinutes), (840, 930));
      expect(_in(_line(second.id), '14:10–16:10'), findsOneWidget);
      expect(_in(_line(second.id), '2 سا · وقت مسجَّل'), findsOneWidget);
      // 3 سا 30 د × 800 = 2800، ومثله في «مال الفوج».
      final total = find.byKey(const ValueKey('course-hours-total'));
      expect(_in(total, '3 سا 30 د'), findsOneWidget);
      expect(
        find.descendant(of: total, matching: find.text(Money.format(800))),
        findsOneWidget,
      );
      expect(_in(total, Money.format(2800)), findsOneWidget);
      expect(find.byKey(const ValueKey('course-hours-rounded')), findsNothing);
      expect(find.text(Money.format(2800)), findsWidgets);

      // الرقم نفسه في حساب الأستاذ وخلاصته ووصله.
      await runDb(tester, () async {
        final payouts = PayoutService(
          db,
          runtime.writer,
          DuesService(db, runtime.writer),
        );
        final group = await db.select(db.groups).getSingle();
        expect((await payouts.teacherAccount(group.id)).earned, 2800);
        final payout = await payouts.createCyclePayout(group.id, 1);
        expect(payout.amount, 2800);
        final detail = await PayoutQueries(db, payouts).detail(payout.id);
        expect(detail!.lines.last.name, contains('14:10–16:10'));
        final payment = await payouts.payTeacher(
          groupId: group.id,
          amount: 2800,
          receiptPrefix: 'A',
        );
        expect(TeacherStatement.tryParse(payment.details)!.teacher, 2800);
      });

      // والرجوع إلى المبرمج من النافذة نفسها.
      await _tapLine(tester, second.id);
      await tester.tap(find.byKey(const ValueKey('session-time-programmed')));
      await tester.pumpAndSettle();
      expect(_in(_line(second.id), '1 سا 30 د · كما بُرمجت'), findsOneWidget);
      expect(_in(total, Money.format(2400)), findsOneWidget);
    },
  );

  appTest('«دفع الأستاذ» في فوج الدورة يقول إن حقه من الساعات', (tester) async {
    await _openCourse(tester);
    final button = find.widgetWithText(ClayButton, 'دفع الأستاذ');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('يُحسب له أجر ساعات الحصص المنعقدة.'), findsOneWidget);
    expect(find.textContaining('دُفعت وحضرها التلميذ'), findsNothing);
  });

  appTest('نهاية قبل البداية: لا حفظ', (tester) async {
    final (_, sessions) = await _openCourse(tester);
    await _tapLine(tester, sessions.first.id);
    await _setTime(tester, 'session-end', '13');
    expect(
      find.text('وقت النهاية يجب أن يكون بعد وقت البداية'),
      findsOneWidget,
    );
    final save = tester.widget<ClayButton>(
      find.byKey(const ValueKey('session-time-save')),
    );
    expect(save.enabled, isFalse);
  });

  appTest('حصة اليوم: «الآن» يملأ وقتها، وتُحسب متى سُجّل', (tester) async {
    final today = DateKey.of(DateTime.now());
    final (runtime, _) = await _openCourse(
      tester,
      seed: (db, group) => db
          .into(db.sessions)
          .insert(
            SessionsCompanion.insert(
              id: 'today',
              createdAt: 1,
              updatedAt: 1,
              groupId: group.id,
              cycleNumber: 1,
              date: today,
              startMinutes: 0,
              endMinutes: 1439,
            ),
          ),
    );
    expect(_in(_line('today'), 'تُحسب حين تنتهي الحصة'), findsOneWidget);
    expect(_in(_line('today'), '—'), findsOneWidget);
    await _tapLine(tester, 'today');
    expect(find.text('الآن'), findsNWidgets(2));
    final before = DateKey.minutesOf(DateTime.now());
    await tester.tap(find.byKey(const ValueKey('session-start-now')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('session-time-save')));
    await tester.pumpAndSettle();
    final saved = await runDb(
      tester,
      () => (runtime.db.select(
        runtime.db.sessions,
      )..where((s) => s.id.equals('today'))).getSingle(),
    );
    expect(saved.actualStartMinutes, inInclusiveRange(before, before + 1));
    expect(saved.actualEndMinutes, 1439);
    expect(_in(_line('today'), 'وقت مسجَّل'), findsOneWidget);
  });

  appTest('دورة طويلة: آخر حصصها، ثم كلها عند الطلب', (tester) async {
    final (_, sessions) = await _openCourse(tester, sessions: 6);
    expect(_line(sessions.last.id), findsOneWidget);
    expect(_line(sessions[3].id), findsOneWidget);
    expect(_line(sessions.first.id), findsNothing);
    // المجموع لكل الحصص لا لما يظهر منها.
    expect(
      _in(find.byKey(const ValueKey('course-hours-total')), Money.format(7200)),
      findsOneWidget,
    );
    await tester.tap(find.text('عرض كل الحصص (6)'));
    await tester.pumpAndSettle();
    expect(_line(sessions.first.id), findsOneWidget);
  });

  appTest('مبلغ مقرَّب: تقول البطاقة لماذا يختلف المجموع', (tester) async {
    await _openCourse(
      tester,
      seed: (db, group) => db
          .update(db.sessions)
          .write(
            const SessionsCompanion(
              actualStartMinutes: Value(840),
              actualEndMinutes: Value(940),
            ),
          ),
    );
    final total = find.byKey(const ValueKey('course-hours-total'));
    expect(_in(total, Money.format(2660)), findsOneWidget);
    expect(find.byKey(const ValueKey('course-hours-rounded')), findsOneWidget);
  });

  appTest('فوج الشهر العادي بلا بطاقة ساعات', (tester) async {
    await _openCourse(tester, payModel: GroupPayModel.perStudent);
    expect(find.text('مال الفوج في الدورة 1'), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
  });

  appTest('من لا يرى الخلاص لا يرى الساعات', (tester) async {
    await _openCourse(
      tester,
      account: _worker('{"groups":["view","edit"],"attendance":["view"]}'),
    );
    expect(find.text('الفوج 1'), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
  });

  appTest('من لا يعدّل الأفواج يرى الساعات ولا يغيّرها', (tester) async {
    final (_, sessions) = await _openCourse(
      tester,
      account: _worker('{"groups":["view"],"payouts":["view"]}'),
    );
    expect(find.byKey(_card), findsOneWidget);
    expect(find.textContaining('اضغط حصة'), findsNothing);
    await _tapLine(tester, sessions.first.id);
    expect(find.byType(ClayDialog), findsNothing);
  });

  appTest(
    'من إنشاء فوج الدورة بسعر الساعة إلى خلاص أستاذه بالأوقات المسجَّلة',
    (tester) async {
      final runtime = await openGroups(tester);
      final db = runtime.db;
      await openForm(tester);
      await fillBasics(tester);
      await pick(tester, 'نوع خلاص الأستاذ', 'بالساعة (فوج دورة)');
      await typeIn(tester, 'أجر الأستاذ للساعة (دج)', '800');
      await typeIn(tester, 'سعر الدورة كاملة للتلميذ (دج)', '9000');
      await typeIn(tester, 'عدد حصص الدورة كاملة', '2');
      await submit(tester);
      expect(find.text('الفوج 1'), findsOneWidget);
      expect(
        find.textContaining('أجر الأستاذ للساعة: ${Money.format(800)}'),
        findsOneWidget,
      );
      final card = find.byKey(_card);
      final total = find.byKey(const ValueKey('course-hours-total'));
      expect(card, findsOneWidget);

      // تمضي الأيام: الحصتان في 7 و14 نوفمبر من 10:00 إلى 11:30، وتنتهي الأولى.
      final attendance = AttendanceService(
        db,
        runtime.writer,
        CycleService(db, runtime.writer),
        DuesService(db, runtime.writer),
      );
      final [first, second] = await runDb(tester, () async {
        final rows = await (db.select(
          db.sessions,
        )..orderBy([(s) => OrderingTerm(expression: s.date)])).get();
        for (final (i, date) in ['2026-11-07', '2026-11-14'].indexed) {
          await (db.update(db.sessions)..where((s) => s.id.equals(rows[i].id)))
              .write(SessionsCompanion(date: Value(date)));
        }
        await attendance.closeDueSessions(DateTime(2026, 11, 8));
        return [for (final row in rows) row.id];
      });
      await tester.pumpAndSettle();
      expect(_in(total, Money.format(1200)), findsOneWidget);

      await _tapLine(tester, first);
      await _setTime(tester, 'session-end', '12');
      await tester.tap(find.byKey(const ValueKey('session-time-save')));
      await tester.pumpAndSettle();
      expect(_in(_line(first), '10:00–12:30'), findsOneWidget);
      expect(_in(total, Money.format(2000)), findsOneWidget);

      // تنتهي الثانية فتكتمل الدورة ويُنشأ خلاصها، ثم يُصحَّح وقتها.
      Future<List<TeacherPayoutRow>> payouts() =>
          runDb(tester, () => db.select(db.teacherPayouts).get());
      await runDb(
        tester,
        () => attendance.closeDueSessions(DateTime(2026, 11, 15)),
      );
      await tester.pumpAndSettle();
      expect((await payouts()).single.amount, 3200);
      await _tapLine(tester, second);
      await _setTime(tester, 'session-start', '09');
      await tester.tap(find.byKey(const ValueKey('session-time-save')));
      await tester.pumpAndSettle();

      // 2 سا 30 د + 2 سا 30 د = 5 سا × 800.
      expect(_in(total, '5 سا'), findsOneWidget);
      expect(_in(total, Money.format(4000)), findsOneWidget);
      expect((await payouts()).single.amount, 4000);

      await tester.tap(find.byTooltip('رجوع').last);
      await tester.pumpAndSettle();
      await openMoreEntry(tester, 'خلاص الأساتذة');
      expect(
        find.text('يُسلَّم للأساتذة ${Money.format(4000)}'),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('اكتمال الدورة'));
      await tester.pumpAndSettle();
      expect(
        find.text('حصة 2026-11-07 · 10:00–12:30 · 2 سا 30 د'),
        findsOneWidget,
      );
      expect(
        find.text('حصة 2026-11-14 · 09:00–11:30 · 2 سا 30 د'),
        findsOneWidget,
      );
      expect(find.text(Money.format(2000)), findsNWidgets(2));
    },
  );
}
