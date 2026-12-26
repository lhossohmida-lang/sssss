import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'license_test_support.dart';

const _key = 'sb_publishable_abcdefghijklmnopqrstuvwxyz012345';

DirectorySchool _school(String id, String name, String letter) =>
    DirectorySchool(
      id: id,
      name: name,
      url: 'https://${letter * 20}.supabase.co',
      key: _key,
    );

final _alnour = _school('1', 'مدرسة النور', 'a');
final _alamal = _school('2', 'مدرسة الأمل', 'b');

const _owner = TestAccount(
  id: 'u-owner',
  email: '0550123456@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'صاحب المدرسة',
);

class _MemoryStore implements PairingStore {
  SchoolPairing? pairing;
  final List<String> calls = [];

  @override
  Future<SchoolPairing?> load() async => pairing;

  @override
  Future<void> save(SchoolPairing value) async {
    calls.add('save');
    pairing = value;
  }

  @override
  Future<void> clear() async {
    calls.add('clear');
    pairing = null;
  }
}

final _tabs = [
  AppTab(
    path: '/home',
    destination: const ClayDestination(label: 'الرئيسية', icon: ClayIcons.home),
    builder: (_) => const Text('صفحة الرئيسية'),
  ),
  AppTab(
    path: '/students',
    destination: const ClayDestination(
      label: 'التلاميذ',
      icon: ClayIcons.students,
    ),
    builder: (_) => const Text('صفحة التلاميذ'),
  ),
];

/// جذر اختباري بدليل مدارس وهمي ووقت تشغيل جاهز بحساب المالك.
class _Harness {
  _Harness(
    this.tester, {
    required this.app,
    required this.directory,
    _MemoryStore? store,
    this.wrap,
  }) : store = store ?? _MemoryStore();

  final TestClock clock = TestClock();
  final MemoryJsonBox trialBox = MemoryJsonBox();
  final FakeLicenseService license = FakeLicenseService();
  final Map<String, MemoryJsonBox> boxes = {};

  final WidgetTester tester;
  final AppIdentity app;
  final FakeSchoolDirectory directory;
  final FakeSchoolPasswordCheck passwords = FakeSchoolPasswordCheck();
  final _MemoryStore store;
  final Widget Function(Widget app)? wrap;
  final List<AppConfig?> started = [];
  final List<AppRuntime> stopped = [];
  SchoolConnection? connection;
  late final AppRuntime runtime;

  Future<void> mount() async {
    runtime = (await tester.runAsync(
      () => startTestRuntime(app: app, accounts: [_owner]),
    ))!;
    addTearDown(() async {
      await tester.runAsync(() async {
        await runtime.auth.dispose();
        await runtime.db.close();
      });
    });
    await tester.pumpWidget(
      SchoolBootstrap(
        app: app,
        tabs: _tabs,
        bakedConfig: const AppConfig(),
        store: store,
        directory: directory,
        passwordCheck: passwords,
        trial: TrialStore(trialBox, clock: clock.call),
        licenseService: license,
        jsonBoxFor: (name) async => boxes.putIfAbsent(name, MemoryJsonBox.new),
        clock: clock.call,
        wrapApp: (child) => Builder(
          builder: (context) {
            connection = SchoolBootstrap.connectionOf(context);
            return wrap == null ? child : wrap!(child);
          },
        ),
        startRuntime: (app, config) async {
          started.add(config);
          return runtime;
        },
        stopRuntime: (runtime) async => stopped.add(runtime),
      ),
    );
    await tester.pump();
    await tester.pump();
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

Finder field(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(TextField),
);

Future<void> signIn(WidgetTester tester, String phone, String password) async {
  await tester.enterText(field('الاسم'), phone);
  await tester.enterText(field('كلمة السر'), password);
  await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
  await settle(tester);
}

void main() {
  group('الإدارة: الدخول بالهاتف دون رمز ربط', () {
    appTest('جهاز بلا مدرسة يطلب الهاتف وكلمة السر ولا يعرض الربط', (
      tester,
    ) async {
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        directory: FakeSchoolDirectory(),
      );
      await h.mount();
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('الاسم'), findsOneWidget);
      expect(find.text('كلمة السر'), findsOneWidget);
      expect(find.text('ربط التطبيق بمدرستك'), findsNothing);
      expect(find.text('رمز الربط'), findsNothing);
      expect(find.text('تجريب البرنامج'), findsOneWidget);
      expect(h.started, isEmpty);
    });

    appTest('رقم معروف: يُعرف المدرسة ويربط الجهاز ويدخل بما كُتب', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(
        staff: {
          '0550123456': [_alnour],
        },
      );
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, '0550 123 456', 'owner-pass-1');

      expect(directory.resolved, ['0550 123 456']);
      expect(h.started.single?.supabaseUrl, _alnour.url);
      expect(h.started.single?.schoolName, 'مدرسة النور');
      expect(h.store.pairing, _alnour.toPairing());
      expect(h.runtime.auth.current?.email, '0550123456@school.local');
      expect(find.text('صفحة الرئيسية'), findsOneWidget);
      expect(find.text('تسجيل الدخول'), findsNothing);
      expect(h.connection!.usesDirectory, isTrue);
      expect(h.connection!.pairing, _alnour.toPairing());
    });

    appTest('كلمة سر خاطئة: الجهاز مربوط والخطأ يظهر في شاشة الدخول', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(
        staff: {
          '0550123456': [_alnour],
        },
      );
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, '0550123456', 'wrong-pass');

      expect(
        h.started,
        hasLength(1),
        reason: 'عُرفت المدرسة فبدأ التطبيق عليها',
      );
      expect(h.store.pairing, _alnour.toPairing());
      expect(h.runtime.auth.current, isNull);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('الاسم أو كلمة السر غير صحيحة'), findsOneWidget);

      // يصحّح كلمة السر من الشاشة نفسها دون سؤال الدليل ثانية.
      await tester.enterText(field('الاسم'), '0550123456');
      await tester.enterText(field('كلمة السر'), 'owner-pass-1');
      await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
      await settle(tester);
      expect(find.text('صفحة الرئيسية'), findsOneWidget);
      expect(directory.resolved, hasLength(1));
    });

    appTest('رقم غير مسجّل في أي مدرسة: رسالة ولا يُشغَّل شيء', (tester) async {
      final directory = FakeSchoolDirectory();
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, '0661234567', 'whatever-1');

      expect(find.textContaining('غير مسجّل في أي مدرسة'), findsOneWidget);
      expect(directory.resolved, ['0661234567']);
      expect(h.started, isEmpty);
      expect(h.store.pairing, isNull);
    });

    appTest('رقم خاطئ الصيغة أو بريد: لا يُسأل الدليل أصلاً', (tester) async {
      final directory = FakeSchoolDirectory();
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, '12345', 'pass-1234');
      expect(find.textContaining('يبدأ بـ 05 أو 06 أو 07'), findsOneWidget);

      await signIn(tester, 'owner@school.com', 'pass-1234');
      expect(find.text('أدخل اسمك لا بريداً إلكترونياً'), findsOneWidget);

      await signIn(tester, '', '');
      expect(find.text('أدخل الاسم'), findsOneWidget);
      expect(find.text('أدخل كلمة السر'), findsOneWidget);
      expect(directory.resolved, isEmpty);
      expect(h.started, isEmpty);
    });

    appTest('عطل الدليل: رسالة عربية وإمكان المحاولة ثانية', (tester) async {
      final directory = FakeSchoolDirectory(
        staff: {
          '0550123456': [_alnour],
        },
        failure: DirectoryFailure.offline,
      );
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, '0550123456', 'owner-pass-1');
      expect(find.text(DirectoryFailure.offline.message), findsOneWidget);
      expect(h.started, isEmpty);

      directory.failure = null;
      await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
      await settle(tester);
      expect(find.text('صفحة الرئيسية'), findsOneWidget);
    });

    appTest('الدخول بالاسم: تُختار المدرسة من القائمة ولا بحث بالهاتف (R28)', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(schools: [_alnour]);
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await signIn(tester, 'كمال زروقي', 'pass-1234');

      expect(directory.resolved, isEmpty);
      expect(directory.listCalls, 1);
      expect(h.started.single?.supabaseUrl, _alnour.url);
      expect(find.text('الاسم أو كلمة السر غير صحيحة'), findsOneWidget);
    });

    appTest('رقم في مدرستين: حوار اختيار ثم الدخول إلى المختارة', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(
        staff: {
          '0550123456': [_alnour, _alamal],
        },
      );
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();

      await tester.enterText(field('الاسم'), '0550123456');
      await tester.enterText(field('كلمة السر'), 'owner-pass-1');
      await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
      // زر الدخول يدور (حالة انتظار) ما دام الحوار مفتوحاً، فلا pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختر المدرسة'), findsOneWidget);
      expect(h.started, isEmpty);

      await tester.tap(find.widgetWithText(ClayButton, 'مدرسة الأمل'));
      await settle(tester);
      expect(h.started.single?.supabaseUrl, _alamal.url);
      expect(h.store.pairing, _alamal.toPairing());
    });

    appTest('مدرسة محفوظة تُستعمل عند الإقلاع دون سؤال الدليل', (tester) async {
      final directory = FakeSchoolDirectory();
      final store = _MemoryStore()..pairing = _alnour.toPairing();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        directory: directory,
        store: store,
      );
      await h.mount();
      await settle(tester);
      expect(h.started.single?.supabaseUrl, _alnour.url);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(directory.resolved, isEmpty);
      expect(directory.listCalls, 0);
    });

    appTest('«تغيير المدرسة» من شاشة الدخول يعيد طلب الهاتف ويفك الربط', (
      tester,
    ) async {
      final store = _MemoryStore()..pairing = _alnour.toPairing();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        directory: FakeSchoolDirectory(),
        store: store,
      );
      await h.mount();
      await settle(tester);

      await tester.tap(find.text('تغيير المدرسة'));
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(store.calls, contains('clear'));
      expect(h.stopped, [h.runtime]);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('الاسم'), findsOneWidget);
      expect(find.text('رمز الربط'), findsNothing);
    });

    appTest('تجريب البرنامج: يُشرح الشرط ثم تبدأ التجربة ولا تمسّ الدليل', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory();
      final h = _Harness(tester, app: AppIdentity.admin, directory: directory);
      await h.mount();
      final button = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('ابدأ التجربة'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(h.trialBox.value?['start'], isA<int>());
      expect(h.started.single, isNull);
      expect(directory.resolved, isEmpty);
    });
  });

  group('الأستاذ والتلميذ: قائمة المدارس', () {
    for (final app in [AppIdentity.teacher, AppIdentity.student]) {
      appTest('${app.name}: المدارس تظهر مباشرة، وبالضغط تُربط ويظهر الدخول', (
        tester,
      ) async {
        final directory = FakeSchoolDirectory(schools: [_alamal, _alnour]);
        final h = _Harness(tester, app: app, directory: directory);
        await h.mount();
        await tester.pump();

        expect(find.text('اختر مدرستك'), findsOneWidget);
        expect(find.widgetWithText(ClayButton, 'مدرسة النور'), findsOneWidget);
        expect(find.widgetWithText(ClayButton, 'مدرسة الأمل'), findsOneWidget);
        expect(find.text('ربط التطبيق بمدرستك'), findsNothing);
        expect(find.text('ابحث عن مدرستك'), findsNothing);
        expect(h.started, isEmpty);

        await tester.tap(find.widgetWithText(ClayButton, 'مدرسة النور'));
        await settle(tester);

        expect(h.started.single?.supabaseUrl, _alnour.url);
        expect(h.started.single?.schoolName, 'مدرسة النور');
        expect(h.store.pairing, _alnour.toPairing());
        expect(find.text('تسجيل الدخول'), findsOneWidget);
        expect(find.text('الاسم'), findsOneWidget);
        expect(directory.listCalls, 1);
        expect(directory.resolved, isEmpty, reason: 'لا بحث بالهاتف هنا');
      });
    }

    appTest('خانة البحث تظهر حين تكثر المدارس وتصفّي بالاسم', (tester) async {
      final directory = FakeSchoolDirectory(
        schools: [
          for (var i = 0; i < 7; i++)
            _school('$i', 'مدرسة رقم $i', 'cdefghi'[i]),
          _school('x', 'ثانوية الفجر', 'j'),
        ],
      );
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        directory: directory,
      );
      await h.mount();
      await tester.pump();

      expect(find.text('ابحث عن مدرستك'), findsOneWidget);
      await tester.enterText(field('ابحث عن مدرستك'), 'الفجر');
      await tester.pump();
      expect(find.widgetWithText(ClayButton, 'ثانوية الفجر'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'مدرسة رقم 3'), findsNothing);

      await tester.enterText(field('ابحث عن مدرستك'), 'لا شيء');
      await tester.pump();
      expect(find.text('لا مدرسة بهذا الاسم'), findsOneWidget);
    });

    appTest('عطل الدليل: رسالة وزر إعادة المحاولة يحمّل القائمة', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(
        schools: [_alnour],
        failure: DirectoryFailure.offline,
      );
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        directory: directory,
      );
      await h.mount();
      await tester.pump();
      expect(find.text(DirectoryFailure.offline.message), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'مدرسة النور'), findsNothing);

      directory.failure = null;
      await tester.tap(find.widgetWithText(ClayButton, 'إعادة المحاولة'));
      await tester.pump();
      await tester.pump();
      expect(find.widgetWithText(ClayButton, 'مدرسة النور'), findsOneWidget);
      expect(directory.listCalls, 2);
    });

    appTest('قائمة فارغة: رسالة واضحة وزر تحديث', (tester) async {
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        directory: FakeSchoolDirectory(),
      );
      await h.mount();
      await tester.pump();
      expect(find.textContaining('لا توجد مدارس في القائمة'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'تحديث'), findsOneWidget);
    });

    appTest('«تغيير المدرسة» من شاشة الدخول يعيد قائمة المدارس', (
      tester,
    ) async {
      final directory = FakeSchoolDirectory(schools: [_alnour, _alamal]);
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        directory: directory,
      );
      await h.mount();
      await tester.pump();
      await tester.tap(find.widgetWithText(ClayButton, 'مدرسة الأمل'));
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);

      await tester.tap(find.text('تغيير المدرسة'));
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(h.store.calls, contains('clear'));
      expect(find.text('اختر مدرستك'), findsOneWidget);
      expect(directory.listCalls, 2);
    });

    appTest('مدرسة محفوظة تُستعمل عند الإقلاع دون عرض القائمة', (tester) async {
      final directory = FakeSchoolDirectory(schools: [_alnour]);
      final store = _MemoryStore()..pairing = _alnour.toPairing();
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        directory: directory,
        store: store,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(directory.listCalls, 0);
    });
  });

  group('الدخول بلا قائمة المدارس', () {
    const teacherEmail = '0550123456@school.local';

    Future<_Harness> open(
      WidgetTester tester, {
      AppIdentity app = AppIdentity.teacher,
      Map<String, List<DirectorySchool>> logins = const {},
      Map<String, DirectorySchool> codes = const {},
    }) async {
      final h = _Harness(
        tester,
        app: app,
        directory: FakeSchoolDirectory(
          schools: [_alnour, _alamal],
          logins: logins,
          codes: codes,
        ),
      );
      await h.mount();
      await settle(tester);
      return h;
    }

    /// زر «دخول» خلف الحوار يدور بلا نهاية، فلا انتظار لسكون الشاشة.
    Future<void> still(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> signIn(
      WidgetTester tester, {
      String password = 'owner-pass-1',
    }) async {
      await tester.enterText(field('الاسم'), '0550123456');
      await tester.enterText(field('كلمة السر'), password);
      await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
      await still(tester);
    }

    for (final app in [AppIdentity.teacher, AppIdentity.student]) {
      appTest('${app.name}: لا اسم مدرسة ولا قائمة قبل الدخول', (tester) async {
        final h = await open(tester, app: app);
        expect(find.text('اختر مدرستك'), findsNothing);
        expect(find.textContaining('مدرسة النور'), findsNothing);
        expect(find.textContaining('تجريب البرنامج'), findsNothing);
        expect(h.directory.listCalls, 0);
      });
    }

    appTest('مدرسة واحدة: يُربط الجهاز بها ويدخل، ولا اسم لها قبل ذلك', (
      tester,
    ) async {
      final h = await open(
        tester,
        app: AppIdentity.admin,
        logins: {
          teacherEmail: [_alnour],
        },
      );
      h.passwords.passwords[_alnour.url] = 'owner-pass-1';
      await signIn(tester);
      expect(h.started.single?.supabaseUrl, _alnour.url);
      expect(find.text('صفحة الرئيسية'), findsOneWidget);
      expect(h.passwords.closed, isEmpty);
      expect(h.directory.listCalls, 0);
    });

    appTest('كلمة سر خاطئة واسم مجهول: جواب واحد ولا يُربط شيء', (
      tester,
    ) async {
      final h = await open(
        tester,
        logins: {
          teacherEmail: [_alnour],
        },
      );
      h.passwords.passwords[_alnour.url] = 'another';
      await signIn(tester);
      expect(find.text('الاسم أو كلمة السر غير صحيحة'), findsOneWidget);
      h.directory.logins = {};
      await signIn(tester);
      expect(find.text('الاسم أو كلمة السر غير صحيحة'), findsOneWidget);
      expect(h.started, isEmpty);
      expect(h.store.pairing, isNull);
    });

    appTest('الاسم في مدرستين وكلمة السر تفتح واحدة: يدخل إليها', (
      tester,
    ) async {
      final h = await open(
        tester,
        logins: {
          teacherEmail: [_alnour, _alamal],
        },
      );
      h.passwords.passwords[_alamal.url] = 'owner-pass-1';
      await signIn(tester);
      expect(h.started.single?.supabaseUrl, _alamal.url);
    });

    appTest('تفتح مدرستين: يُطلب الرمز ولا تُختار واحدة', (tester) async {
      final other = _school('3', 'مدرسة أخرى', 'c');
      final h = await open(
        tester,
        logins: {
          teacherEmail: [_alnour, _alamal],
        },
        codes: {'NNN222': _alnour, 'AAA333': _alamal, 'CCC444': other},
      );
      h.passwords.passwords.addAll({
        _alnour.url: 'owner-pass-1',
        _alamal.url: 'owner-pass-1',
      });
      await signIn(tester);
      expect(h.started, isEmpty);
      expect(find.textContaining('في أكثر من مدرسة'), findsOneWidget);
      expect(find.textContaining('النور'), findsNothing);

      // رمز مدرسة صحيحة لا حساب له فيها لا يُدخله إليها.
      final code = find.descendant(
        of: find.byKey(const Key('school-code-field')),
        matching: find.byType(TextField),
      );
      for (final wrong in ['CCC444', 'ZZZ999']) {
        await tester.enterText(code, wrong);
        await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
        await still(tester);
        expect(find.textContaining('رمز غير صحيح'), findsOneWidget);
      }
      await tester.enterText(code, 'aaa333');
      await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
      await still(tester);
      expect(h.started.single?.supabaseUrl, _alamal.url);
      expect(h.passwords.closed, [_alnour.url], reason: 'لا جلسة منسية');
    });

    appTest('واحدة قبلت وأخرى لم تجب: لا يُخمَّن', (tester) async {
      final h = await open(
        tester,
        logins: {
          teacherEmail: [_alnour, _alamal],
        },
      );
      h.passwords.passwords[_alnour.url] = 'owner-pass-1';
      h.passwords.answers[_alamal.url] = const PasswordUnreachable();
      await signIn(tester);
      expect(h.started, isEmpty);
      expect(find.textContaining('لم تجب خدمة الدخول'), findsOneWidget);
      expect(h.passwords.closed, [_alnour.url]);
    });

    appTest('الزائر: رمز المدرسة يربط الجهاز بلا حساب', (tester) async {
      final h = await open(
        tester,
        app: AppIdentity.student,
        codes: {'NNN222': _alnour},
      );
      await tester.ensureVisible(find.byKey(const Key('school-code')));
      await tester.tap(find.byKey(const Key('school-code')));
      await still(tester);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('school-code-field')),
          matching: find.byType(TextField),
        ),
        'nnn222',
      );
      await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
      await still(tester);
      expect(h.started.single?.supabaseUrl, _alnour.url);
      expect(h.passwords.asked, isEmpty);
      expect(await h.connection!.schoolCode(), 'NNN222');
    });

    appTest(
      'شاشة الدخول وحوار الرمز على هاتف 320 بخط كبير، بالعربية والفرنسية',
      (tester) async {
        tester.view
          ..physicalSize = const Size(320, 568)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        addTearDown(() => AppLanguage.current = AppLanguage.ar);
        AppLanguage.current = AppLanguage.fr;
        await open(tester, app: AppIdentity.student);
        final button = find.byKey(const Key('school-code'));
        expect(
          find.descendant(of: button, matching: find.textContaining('code')),
          findsOneWidget,
          reason: 'مترجم',
        );
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await settle(tester);
        expect(find.byKey(const Key('school-code-field')), findsOneWidget);
      },
    );

    appTest('صاحب مدرسة لم تكتمل بصماتها يُعرف من رقمه', (tester) async {
      final h = await open(tester, app: AppIdentity.admin);
      h.directory.staff = {
        '0550123456': [_alnour],
      };
      h.passwords.passwords[_alnour.url] = 'owner-pass-1';
      await signIn(tester);
      expect(h.started.single?.supabaseUrl, _alnour.url);
    });

    appTest('مدرسة موقوفة: تُعرض شاشتها بلا عنوان خادم مكان اسمها', (
      tester,
    ) async {
      final h = await open(
        tester,
        logins: {
          teacherEmail: [_school('4', '', 'd')],
        },
      );
      h.passwords.passwords[_school('4', '', 'd').url] = 'owner-pass-1';
      h.license.info = LicenseInfo(
        kind: LicenseKind.deposit,
        until: h.clock().subtract(const Duration(days: 1)),
        serverNow: h.clock(),
      );
      await signIn(tester);
      expect(find.text('انتهى شهر العربون'), findsOneWidget);
      expect(find.textContaining('supabase.co'), findsNothing);
    });

    appTest('أُطفئت الطريقة والشاشة مفتوحة: تعود القائمة لمن يدخل', (
      tester,
    ) async {
      final h = await open(tester);
      h.directory.logins = null;
      await signIn(tester);
      // رقم هاتف: الطريقة القديمة تعرفه من الطاقم.
      expect(find.textContaining('غير مسجّل في أي مدرسة'), findsOneWidget);
      await tester.enterText(field('الاسم'), 'كريم بن علي');
      await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
      await still(tester);
      expect(find.text('مدرسة النور'), findsOneWidget);
    });
  });

  group('حسابي مع الدليل', () {
    appTest('الإدارة ترى رمز المدرسة القصير وتغيير المدرسة', (tester) async {
      final store = _MemoryStore()..pairing = _alnour.toPairing();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        directory: FakeSchoolDirectory(codes: {'NNN222': _alnour}),
        store: store,
        wrap: (_) => const ClayApp(
          app: AppIdentity.admin,
          home: Scaffold(body: SchoolConnectionSection()),
        ),
      );
      await h.mount();
      await settle(tester);
      expect(find.text('رمز ربط الأجهزة الأخرى'), findsNothing);
      await tester.tap(find.widgetWithText(ClayButton, 'رمز المدرسة'));
      await tester.pumpAndSettle();
      expect(find.text('NNN222'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'إغلاق'));
      await tester.pumpAndSettle();
      expect(find.text('تغيير المدرسة'), findsOneWidget);

      await tester.tap(find.widgetWithText(ClayButton, 'تغيير المدرسة'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('تدخل من جديد باسمك أو برقم هاتفك'),
        findsOneWidget,
      );
    });
  });
}
