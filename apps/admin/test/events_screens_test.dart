import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/events/event_expiry_lifecycle.dart';
import 'package:admin/screens/events/event_providers.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

const eventsViewer = TestAccount(
  id: 'u-viewer',
  email: 'viewer@school.local',
  password: 'viewer-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل',
  permissions: '{"events":["view"]}',
);

const groupsWorker = TestAccount(
  id: 'u-groups',
  email: 'groups@school.local',
  password: 'groups-pass-1',
  role: UserRole.worker,
  entityId: 'w2',
  displayName: 'عامل',
  permissions: '{"groups":["view","add","edit","delete"]}',
);

/// ساعة ثابتة: العدّ التنازلي والمهل تُحسب منها.
final now = DateTime(2026, 12, 20, 10);

Future<AppRuntime> boot(
  WidgetTester tester, {
  TestAccount account = owner,
  SchoolSettings? preset,
  FakePdfPresenter? pdfPresenter,
}) async {
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [owner, eventsViewer, groupsWorker],
    pages: adminPages,
    pdfPresenter: pdfPresenter,
    provisioner: FakeAccountProvisioner(),
    overrides: [eventClockProvider.overrideWithValue(() => now)],
  );
  await loginWith(tester, account.email, account.password);
  final db = runtime.db;
  await runDb(tester, () async {
    await db
        .into(db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'lv1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 201,
          ),
        );
    for (final (id, first) in [
      ('s1', 'أمين'),
      ('s2', 'سارة'),
      ('s3', 'ياسين'),
    ]) {
      await db
          .into(db.students)
          .insert(
            StudentsCompanion.insert(
              id: id,
              createdAt: 1,
              updatedAt: 1,
              firstName: first,
              lastName: 'بن علي',
              parentPhone: '0550123456',
              qrCode: 'S-$id',
              levelId: const Value('lv1'),
            ),
          );
    }
  });
  if (preset != null) {
    await tester.runAsync(
      () => SettingsService(runtime.db, runtime.writer).save(preset),
    );
    await tester.pumpAndSettle();
  }
  return runtime;
}

/// كتابة في قاعدة الاختبار ثم إطار يوصل نتيجتها للاستعلامات المتدفقة.
Future<T> step<T>(WidgetTester tester, Future<T> Function() write) async {
  final result = await tester.runAsync(write);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return result as T;
}

/// تسجيل مؤقت كما يكتبه الخادم عند طلب الوليّ.
Future<String> parentHold(
  WidgetTester tester,
  AppRuntime runtime,
  String eventId,
  String studentId, {
  required int expiresAt,
}) => step(tester, () async {
  final id = StableId.eventParticipant(eventId, studentId);
  await runtime.db
      .into(runtime.db.eventParticipants)
      .insert(
        EventParticipantsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          eventId: eventId,
          studentId: studentId,
          status: 'pending',
          source: 'parent',
          requestedBy: const Value('p1'),
          expiresAt: Value(expiresAt),
          feeDue: 2000,
          holdCount: const Value(1),
        ),
      );
  return id;
});

Future<void> go(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
  await tester.pumpAndSettle();
}

String currentPath(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .path;

/// قائمة الصفحة القابلة للتمرير (داخل التبويب الحالي إن وُجدت تبويبات).
Finder pageList() {
  final inTabs = find.descendant(
    of: find.byType(TabBarView),
    matching: find.byType(ListView),
  );
  final list = inTabs.evaluate().isNotEmpty
      ? inTabs.first
      : find.byType(ListView).first;
  return find.descendant(of: list, matching: find.byType(Scrollable)).first;
}

/// يمرّر قائمة الصفحة حتى يظهر [finder] (للأسفل، أو للأعلى بـ[up]).
Future<void> reveal(
  WidgetTester tester,
  Finder finder, {
  bool up = false,
}) async {
  await tester.scrollUntilVisible(
    finder,
    up ? -200 : 200,
    scrollable: pageList(),
  );
  // المبنيّ مسبقاً قد يكون خارج الشاشة بقليل: يُحضر إلى النظر قبل الضغط.
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Finder tab(String label) =>
    find.descendant(of: find.byType(TabBar), matching: find.text(label));

void main() {
  appTest('«النشاطات والفعاليات» في المزيد لمدرسة أقسام فقط، بتبويبين', (
    tester,
  ) async {
    await boot(
      tester,
      preset: const SchoolSettings(
        privateClassesEnabled: true,
        supportGroupsEnabled: false,
        featuresChosen: true,
      ),
    );
    await openMoreEntry(tester, 'النشاطات والفعاليات');
    expect(find.text('النشاطات المدرسية'), findsOneWidget);
    expect(find.text('لا نشاطات بعد'), findsOneWidget);
    expect(find.text('إضافة نشاط'), findsOneWidget);
    await tester.tap(tab('الفعاليات'));
    await tester.pumpAndSettle();
    expect(find.text('لا فعاليات جارية'), findsOneWidget);
    expect(find.text('فعالية جديدة'), findsOneWidget);
  });

  appTest('إنشاء فعالية من النموذج بحقوقها وسعتها ومهلتها', (tester) async {
    final runtime = await boot(tester);
    await go(tester, '/activities?tab=events');
    await tester.tap(find.text('فعالية جديدة'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-title')), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('event-title')),
        matching: find.byType(EditableText),
      ),
      'رحلة إلى تيمقاد',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('event-fee')),
        matching: find.byType(EditableText),
      ),
      '2500',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('event-capacity')),
        matching: find.byType(EditableText),
      ),
      '30',
    );
    // بلا تاريخ يرفض الحفظ.
    await reveal(tester, find.byKey(const ValueKey('event-save')));
    await tester.tap(find.byKey(const ValueKey('event-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('اختر تاريخ الفعالية'), findsWidgets);

    await reveal(tester, find.byKey(const ValueKey('event-date')), up: true);
    await tester.tap(find.byKey(const ValueKey('event-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();

    await reveal(tester, find.text('3 أيام'));
    await tester.tap(find.text('3 أيام'));
    await reveal(tester, find.byKey(const ValueKey('event-published')));
    await tester.tap(find.byKey(const ValueKey('event-published')));
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const ValueKey('event-save')));
    await tester.tap(find.byKey(const ValueKey('event-save')));
    await tester.pumpAndSettle();

    final rows = (await tester.runAsync(
      () => runtime.db.select(runtime.db.schoolEvents).get(),
    ))!;
    expect(rows, hasLength(1));
    final event = rows.single;
    expect(event.title, 'رحلة إلى تيمقاد');
    expect(event.fee, 2500);
    expect(event.capacity, 30);
    expect(event.holdHours, 72);
    expect(event.published, isTrue);
    expect(event.startDate, endsWith('-20'));
    // بعد الإنشاء تُفتح صفحة الفعالية مكان النموذج.
    expect(find.byKey(const ValueKey('event-title')), findsNothing);
    expect(find.text('الفائدة الآن'), findsOneWidget);
    expect(find.text('رحلة إلى تيمقاد'), findsWidgets);
  });

  appTest('الدفع بوصل، والمصاريف بملاحظاتها، والفائدة أعلى الصفحة', (
    tester,
  ) async {
    final pdf = FakePdfPresenter();
    final runtime = await boot(tester, pdfPresenter: pdf);
    final events = EventService(runtime.db, runtime.writer, clock: () => now);
    final participants = EventParticipantService(
      runtime.db,
      runtime.writer,
      clock: () => now,
    );
    final id = await step(
      tester,
      () => events.save(
        title: 'رحلة',
        startDate: '2027-01-10',
        fee: 2000,
        published: true,
      ),
    );
    await step(tester, () => participants.addStudents(id, ['s1']));
    await parentHold(
      tester,
      runtime,
      id,
      's2',
      expiresAt:
          now.millisecondsSinceEpoch +
          const Duration(hours: 5, minutes: 12).inMilliseconds,
    );
    await go(tester, '/events/$id');
    expect(find.textContaining('مؤقت — يُحذف بعد 5 س 12 د'), findsOneWidget);

    // الدفع: المبلغ المقترح هو الباقي، ثم الوصل.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('participant-s1')),
        matching: find.byTooltip('تسجيل دفع'),
      ),
    );
    await tester.pumpAndSettle();
    final amount = find.descendant(
      of: find.byKey(const ValueKey('event-pay-amount')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(amount).controller.text, '2000');
    await tester.enterText(amount, '1500');
    await tester.tap(find.byKey(const ValueKey('event-pay-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('سُجّلت الدفعة'), findsOneWidget);
    await tester.tap(find.text('طباعة الوصل'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    expect(pdf.shown, hasLength(1));
    expect(pdf.shown.single.fileName, startsWith('event-receipt-'));
    expect(pdf.shown.single.fileName, contains('-E000001'));

    // المصاريف: الملاحظة إلزامية.
    await tester.tap(tab('المصاريف'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-add-expense')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('event-expense-amount')),
        matching: find.byType(EditableText),
      ),
      '500',
    );
    await tester.tap(find.byKey(const ValueKey('event-expense-save')));
    await tester.pumpAndSettle();
    expect(find.text('اكتب ملاحظة تشرح المصروف'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('event-expense-note')),
        matching: find.byType(EditableText),
      ),
      'كراء الحافلة',
    );
    await tester.tap(find.byKey(const ValueKey('event-expense-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('كراء الحافلة'), findsOneWidget);

    // الفائدة الآن = 1500 − 500؛ والمتوقعة = (1500 + 500 + 2000) − 500.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('event-profit-now')),
        matching: find.text(Money.signed(1000)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('event-profit-expected')),
        matching: find.text(Money.signed(3500)),
      ),
      findsOneWidget,
    );
  });

  appTest('من فاتت مهلته يُنقل إلى القسم المطويّ ويُعاد مؤكداً', (
    tester,
  ) async {
    final runtime = await boot(tester);
    final events = EventService(runtime.db, runtime.writer, clock: () => now);
    final id = await step(
      tester,
      () => events.save(title: 'حفل', startDate: '2027-01-10', fee: 2000),
    );
    await parentHold(
      tester,
      runtime,
      id,
      's3',
      expiresAt: now.millisecondsSinceEpoch - 1000,
    );
    await go(tester, '/events/$id');
    expect(find.byKey(const ValueKey('participant-s3')), findsNothing);
    await reveal(tester, find.text('حُذفوا تلقائياً لعدم الدفع (1)'));
    expect(find.text('حُذفوا تلقائياً لعدم الدفع (1)'), findsOneWidget);
    await tester.tap(find.text('حُذفوا تلقائياً لعدم الدفع (1)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('إعادة'));
    await tester.tap(find.text('إعادة'));
    await tester.pumpAndSettle();
    await reveal(
      tester,
      find.byKey(const ValueKey('participant-s3')),
      up: true,
    );
    expect(find.byKey(const ValueKey('participant-s3')), findsOneWidget);
    expect(find.text('حُذفوا تلقائياً لعدم الدفع (1)'), findsNothing);
    final row = (await tester.runAsync(
      () => (runtime.db.select(
        runtime.db.eventParticipants,
      )..where((p) => p.studentId.equals('s3'))).getSingle(),
    ))!;
    expect(row.status, 'confirmed');
  });

  appTest('عامل بعرض الفعاليات فقط: يراها ولا ينشئ', (tester) async {
    await boot(tester, account: eventsViewer);
    await go(tester, '/activities?tab=events');
    expect(currentPath(tester), '/activities');
    expect(find.text('الفعاليات'), findsWidgets);
    expect(find.text('فعالية جديدة'), findsNothing);
    await go(tester, '/events/new');
    expect(currentPath(tester), isNot('/events/new'));
  });

  appTest('عامل الأفواج: النشاطات المدرسية وحدها كما قبل', (tester) async {
    await boot(tester, account: groupsWorker);
    await go(tester, '/activities');
    expect(currentPath(tester), '/activities');
    expect(find.text('إضافة نشاط'), findsOneWidget);
    expect(find.text('النشاطات المدرسية'), findsNothing);
    expect(find.text('فعالية جديدة'), findsNothing);
  });

  appTest('الكانس يعمل عند بدء جلسة المدير فينهي المهل الفائتة', (
    tester,
  ) async {
    final runtime = await boot(tester);
    final events = EventService(runtime.db, runtime.writer, clock: () => now);
    final id = await step(
      tester,
      () => events.save(title: 'خرجة', startDate: '2027-01-10', fee: 1000),
    );
    final late = await parentHold(
      tester,
      runtime,
      id,
      's1',
      expiresAt: now.millisecondsSinceEpoch - 1,
    );
    // يُزال التطبيق أولاً: نطاق المزوّدات الجديد بتبديلات مختلفة.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          runtimeProvider.overrideWithValue(runtime),
          eventClockProvider.overrideWithValue(() => now),
        ],
        child: const EventExpirySweeperLifecycle(child: SizedBox()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    final row = (await tester.runAsync(
      () => (runtime.db.select(
        runtime.db.eventParticipants,
      )..where((p) => p.id.equals(late))).getSingle(),
    ))!;
    expect(row.status, 'expired');
    await tester.pumpWidget(const SizedBox());
  });
}
