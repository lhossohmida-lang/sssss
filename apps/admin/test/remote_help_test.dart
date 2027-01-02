import 'dart:async';
import 'dart:typed_data';

import 'package:admin/admin_tabs.dart';
import 'package:admin/developer/remote_help_screen.dart';
import 'package:admin/screens/students_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

/// صاحب المدرسة في تطبيقه، والمطوّر في الطرف الآخر من قناة في الذاكرة.
class _Session {
  final server = FakeHelpServer();
  final links = FakeHelpLink.pair();
  late final AppRuntime runtime;
  HelpViewer? viewer;
  bool over = false;

  HelpLink get hostLink => links.$1;

  Future<void> boot(WidgetTester tester, {bool on = true}) async {
    runtime = await bootApp(
      tester,
      adminTabs,
      app: AppIdentity.admin,
      accounts: const [_owner],
      pages: adminPages,
      overrides: [
        helpDirectoryProvider.overrideWithValue(server.directory),
        helpOwnerProvider.overrideWithValue(
          () async => (schoolUrl: 'https://school.test', trialDevice: null),
        ),
        helpLinkProvider.overrideWithValue((topic) {
          expect(topic, 'topic');
          scheduleMicrotask(links.$1.connect);
          return hostLink;
        }),
        schoolFeatureSwitchesProvider.overrideWithValue(
          SchoolFeatureSwitches({SchoolFeatureKeys.remoteHelp.id: on}),
        ),
      ],
    );
    await loginWith(tester, _owner.email, _owner.password);
  }

  Future<void> accept(WidgetTester tester) async {
    await tester.tap(find.text('المزيد').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('مساعدة من المطوّر'), 300);
    await tester.tap(find.text('مساعدة من المطوّر'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('help-start')));
    await tester.pump(const Duration(milliseconds: 100));
    await server.directory.developer(
      FakeHelpServer.password,
      'session',
      action: 'ask',
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('4821'), findsOneWidget);
    await tester.tap(find.byKey(const Key('help-accept')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('المطوّر يرى تطبيقك'), findsOneWidget);
    viewer = HelpViewer(
      link: links.$2,
      codecs: {HelpCodec.jpeg},
      onFrame: (_) {},
      onEnd: () => over = true,
    );
    links.$2.connect();
    await tester.pump(const Duration(seconds: 2));
  }

  /// يضغط المطوّر على [finder] كما يراه في الصورة.
  Future<void> press(
    WidgetTester tester,
    Finder finder, {
    void Function()? hold,
  }) async {
    final box = tester.renderObject<RenderBox>(find.byType(HelpBoundary));
    final at = box.globalToLocal(tester.getCenter(finder));
    for (final kind in [HelpTouch.down, HelpTouch.up]) {
      viewer!.touch(kind, at.dx / box.size.width, at.dy / box.size.height);
    }
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
    hold?.call();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> close(WidgetTester tester) async {
    unawaited(viewer?.close());
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  Future<List<AuditLogRow>> log(WidgetTester tester) => runDb(
    tester,
    () => (runtime.db.select(
      runtime.db.auditLog,
    )..where((a) => a.entity.equals('remote_help'))).get(),
  );
}

void _helpTest(
  String name,
  Future<void> Function(WidgetTester, _Session) body,
) => testWidgets(name, (tester) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final session = _Session();
  await body(tester, session);
  await session.close(tester);
});

void main() {
  _helpTest('يقبل صاحب المدرسة، فيتنقل المطوّر في التطبيق، ثم يوقفه صاحبها', (
    tester,
    session,
  ) async {
    await session.boot(tester);
    await session.accept(tester);
    final started = await session.log(tester);
    expect(started.single.action, 'remote_help_start');
    expect(started.single.userName, 'المدير');

    // الرجوع من الصفحة، ثم تبويب آخر.
    session.viewer!.back();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('help-start')), findsNothing);
    final tab = tester.getCenter(find.text('التلاميذ').last);
    await session.press(
      tester,
      find.text('التلاميذ').last,
      hold: () {
        // يرى صاحب الجهاز أين يلمس المطوّر، خارج ما يُصوَّر.
        final mark = find.byKey(const Key('help-touch'));
        expect((tester.getCenter(mark) - tab).distance, lessThan(1));
        expect(
          find.ancestor(of: mark, matching: find.byType(HelpBoundary)),
          findsNothing,
        );
      },
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('help-touch')), findsNothing);
    expect(find.byType(StudentsScreen), findsOneWidget);

    // الشريط خارج ما يبلغه المطوّر: أعلى صورته أسفل الشريط.
    final bar = tester.getRect(find.textContaining('المطوّر يرى تطبيقك'));
    final box = tester.getRect(find.byType(HelpBoundary));
    expect(box.top, greaterThanOrEqualTo(bar.bottom));

    await tester.tap(find.byKey(const Key('help-stop')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('المطوّر يرى تطبيقك'), findsNothing);
    expect(session.server.stage, 'ended');
    expect(session.over, isTrue);
    final all = await session.log(tester);
    expect(all.map((a) => a.action), contains('remote_help_end'));
    expect(
      all.singleWhere((a) => a.action == 'remote_help_end').after,
      contains('customer'),
    );
  });

  _helpTest('خروج المستخدم من حسابه ينهي الجلسة ويُسجَّل باسمه', (
    tester,
    session,
  ) async {
    await session.boot(tester);
    await session.accept(tester);
    await session.runtime.auth.signOut();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('المطوّر يرى تطبيقك'), findsNothing);
    expect(session.server.stage, 'ended');
    expect(session.over, isTrue);
    final log = await session.log(tester);
    expect(log.map((a) => a.action), contains('remote_help_end'));
    expect(log.map((a) => a.userName).toSet(), {'المدير'});
  });

  _helpTest(
    'المطوّر لا يسجّل مالاً ولو بلغ زراً لم يُعلَّم، وصاحب المدرسة يسجّل',
    (tester, session) async {
      await session.boot(tester);
      await session.accept(tester);
      final db = session.runtime.db;
      Future<void> save() => session.runtime.writer.save(
        db.staffDebts,
        const StaffDebtRow(
          id: 'd1',
          createdAt: 1,
          updatedAt: 1,
          staffType: 'teacher',
          staffId: 't1',
          kind: 'debt',
          amount: 500,
          date: '2026-12-01',
          note: '',
          createdBy: 'u-owner',
        ),
        key: {'id': 'd1'},
      );
      await session.press(tester, find.byType(HelpBoundary));
      expect(HelpSurface.lastInputRemote, isTrue);
      await expectLater(save(), throwsA(isA<ValidationException>()));
      expect(await db.select(db.staffDebts).get(), isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      expect(session.viewer!.refusal, HelpRefusal.ownerOnly);

      await tester.tapAt(const Offset(200, 500));
      await tester.pump(const Duration(milliseconds: 100));
      await save();
      expect(await db.select(db.staffDebts).get(), hasLength(1));
    },
  );

  _helpTest(
    'صفحات المال والرسائل لصاحبها، والمحادثات والهواتف وواجهة المطوّر مخفية',
    (tester, session) async {
      await session.boot(tester);
      await session.accept(tester);
      final router = GoRouter.of(tester.element(find.byType(RemoteHelpPage)));
      for (final path in ['/contacts', '/chat', '/developer']) {
        unawaited(router.push(path));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(HelpHidden.active, isTrue, reason: path);
        expect(session.viewer!.hidden, isTrue, reason: path);
        session.viewer!.back();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(HelpHidden.active, isFalse, reason: path);
      }
      for (final path in ['/sms', '/payouts', '/drive', '/guardians']) {
        unawaited(router.push(path));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 600));
        final before = session.viewer!.refusals;
        await session.press(tester, find.byType(HelpBoundary));
        expect(session.viewer!.refusals, before + 1, reason: path);
        router.pop();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
      }
    },
  );

  _helpTest('لا تظهر «مساعدة من المطوّر» لمدرسة لم تُشغَّل لها', (
    tester,
    session,
  ) async {
    await session.boot(tester, on: false);
    await tester.tap(find.text('المزيد').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Google Drive'), 300);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('مساعدة من المطوّر'), findsNothing);
  });

  testWidgets('المطوّر: يرى المنتظر والرقم، ثم الشاشة، ويلمس ويكتب', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeHelpServer();
    final (host, viewer) = FakeHelpLink.pair();
    final got = <Map<String, Object?>>[];
    host.commands.listen(got.add);
    await server.directory.open(label: '');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          helpDirectoryProvider.overrideWithValue(server.directory),
          helpLinkProvider.overrideWithValue((_) {
            scheduleMicrotask(viewer.connect);
            return viewer;
          }),
        ],
        child: const ClayApp(
          app: AppIdentity.admin,
          home: RemoteHelpListScreen(password: FakeHelpServer.password),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('مدرسة النور'), findsOneWidget);
    await tester.tap(find.text('اطلب التحكم'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4821'), findsOneWidget);
    await server.directory.sync(
      const HelpTicket('session', 'secret'),
      action: 'accept',
    );
    host.connect();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 200));
    expect(got.first['t'], 'hi');
    expect(find.text('ننتظر الصورة من عنده…'), findsOneWidget);

    host.sendCommand({'t': 'state', 'hidden': false, 'left': 600});
    final jpeg = JpegHelpEncoder.encodeNow(
      HelpImage(
        Uint8List(208 * 448 * 4)..fillRange(0, 208 * 448 * 4, 255),
        208,
        448,
        448,
      ),
    );
    host.sendPicture(
      HelpFrame(
        codec: HelpCodec.jpeg,
        key: true,
        seq: 1,
        width: 208,
        height: 448,
        contentHeight: 448,
        data: jpeg,
      ).split().single,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final screen = find.byKey(const Key('viewer-screen'));
    expect(screen, findsOneWidget);
    expect(find.text('10 د'), findsOneWidget);

    got.clear();
    final rect = tester.getRect(screen);
    expect(rect.width / rect.height, closeTo(208 / 448, 0.01));
    await tester.tapAt(rect.topLeft + Offset(rect.width / 4, rect.height / 2));
    await tester.pump(const Duration(milliseconds: 200));
    List<Object?> touches() => [
      for (final c in got)
        if (c['t'] == 'p')
          ...?(c['e'] as List?)?.map((e) => (e as List).take(3)),
    ];
    expect(touches(), [
      [0, 0.25, 0.5],
      [2, 0.25, 0.5],
    ]);

    // إصبع ثانٍ: تكبير عند المطوّر، فتُلغى اللمسة عند صاحب المدرسة.
    got.clear();
    final one = await tester.startGesture(rect.center);
    final two = await tester.startGesture(rect.center + const Offset(40, 0));
    await two.moveBy(const Offset(30, 0));
    await one.up();
    await two.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(touches().map((e) => (e! as Iterable).first), [0, 3]);

    got.clear();
    final field = find.byKey(const Key('viewer-type'));
    await tester.enterText(field, 'فوج');
    await tester.enterText(field, 'فود');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.tap(find.byKey(const Key('viewer-back')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      got.where((c) => c['t'] != 'p').map((c) => '${c['t']}${c['s'] ?? ''}'),
      ['wفوج', 'del', 'wد', 'enter', 'back'],
    );

    host.sendCommand({'t': 'state', 'hidden': true, 'left': 600});
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.textContaining('الشاشة مخفية'), findsOneWidget);

    await tester.tap(find.byKey(const Key('viewer-end')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(server.stage, 'ended');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
