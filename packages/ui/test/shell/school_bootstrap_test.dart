import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'license_test_support.dart';

const _urlA = 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';
const _urlB = 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co';
const _key = 'sb_publishable_abcdefghijklmnopqrstuvwxyz012345';
const _a = SchoolPairing(url: _urlA, key: _key, name: 'مدرسة أ');
const _b = SchoolPairing(url: _urlB, key: _key, name: 'مدرسة ب');

class MemoryPairingStore implements PairingStore {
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
];

/// جذر اختباري: وقت تشغيل جاهز يُعاد عند كل طلب، ويُسجَّل ما طُلب تشغيله وإيقافه.
class _Harness {
  _Harness(
    this.tester, {
    required this.app,
    MemoryPairingStore? store,
    this.baked = const AppConfig(),
    this.wrap,
    this.failures = 0,
    this.wipeFails = false,
    this._reuse,
    this.licenses,
    this.claims,
    this.contacts,
    this.newTrialAllowed,
    this.links,
    this.relay,
    TestClock? clock,
    MemoryJsonBox? trialBox,
    Map<String, MemoryJsonBox>? boxes,
  }) : store = store ?? MemoryPairingStore(),
       clock = clock ?? TestClock(),
       trialBox = trialBox ?? MemoryJsonBox(),
       boxes = boxes ?? {};

  final WidgetTester tester;
  final AppIdentity app;
  final MemoryPairingStore store;
  final AppConfig baked;
  final Widget Function(Widget app)? wrap;
  int failures;

  /// هل يفشل مسح بيانات الجهاز؟
  final bool wipeFails;
  final AppRuntime? _reuse;

  /// ترخيص الدليل الوهمي؛ `null` = لا دليل (بناء تطوير).
  final FakeLicenseService? licenses;

  /// تسجيل التجارب الوهمي عند الدليل؛ `null` = دليل بلا هذه الدالة.
  final FakeTrialClaims? claims;

  /// إرسال الاسم والرقم الوهمي؛ `null` = لا يُسألان.
  final FakeTrialContacts? contacts;

  /// هل يبدأ الجهاز تجربة جديدة؟ `null` = الافتراضي (كل المنصات عدا المتصفح).
  final bool? newTrialAllowed;

  /// ربط التجارب الوهمي؛ `null` = لا ربط.
  final FakeTrialLinks? links;

  /// مرحّل التجارب المربوطة الوهمي؛ `null` = لا مزامنة.
  final _RecordingRelay? relay;
  final TestClock clock;
  final MemoryJsonBox trialBox;
  final Map<String, MemoryJsonBox> boxes;
  final List<Uri> opened = [];

  final List<AppConfig?> started = [];
  final List<AppRuntime> stopped = [];
  final List<AppIdentity> wiped = [];
  SchoolConnection? connection;
  late final AppRuntime runtime;

  Future<void> mount() async {
    final reuse = _reuse;
    if (reuse != null) {
      runtime = reuse;
    } else {
      runtime = (await tester.runAsync(() => startTestRuntime(app: app)))!;
      addTearDown(() async {
        await tester.runAsync(() async {
          await runtime.auth.dispose();
          await runtime.db.close();
        });
      });
    }
    await tester.pumpWidget(
      SchoolBootstrap(
        app: app,
        tabs: _tabs,
        bakedConfig: baked,
        store: store,
        trial: TrialStore(trialBox, clock: clock.call),
        licenseService: licenses,
        trialClaims: claims,
        trialContacts: contacts,
        deviceHash: claims == null ? null : () async => 'a' * 64,
        newTrialAllowed: newTrialAllowed,
        trialLinks: links,
        trialRelay: relay,
        jsonBoxFor: (name) async => boxes.putIfAbsent(name, MemoryJsonBox.new),
        urlOpener: (uri) async {
          opened.add(uri);
          return true;
        },
        clock: clock.call,
        wrapApp: (child) => Builder(
          builder: (context) {
            connection = SchoolBootstrap.connectionOf(context);
            return wrap == null ? child : wrap!(child);
          },
        ),
        startRuntime: (app, config) async {
          started.add(config);
          if (failures > 0) {
            failures--;
            throw StateError('تعذّر التشغيل');
          }
          return runtime;
        },
        stopRuntime: (runtime) async => stopped.add(runtime),
        wipeData: (app) async {
          if (wipeFails) throw StateError('تعذّر المسح');
          wiped.add(app);
        },
      ),
    );
    await tester.pump();
    await tester.pump();
  }
}

/// مرحّل تجارب يسجّل ما يُرفع ويُسأل عنه.
class _RecordingRelay implements TrialRelay {
  final List<TrialRelayChange> pushed = [];
  int pulls = 0;

  @override
  Future<void> push(List<TrialRelayChange> changes) async =>
      pushed.addAll(changes);

  @override
  Future<TrialRelayPage> pull({required int after, required int limit}) async {
    pulls++;
    return const TrialRelayPage(account: 'A', rows: [], more: false);
  }
}

/// يمرّر شاشة البداية (900ms) وانتقالات الموجِّه حتى يستقر الإطار.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

/// حافظة وهمية: تُرجع [text] لـ`getData` وتسجّل ما يُنسخ في [copied].
void mockClipboard(WidgetTester tester, {String? text, List<String>? copied}) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') {
      return text == null ? null : {'text': text};
    }
    if (call.method == 'Clipboard.setData') {
      copied?.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

Future<void> connect(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField), code);
  await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
  await settle(tester);
}

void main() {
  group('إقلاع الجهاز', () {
    appTest('بناء مضمَّن الإعداد يتجاوز الربط ولا يسمح بتغيير المدرسة', (
      tester,
    ) async {
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        baked: const AppConfig(supabaseUrl: _urlA, supabaseAnonKey: _key),
      );
      await h.mount();
      await settle(tester);
      expect(h.started.single?.supabaseUrl, _urlA);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(h.connection!.canChangeSchool, isFalse);
      expect(h.store.calls, isEmpty, reason: 'لا يُكتب ربط لبناء مضمَّن');
    });

    appTest('جهاز غير مربوط يعرض الربط، ولا تجريب للأستاذ', (tester) async {
      final h = _Harness(tester, app: AppIdentity.teacher);
      await h.mount();
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
      expect(find.text('تجريب البرنامج'), findsNothing);
      expect(find.widgetWithText(ClayButton, 'مسح رمز QR'), findsNothing);
      expect(h.started, isEmpty);
    });

    appTest('لصق رمز صحيح يحفظ الربط ويشغّل التطبيق على مدرسته', (
      tester,
    ) async {
      final h = _Harness(tester, app: AppIdentity.teacher);
      await h.mount();
      await connect(tester, _a.code);
      expect(h.started.single?.supabaseUrl, _urlA);
      expect(h.started.single?.supabaseAnonKey, _key);
      expect(h.started.single?.schoolName, 'مدرسة أ');
      expect(h.store.pairing, _a);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(h.connection!.pairing, _a);
      expect(h.connection!.canChangeSchool, isTrue);
    });

    appTest('رمز غير صالح: رسالة عربية ولا يُشغَّل شيء ولا يُحفظ', (
      tester,
    ) async {
      final h = _Harness(tester, app: AppIdentity.teacher);
      await h.mount();
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
      await tester.pump();
      expect(find.text(PairingFailure.malformed.message), findsOneWidget);
      expect(h.started, isEmpty);
      expect(h.store.pairing, isNull);
    });

    appTest('مفتاح سري في الرمز يُرفض برسالة صريحة', (tester) async {
      final h = _Harness(tester, app: AppIdentity.teacher);
      await h.mount();
      final payload = jsonEncode({
        'v': 1,
        'u': _urlA,
        'k': 'sb_secret_abcdefghijklmnopqrstuv',
      });
      final code =
          'SCH1.${base64Url.encode(utf8.encode(payload)).replaceAll('=', '')}';
      await tester.enterText(find.byType(TextField), code);
      await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
      await tester.pump();
      expect(find.text(PairingFailure.secretKey.message), findsOneWidget);
      expect(h.started, isEmpty);
    });

    appTest('ربط محفوظ يُستعمل عند الإقلاع دون سؤال', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.student, store: store);
      await h.mount();
      await settle(tester);
      expect(h.started.single?.supabaseUrl, _urlA);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    appTest('شاشة الدخول بعد الربط برمز: «ربط الجهاز بمدرسة أخرى» يفكّ الربط', (
      tester,
    ) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.admin, store: store);
      await h.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('تغيير المدرسة'), findsNothing, reason: 'لا دليل');
      final link = find.text('ربط الجهاز بمدرسة أخرى');
      expect(link, findsOneWidget);

      await tester.ensureVisible(link);
      await tester.tap(link);
      await settle(tester);
      expect(store.calls, contains('clear'));
      expect(h.stopped, [h.runtime]);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
    });

    appTest('بناء مضمَّن الإعداد: شاشة الدخول بلا رابط تغيير الربط', (
      tester,
    ) async {
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        baked: const AppConfig(supabaseUrl: _urlA, supabaseAnonKey: _key),
      );
      await h.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('ربط الجهاز بمدرسة أخرى'), findsNothing);
      expect(find.text('تغيير المدرسة'), findsNothing);
    });

    appTest('الإدارة: تجريب البرنامج يُحفظ فلا تعود شاشة الربط', (
      tester,
    ) async {
      final h = _Harness(tester, app: AppIdentity.admin);
      await h.mount();
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      expect(find.text('ابدأ التجربة'), findsOneWidget, reason: 'يُشرح الشرط');
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(h.trialBox.value?['start'], isA<int>());
      expect(h.started.single, isNull, reason: 'تجربة بلا إعدادات خادم');
      expect(h.connection!.pairing, isNull);
      expect(h.connection!.canChangeSchool, isTrue);

      // إقلاع ثانٍ بالصندوق نفسه يتابع التجربة دون شاشة الربط.
      await tester.pumpWidget(const SizedBox());
      final again = _Harness(
        tester,
        app: AppIdentity.admin,
        store: h.store,
        reuse: h.runtime,
        trialBox: h.trialBox,
        clock: h.clock,
      );
      await again.mount();
      await settle(tester);
      expect(again.started.single, isNull);
      expect(find.text('ربط التطبيق بمدرستك'), findsNothing);
      expect(find.text('تجريب البرنامج'), findsNothing);
    });
  });

  group('تغيير المدرسة', () {
    appTest('يغلق القديمة ويفكّ الربط ثم يبدأ الجديدة', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.teacher, store: store);
      await h.mount();
      await settle(tester);

      unawaited(h.connection!.leaveSchool());
      await tester.pump();
      await tester.pump();
      expect(h.stopped, [h.runtime], reason: 'يُغلق بعد فكّ الواجهة');
      expect(store.calls, contains('clear'));
      expect(store.pairing, isNull);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);

      await connect(tester, _b.code);
      expect(h.started.map((c) => c?.supabaseUrl), [_urlA, _urlB]);
      expect(store.pairing, _b);
      expect(h.connection!.pairing, _b);
    });

    appTest('فشل التشغيل: شاشة خطأ ثم تنجح إعادة المحاولة', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        store: store,
        failures: 1,
      );
      await h.mount();
      expect(find.text('تعذّر تشغيل التطبيق'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'تغيير المدرسة'), findsOneWidget);
      await tester.tap(find.widgetWithText(ClayButton, 'إعادة المحاولة'));
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(h.started.length, 2);
    });

    appTest('فشل التشغيل في بناء مضمَّن لا يعرض تغيير المدرسة', (tester) async {
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        baked: const AppConfig(supabaseUrl: _urlA, supabaseAnonKey: _key),
        failures: 1,
      );
      await h.mount();
      expect(find.text('تعذّر تشغيل التطبيق'), findsOneWidget);
      expect(find.widgetWithText(ClayButton, 'تغيير المدرسة'), findsNothing);
    });
  });

  group('مسح بيانات هذا الجهاز', () {
    const reset = 'مسح بيانات هذا الجهاز';

    appTest('من شاشة الدخول: تأكيد ثم مسح كل شيء والعودة إلى الربط', (
      tester,
    ) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.student, store: store);
      await h.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);

      final link = find.text(reset);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.textContaining('لا يُمسّ شيء على خادم المدرسة'), findsOne);
      expect(
        find.text('هل أنت متأكد؟'),
        findsNothing,
        reason: 'لا بيانات معرّضة',
      );

      await tester.tap(find.widgetWithText(ClayButton, 'مسح وإعادة التعيين'));
      await settle(tester);

      expect(h.stopped, [h.runtime], reason: 'أُغلق وقت التشغيل قبل المسح');
      expect(h.wiped, [AppIdentity.student]);
      expect(store.calls, contains('clear'));
      expect(store.pairing, isNull);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
    });

    appTest('الإلغاء لا يمسح شيئاً', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.student, store: store);
      await h.mount();
      await settle(tester);
      final link = find.text(reset);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'إلغاء'));
      await tester.pumpAndSettle();

      expect(h.wiped, isEmpty);
      expect(h.stopped, isEmpty);
      expect(store.pairing, _a);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    appTest('تغييرات لم تُرسل: تحذير بعددها وتأكيد من خطوتين', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(tester, app: AppIdentity.student, store: store);
      await h.mount();
      await settle(tester);
      // صف في طابور الإرسال كأن تغييراً كُتب ولم يصل الخادم بعد.
      await runDb(
        tester,
        () => h.runtime.db
            .into(h.runtime.db.outbox)
            .insert(
              OutboxCompanion.insert(
                targetTable: 'subjects',
                rowId: 's1',
                payload: '{}',
                createdAt: 1,
              ),
            ),
      );
      final pending = await runDb(
        tester,
        () => countUnsyncedChanges(h.runtime.db),
      );
      expect(pending, greaterThan(0));

      final link = find.text(reset);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('لم يصل إلى الخادم بعد $pending تغيير'),
        findsOne,
      );

      await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
      await tester.pumpAndSettle();
      expect(find.text('هل أنت متأكد؟'), findsOneWidget);
      expect(h.wiped, isEmpty, reason: 'لم يؤكَّد بعد');

      await tester.tap(find.widgetWithText(ClayButton, 'نعم، امسح كل شيء'));
      await settle(tester);
      expect(h.wiped, [AppIdentity.student]);
    });

    appTest('فشل المسح: شاشة العطل وملف الربط ممسوح مع ذلك', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        store: store,
        wipeFails: true,
      );
      await h.mount();
      await settle(tester);
      final link = find.text(reset);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'مسح وإعادة التعيين'));
      await settle(tester);

      expect(find.text('تعذّر تشغيل التطبيق'), findsOneWidget);
      expect(store.pairing, isNull, reason: 'لا يعود الجهاز إلى مدرسة قديمة');
      expect(find.text(reset), findsOneWidget, reason: 'يمكن المحاولة ثانية');
    });

    appTest('شاشة العطل تعرض الزر: قاعدة تالفة تُصلح بالمسح', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(
        tester,
        app: AppIdentity.student,
        store: store,
        failures: 1,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('تعذّر تشغيل التطبيق'), findsOneWidget);

      await tester.tap(find.text(reset));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'مسح وإعادة التعيين'));
      await settle(tester);

      expect(h.wiped, [AppIdentity.student]);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
    });
  });

  group('شاشة الربط', () {
    appTest('اللصق من الحافظة يربط مباشرة', (tester) async {
      mockClipboard(tester, text: '  ${_a.code}\n');
      final paired = <SchoolPairing>[];
      await tester.pumpWidget(
        ClayApp(
          app: AppIdentity.teacher,
          home: PairingScreen(
            app: AppIdentity.teacher,
            onPair: (p) async => paired.add(p),
          ),
        ),
      );
      await tester.tap(find.widgetWithText(ClayButton, 'لصق الرمز من الحافظة'));
      await tester.pumpAndSettle();
      expect(paired, [_a]);
    });

    appTest('حافظة فارغة تعطي رسالة لا ربطاً', (tester) async {
      mockClipboard(tester);
      final paired = <SchoolPairing>[];
      await tester.pumpWidget(
        ClayApp(
          app: AppIdentity.teacher,
          home: PairingScreen(
            app: AppIdentity.teacher,
            onPair: (p) async => paired.add(p),
          ),
        ),
      );
      await tester.tap(find.widgetWithText(ClayButton, 'لصق الرمز من الحافظة'));
      await tester.pumpAndSettle();
      expect(find.text(PairingFailure.empty.message), findsOneWidget);
      expect(paired, isEmpty);
    });

    appTest('فشل الاتصال بعد الربط يُعرض ويبقى الزر قابلاً للمحاولة', (
      tester,
    ) async {
      await tester.pumpWidget(
        ClayApp(
          app: AppIdentity.teacher,
          home: PairingScreen(
            app: AppIdentity.teacher,
            onPair: (_) async => throw StateError('لا شبكة'),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), _a.code);
      await tester.tap(find.widgetWithText(ClayButton, 'ربط'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذّر تشغيل التطبيق'), findsOneWidget);
      expect(
        tester
            .widget<ClayButton>(find.widgetWithText(ClayButton, 'ربط'))
            .enabled,
        isTrue,
      );
    });

    appTest('المسح بالكاميرا: يتجاهل ما ليس رمز مدرسة ثم يربط بالصحيح', (
      tester,
    ) async {
      final source = FakeQrSource();
      final paired = <SchoolPairing>[];
      await tester.pumpWidget(
        ClayApp(
          app: AppIdentity.teacher,
          home: PairingScreen(
            app: AppIdentity.teacher,
            onPair: (p) async => paired.add(p),
            cameraFactory: () => source,
          ),
        ),
      );
      await tester.tap(find.widgetWithText(ClayButton, 'مسح رمز QR'));
      await tester.pumpAndSettle();
      expect(find.text('امسح رمز المدرسة'), findsOneWidget);
      expect(source.started, isTrue);

      source.emit('T-ABCDEFGHJK');
      // بمدة: pump بلا مدة لا يفرّغ microtasks إن لم يكن هناك إطار مجدول.
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.text(PairingFailure.malformed.message), findsOneWidget);
      expect(paired, isEmpty);

      source.emit(_a.code);
      await tester.pumpAndSettle();
      expect(paired, [_a]);
      expect(source.disposed, isTrue);
      expect(find.text('امسح رمز المدرسة'), findsNothing);
    });
  });

  group('قسم المدرسة في حسابي', () {
    Widget section(Widget _) => const ClayApp(
      app: AppIdentity.admin,
      home: Scaffold(body: SchoolConnectionSection()),
    );

    appTest('الإدارة ترى رمز الربط وتنسخه ثم تغيّر المدرسة', (tester) async {
      final copied = <String>[];
      mockClipboard(tester, copied: copied);
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        store: store,
        wrap: section,
      );
      await h.mount();
      await settle(tester);

      await tester.tap(
        find.widgetWithText(ClayButton, 'رمز ربط الأجهزة الأخرى'),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ClayQrCode>(find.byType(ClayQrCode)).data,
        _a.code,
        reason: 'رمز QR هو الرمز نفسه الذي يُلصق',
      );
      await tester.tap(find.widgetWithText(ClayButton, 'نسخ الرمز'));
      await tester.pump();
      expect(copied, [_a.code]);
      await tester.tap(find.widgetWithText(ClayButton, 'إغلاق'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ClayButton, 'تغيير المدرسة'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(store.calls, contains('clear'));
      expect(h.stopped, [h.runtime]);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
    });

    appTest('الأستاذ يغيّر المدرسة فقط ولا يرى رمز الربط', (tester) async {
      final store = MemoryPairingStore()..pairing = _a;
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        store: store,
        wrap: (_) => const ClayApp(
          app: AppIdentity.teacher,
          home: Scaffold(body: SchoolConnectionSection()),
        ),
      );
      await h.mount();
      await settle(tester);
      expect(find.text('رمز ربط الأجهزة الأخرى'), findsNothing);
      expect(find.text('تغيير المدرسة'), findsOneWidget);
    });

    appTest('بناء مضمَّن الإعداد لا يعرض القسم', (tester) async {
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        baked: const AppConfig(supabaseUrl: _urlA, supabaseAnonKey: _key),
        wrap: section,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('رمز ربط الأجهزة الأخرى'), findsNothing);
      expect(find.text('تغيير المدرسة'), findsNothing);
    });

    appTest('التجربة المحلية: «ربط بمدرسة» ولا رمز ربط', (tester) async {
      final trialBox = MemoryJsonBox({
        'v': 1,
        'start': DateTime.utc(2026, 12, 6, 10).millisecondsSinceEpoch,
        'seen': DateTime.utc(2026, 12, 6, 10).millisecondsSinceEpoch,
      });
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: trialBox,
        wrap: section,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('ربط بمدرسة'), findsOneWidget);
      expect(find.text('رمز ربط الأجهزة الأخرى'), findsNothing);
    });
  });

  group('التجربة المحلية والترخيص', () {
    Future<_Harness> startTrial(
      WidgetTester tester, {
      MemoryJsonBox? trialBox,
      TestClock? clock,
      AppRuntime? reuse,
      FakeTrialClaims? claims,
    }) async {
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: trialBox,
        clock: clock,
        reuse: reuse,
        claims: claims,
      );
      await h.mount();
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      return h;
    }

    const haveSchool = 'لدي مدرسة: تسجيل الدخول';

    /// وقت تشغيل التجربة الحقيقي (بوابة محلية)، لا بوابة خادم وهمية.
    Future<AppRuntime> localRuntime(WidgetTester tester) async {
      final runtime = (await tester.runAsync(
        () => startTestRuntime(localMode: true),
      ))!;
      addTearDown(
        () => tester.runAsync(() async {
          await runtime.auth.dispose();
          await runtime.db.close();
        }),
      );
      return runtime;
    }

    Future<void> tapVisible(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await settle(tester);
    }

    appTest(
      'من «إعداد أول مرة»: «لدي مدرسة» يرجع إلى أول شاشة، والتجربة تُتابَع',
      (tester) async {
        final h = await startTrial(tester, reuse: await localRuntime(tester));
        expect(find.text('إعداد أول مرة'), findsOneWidget);
        final before = h.trialBox.value;

        await tapVisible(tester, find.widgetWithText(ClayButton, haveSchool));
        expect(h.stopped, [h.runtime]);
        expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
        expect(find.text('إعداد أول مرة'), findsNothing);
        expect(h.wiped, isEmpty);
        expect(h.trialBox.value, before, reason: 'أيام التجربة كما كانت');

        await tapVisible(
          tester,
          find.widgetWithText(ClayButton, 'متابعة التجربة'),
        );
        expect(h.started, [null, null]);
        expect(find.text('إعداد أول مرة'), findsOneWidget);
      },
    );

    appTest('بعد مسح الجهاز والتجربة جارية: الطريق إلى أول شاشة موجود', (
      tester,
    ) async {
      final h = await startTrial(tester, reuse: await localRuntime(tester));
      await tapVisible(tester, find.text('مسح بيانات هذا الجهاز'));
      await tester.tap(find.widgetWithText(ClayButton, 'متابعة'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ClayButton, 'نعم، امسح كل شيء'));
      await settle(tester);
      expect(h.wiped, [AppIdentity.admin]);
      expect(
        find.text('إعداد أول مرة'),
        findsOneWidget,
        reason: 'التجربة باقية بعد المسح فتفتح وحدها',
      );
      await tapVisible(tester, find.widgetWithText(ClayButton, haveSchool));
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
    });

    appTest('بعد «خروج» من التجربة: «لدي مدرسة»، وحسابه باقٍ حين يتابعها', (
      tester,
    ) async {
      final runtime = await localRuntime(tester);
      await tester.runAsync(
        () => runtime.localGateway!.createFirstOwner(
          email: '0550123456',
          displayName: 'عمر',
          password: 'trial-pass-1',
        ),
      );
      final h = await startTrial(tester, reuse: runtime);
      expect(find.text('تسجيل الدخول'), findsOneWidget);

      await tapVisible(tester, find.widgetWithText(ClayButton, haveSchool));
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
      await tapVisible(
        tester,
        find.widgetWithText(ClayButton, 'متابعة التجربة'),
      );
      expect(h.started, [null, null]);
      expect(find.text('إعداد أول مرة'), findsNothing);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    LicenseInfo deposit(TestClock clock, Duration left) => LicenseInfo(
      kind: LicenseKind.deposit,
      until: clock.now.add(left),
      serverNow: clock.now,
    );

    appTest('تنتهي التجربة أثناء العمل فيتوقف التطبيق ويبقى «لدي مدرسة»', (
      tester,
    ) async {
      final h = await startTrial(tester);
      expect(find.text('انتهت أيام التجربة'), findsNothing);

      h.clock.now = h.clock.now.add(const Duration(days: 8));
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
      expect(find.textContaining('9000'), findsOneWidget);
      expect(find.textContaining('36000'), findsOneWidget);
      expect(find.text('صفحة الرئيسية'), findsNothing);

      // «لدي مدرسة» يغلق التجربة ويعرض الدخول، وتجريب البرنامج صار «انتهت أيام التجربة».
      unawaited(h.connection!.leaveSchool());
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(h.stopped, [h.runtime]);
    });

    appTest('التجربة تُسجَّل عند الدليل ببصمة الجهاز عند بدئها', (
      tester,
    ) async {
      final claims = FakeTrialClaims();
      final h = await startTrial(tester, claims: claims);
      expect(claims.claimed, isNotEmpty);
      expect(claims.claimed.first, 'a' * 64);
      expect(h.started.single, isNull);
      expect(find.text('انتهت أيام التجربة'), findsNothing);
    });

    appTest('جهاز جُرّب عليه قبل إعادة التثبيت: لا تبدأ تجربة جديدة', (
      tester,
    ) async {
      // بساعة الاختبار لا بساعة الجهاز: الساعة الثابتة تتأخر عن الحقيقية فتصير «قبل عشرة أيام» داخل التجربة.
      final clock = TestClock();
      final claims = FakeTrialClaims()
        ..firstStart = clock.now.subtract(const Duration(days: 10));
      final h = await startTrial(tester, claims: claims, clock: clock);
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
      expect(h.started, isEmpty, reason: 'لا تشغيل للتجربة');
      expect(find.text('صفحة الرئيسية'), findsNothing);
    });

    appTest('بدء تجربة جديدة دون إنترنت مرفوض حين يكون الدليل مضمَّناً', (
      tester,
    ) async {
      final claims = FakeTrialClaims()..offline = true;
      final h = await startTrial(tester, claims: claims);
      expect(h.started, isEmpty, reason: 'لا تجربة دون جواب الدليل');
      expect(h.trialBox.value, isNull);
      expect(
        find.text(
          'يلزم اتصال بالإنترنت لبدء التجربة أول مرة. أعد المحاولة بعد الاتصال.',
        ),
        findsOneWidget,
      );

      // بعد الاتصال تبدأ.
      claims.offline = false;
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(h.started.single, isNull);
      expect(h.trialBox.value?['start'], isA<int>());
    });

    appTest('بلا دليل (بناء التطوير) تبدأ التجربة دون إنترنت كما كانت', (
      tester,
    ) async {
      final h = await startTrial(tester);
      expect(h.started.single, isNull);
      expect(h.trialBox.value?['start'], isA<int>());
    });

    appTest('جهاز فُرمت بعد تجربة: يتبنّى تجربته المنتهية دون أن يضغط شيئاً', (
      tester,
    ) async {
      final clock = TestClock();
      final claims = FakeTrialClaims()
        ..unknownDevice = false
        ..firstStart = clock.now.subtract(const Duration(days: 10));
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        clock: clock,
        claims: claims,
      );
      await h.mount();
      await settle(tester);
      expect(claims.calls.single.start, isFalse, reason: 'سؤال دون بدء');
      expect(find.widgetWithText(ClayButton, 'تجريب البرنامج'), findsNothing);
      expect(
        find.widgetWithText(ClayButton, 'انتهت أيام التجربة'),
        findsOneWidget,
      );
      expect(h.trialBox.value?['start'], isA<int>());
      expect(h.started, isEmpty);
    });

    appTest('جهاز لم يجرّب: السؤال الصامت لا يبدأ تجربة', (tester) async {
      final claims = FakeTrialClaims();
      final h = _Harness(tester, app: AppIdentity.admin, claims: claims);
      await h.mount();
      await settle(tester);
      expect(claims.calls.single.start, isFalse);
      expect(h.trialBox.value, isNull);
      expect(find.widgetWithText(ClayButton, 'تجريب البرنامج'), findsOneWidget);
    });

    appTest('المتصفح لا يبدأ تجربة جديدة ويُدلّ على ربط تجربة الجهاز', (
      tester,
    ) async {
      final claims = FakeTrialClaims();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        claims: claims,
        newTrialAllowed: false,
      );
      await h.mount();
      await settle(tester);
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(h.started, isEmpty);
      expect(h.trialBox.value, isNull);
      expect(claims.calls.where((c) => c.start), isEmpty);
      expect(find.textContaining('ربط تجربة الجهاز'), findsOneWidget);
    });

    appTest('الدليل يعرف الاسم والرقم من جهاز مربوط: لا يُسألان', (
      tester,
    ) async {
      final contacts = FakeTrialContacts();
      final claims = FakeTrialClaims()..contactKnown = true;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        claims: claims,
        contacts: contacts,
      );
      await h.mount();
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(find.text('قبل أن تجرّب'), findsNothing);
      expect(h.started.single, isNull);
      expect(contacts.sent, isEmpty);
    });

    appTest('التجربة الجارية ترسل أعداد قاعدتها واسم مدرستها للمطوّر', (
      tester,
    ) async {
      final claims = FakeTrialClaims();
      final h = await startTrial(tester, claims: claims);
      expect(h.started.single, isNull);
      await tester.runAsync(() async {
        for (var i = 0; i < 20; i++) {
          if (claims.calls.any((c) => c.stats != null)) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      final withStats = claims.calls.where((c) => c.stats != null);
      expect(withStats, isNotEmpty);
      expect(
        withStats.last.stats!.keys,
        containsAll(['students', 'teachers', 'groups']),
      );
    });

    appTest('تجربة جارية يعرف الدليل أنها أقدم: تنتهي في موعدها الحقيقي', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      final claims = FakeTrialClaims()
        ..firstStart = clock.now.subtract(const Duration(days: 8));
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        claims: claims,
      );
      await h.mount();
      await settle(tester);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(claims.claimed, isNotEmpty);
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
    });

    appTest('تجربة انتهت فمدّدها المطوّر: تعود جارية عند فتح التطبيق', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 8));
      final claims = FakeTrialClaims()
        ..firstStart = clock.now.subtract(const Duration(days: 8))
        ..days = 14;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        claims: claims,
      );
      await h.mount();
      await settle(tester);
      expect(claims.claimed, isNotEmpty);
      expect(find.text('انتهت أيام التجربة'), findsNothing);
      expect(h.started, hasLength(1), reason: 'التجربة تعمل من جديد');
    });

    appTest('تجربة انتهت ولم يمدّدها المطوّر: تبقى منتهية', (tester) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 8));
      final claims = FakeTrialClaims()
        ..firstStart = clock.now.subtract(const Duration(days: 8))
        ..days = 7;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        claims: claims,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
      expect(h.started, isEmpty);
    });

    Future<void> fillContact(WidgetTester tester, String button) async {
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(ClayTextField, 'اسمك'),
          matching: find.byType(TextField),
        ),
        'كريم',
      );
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(ClayTextField, 'رقم هاتفك'),
          matching: find.byType(TextField),
        ),
        '0550 12 34 56',
      );
      final send = find.widgetWithText(ClayButton, button);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await settle(tester);
    }

    appTest('بدء التجربة يسأل الاسم والرقم مرة ويرسلهما ببصمة الجهاز', (
      tester,
    ) async {
      final contacts = FakeTrialContacts();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        claims: FakeTrialClaims(),
        contacts: contacts,
      );
      await h.mount();
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(find.text('قبل أن تجرّب'), findsOneWidget);
      expect(h.started, isEmpty, reason: 'لا تجربة قبل الاسم والرقم');

      // رقم خاطئ يُرفض.
      final send = find.widgetWithText(ClayButton, 'متابعة التجربة');
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(ClayTextField, 'رقم هاتفك'),
          matching: find.byType(TextField),
        ),
        '123',
      );
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('أدخل اسمك'), findsOneWidget);
      expect(h.started, isEmpty);

      await fillContact(tester, 'متابعة التجربة');
      expect(h.started.single, isNull);
      expect(find.text('قبل أن تجرّب'), findsNothing);
      expect(contacts.sent.single, (
        device: 'a' * 64,
        name: 'كريم',
        phone: '0550123456',
      ));
      expect(h.boxes['trial_contact_admin']!.value?['sent'], isTrue);
    });

    appTest('تجربة جارية من إصدار سابق: يُسأل الاسم والرقم عند الإقلاع', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      final contacts = FakeTrialContacts()..offline = true;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        contacts: contacts,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('قبل أن تجرّب'), findsOneWidget);
      expect(h.started, isEmpty);

      // دون إنترنت: تُتابَع التجربة ويُحفظان على الجهاز ليُرسلا لاحقاً.
      await fillContact(tester, 'متابعة التجربة');
      expect(h.started.single, isNull);
      expect(contacts.sent, isEmpty);
      final saved = h.boxes['trial_contact_admin']!.value!;
      expect(saved['sent'], isFalse);
      // جهاز بلا بصمة: معرّف محلي ثابت.
      final localId = saved['id'];
      expect(localId, matches(RegExp(r'^[0-9a-f]{64}$')));

      contacts.offline = false;
      await tester.pumpWidget(const SizedBox());
      final again = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        contacts: contacts,
        boxes: h.boxes,
        reuse: h.runtime,
      );
      await again.mount();
      await settle(tester);
      expect(find.text('قبل أن تجرّب'), findsNothing, reason: 'مرة واحدة');
      expect(again.started.single, isNull);
      expect(contacts.sent.single.name, 'كريم');
      expect(contacts.sent.single.device, localId);
      expect(h.boxes['trial_contact_admin']!.value?['sent'], isTrue);
    });

    appTest('تجربة انتهت قبل التحديث: شاشة الانتهاء تسأل الاسم والرقم', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 20));
      final contacts = FakeTrialContacts();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
        claims: FakeTrialClaims(),
        contacts: contacts,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
      await fillContact(tester, 'أرسل اسمي ورقمي');
      expect(
        find.byKey(const ValueKey('trial-contact-thanks')),
        findsOneWidget,
      );
      expect(contacts.sent.single.phone, '0550123456');
      expect(h.started, isEmpty, reason: 'تبقى متوقفة');
      expect(find.text('اطلب مدرستك الحقيقية (واتساب)'), findsOneWidget);
    });

    appTest('جهاز انتهت تجربته: شاشة الانتهاء عند الإقلاع بلا تشغيل', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 8));
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('انتهت أيام التجربة'), findsOneWidget);
      expect(h.started, isEmpty);

      // الدخول بحساب مدرسة حقيقية متاح، والتجربة لا تُعاد.
      await tester.tap(
        find.widgetWithText(ClayButton, 'لدي مدرسة: تسجيل الدخول'),
      );
      await settle(tester);
      expect(find.text('ربط التطبيق بمدرستك'), findsOneWidget);
      final again = find.widgetWithText(ClayButton, 'انتهت أيام التجربة');
      await tester.ensureVisible(again);
      await tester.tap(again);
      await settle(tester);
      expect(find.text('اطلب مدرستك الحقيقية (واتساب)'), findsOneWidget);
      expect(h.started, isEmpty, reason: 'لا تجربة ثانية');
    });

    appTest('طلب المدرسة الحقيقية يفتح واتساب برقم الدفع ورسالة العربون', (
      tester,
    ) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 8));
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
      );
      await h.mount();
      await settle(tester);
      await tester.tap(
        find.widgetWithText(ClayButton, 'اطلب مدرستك الحقيقية (واتساب)'),
      );
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'مدرسة النور');
      await tester.enterText(fields.at(1), '0550123456');
      await tester.tap(find.widgetWithText(ClayButton, 'فتح واتساب'));
      await tester.pumpAndSettle();
      final uri = h.opened.single;
      expect(uri.host, 'wa.me');
      expect(uri.path, '/213774752368');
      final text = uri.queryParameters['text']!;
      expect(text, contains('مدرسة النور'));
      expect(text, contains('0550123456'));
      expect(text, contains('9000'));
    });

    appTest('نموذج الطلب يرفض اسماً فارغاً وهاتفاً خاطئاً', (tester) async {
      final clock = TestClock();
      final box = MemoryJsonBox({
        'v': 1,
        'start': clock.now.millisecondsSinceEpoch,
        'seen': clock.now.millisecondsSinceEpoch,
      });
      clock.now = clock.now.add(const Duration(days: 8));
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        trialBox: box,
        clock: clock,
      );
      await h.mount();
      await settle(tester);
      await tester.tap(
        find.widgetWithText(ClayButton, 'اطلب مدرستك الحقيقية (واتساب)'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'فتح واتساب'));
      await tester.pumpAndSettle();
      expect(find.text('أدخل اسم مدرستك'), findsOneWidget);
      expect(find.text('أدخل رقم هاتف صحيحاً'), findsOneWidget);
      expect(h.opened, isEmpty);
    });

    appTest('مدرسة مدفوعة كاملة أو غير مسجَّلة: لا حجب ولا شيء يظهر', (
      tester,
    ) async {
      final licenses = FakeLicenseService();
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      await h.mount();
      await settle(tester);
      expect(licenses.asked, [_urlA], reason: 'يسأل الدليل بعنوان المدرسة');
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('انتهى شهر العربون'), findsNothing);

      licenses.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: h.clock.now,
      );
      h.clock.now = h.clock.now.add(const Duration(days: 500));
      await tester.pump(const Duration(hours: 2));
      await tester.pumpAndSettle();
      expect(find.text('انتهى شهر العربون'), findsNothing);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    appTest('مفاتيح ميزات المدرسة تصل التطبيق من الترخيص وتتغيّر معه', (
      tester,
    ) async {
      final seen = <SchoolFeatureSwitches>[];
      final licenses = FakeLicenseService()
        ..info = LicenseInfo(
          kind: LicenseKind.perpetual,
          serverNow: DateTime.utc(2026, 12, 13),
          features: const SchoolFeatureSwitches({'assistant': false}),
        );
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
        wrap: (child) => Consumer(
          builder: (context, ref, _) {
            seen.add(ref.watch(schoolFeatureSwitchesProvider));
            return child;
          },
        ),
      );
      await h.mount();
      await settle(tester);
      expect(seen.last.isOn(SchoolFeatureKeys.assistant), isFalse);

      // أعادها المطوّر إلى الافتراضي: تصل في الفحص التالي (كل ساعة).
      licenses.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: DateTime.utc(2026, 12, 13, 2),
      );
      await tester.pump(const Duration(hours: 2));
      await tester.pumpAndSettle();
      expect(seen.last, SchoolFeatureSwitches.none);
    });

    appTest('الإدارة: انتهى شهر العربون فيتوقف ويُطلب الباقي بواتساب', (
      tester,
    ) async {
      final licenses = FakeLicenseService();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      licenses.info = deposit(h.clock, const Duration(days: -1));
      await h.mount();
      await settle(tester);
      expect(find.text('انتهى شهر العربون'), findsOneWidget);
      expect(find.textContaining('36000'), findsOneWidget);
      expect(find.text('تسجيل الدخول'), findsNothing);

      await tester.tap(find.widgetWithText(ClayButton, 'ادفع الباقي (واتساب)'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'فتح واتساب'));
      await tester.pumpAndSettle();
      final uri = h.opened.single;
      expect(uri.path, '/213774752368');
      final text = uri.queryParameters['text']!;
      expect(text, contains('مدرسة أ'));
      expect(text, contains('36000'));
    });

    appTest('الأستاذ: الحجب بلا زر دفع ويُحال إلى الإدارة', (tester) async {
      final licenses = FakeLicenseService();
      final h = _Harness(
        tester,
        app: AppIdentity.teacher,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      licenses.info = deposit(h.clock, const Duration(days: -1));
      await h.mount();
      await settle(tester);
      expect(find.text('انتهى شهر العربون'), findsOneWidget);
      expect(find.textContaining('أبلغ إدارة المدرسة'), findsOneWidget);
      expect(find.text('ادفع الباقي (واتساب)'), findsNothing);
    });

    appTest('الدفع يرفع الحجب عند «تحقق من الدفع»، وإلا رسالة واضحة', (
      tester,
    ) async {
      final licenses = FakeLicenseService();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      licenses.info = deposit(h.clock, const Duration(days: -1));
      await h.mount();
      await settle(tester);

      await tester.tap(find.widgetWithText(ClayButton, 'تحقق من الدفع'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لم يصل تأكيد الدفع'), findsOneWidget);

      licenses.offline = true;
      await tester.tap(find.widgetWithText(ClayButton, 'تحقق من الدفع'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذّر الاتصال بالإنترنت'), findsOneWidget);
      expect(find.text('انتهى شهر العربون'), findsOneWidget);

      licenses
        ..offline = false
        ..info = LicenseInfo(
          kind: LicenseKind.perpetual,
          serverNow: h.clock.now,
        );
      await tester.tap(find.widgetWithText(ClayButton, 'تحقق من الدفع'));
      await settle(tester);
      expect(find.text('انتهى شهر العربون'), findsNothing);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    appTest('عربون ساريّ ثم يُغلق دون إنترنت بعد انتهائه (من المحفوظ)', (
      tester,
    ) async {
      final licenses = FakeLicenseService();
      final first = _Harness(
        tester,
        app: AppIdentity.admin,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      licenses.info = deposit(first.clock, const Duration(days: 10));
      await first.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      // بعد أربعين يوماً وبلا إنترنت: المحفوظ يكفي للحجب.
      licenses.offline = true;
      first.clock.now = first.clock.now.add(const Duration(days: 40));
      final second = _Harness(
        tester,
        app: AppIdentity.admin,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
        clock: first.clock,
        boxes: first.boxes,
        reuse: first.runtime,
      );
      await second.mount();
      await settle(tester);
      expect(find.text('انتهى شهر العربون'), findsOneWidget);
    });

    appTest('بناء مضمَّن الإعداد لا يُسأل عن ترخيصه', (tester) async {
      final licenses = FakeLicenseService();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        baked: const AppConfig(supabaseUrl: _urlA, supabaseAnonKey: _key),
        licenses: licenses,
      );
      licenses.info = deposit(h.clock, const Duration(days: -1));
      await h.mount();
      await settle(tester);
      expect(licenses.asked, isEmpty);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });

    appTest('الدليل لا يردّ ولا محفوظ: لا يُحجب أحد', (tester) async {
      final licenses = FakeLicenseService()..offline = true;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        store: MemoryPairingStore()..pairing = _a,
        licenses: licenses,
      );
      await h.mount();
      await settle(tester);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
    });
  });

  group('ربط تجارب الأجهزة', () {
    Future<_Harness> linkWithCode(
      WidgetTester tester,
      TrialLinkOutcome outcome, {
      FakeTrialContacts? contacts,
      TestClock? clock,
      _RecordingRelay? relay,
    }) async {
      final links = FakeTrialLinks()..outcome = outcome;
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        // بعد الربط يعيد الدليل الحساب نفسه بأجهزته.
        claims: FakeTrialClaims()
          ..devices = outcome.claim?.devices ?? 1
          ..contactKnown = outcome.claim?.contactKnown ?? false
          ..firstStart = outcome.claim?.startedAt
          ..converted = outcome.claim?.converted,
        contacts: contacts,
        links: links,
        relay: relay,
        clock: clock,
      );
      await h.mount();
      await settle(tester);
      final entry = find.text('ربط تجربة الجهاز');
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'إدخال رمز'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '123456');
      await tester.tap(find.widgetWithText(ClayButton, 'ربط').last);
      await settle(tester);
      return h;
    }

    appTest('بلا ربط عند الدليل لا تظهر الخانة', (tester) async {
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        claims: FakeTrialClaims(),
      );
      await h.mount();
      await settle(tester);
      expect(find.text('ربط تجربة الجهاز'), findsNothing);
    });

    appTest('رمز تجربة سارية: يدخل التجربة دون الاسم والرقم المعروفين', (
      tester,
    ) async {
      final clock = TestClock();
      final contacts = FakeTrialContacts();
      final h = await linkWithCode(
        tester,
        TrialLinkOutcome.linked(
          TrialClaim(
            clock.now.subtract(const Duration(days: 1)),
            devices: 2,
            contactKnown: true,
            linked: true,
          ),
        ),
        contacts: contacts,
        clock: clock,
      );
      expect(find.text('قبل أن تجرّب'), findsNothing);
      expect(h.started.single, isNull);
      expect(
        h.trialBox.value?['start'],
        clock.now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      );
      // البطاقة العليا تذكر الأجهزة (trial_link_test).
      expect(h.connection, isNotNull);
    });

    appTest(
      'بعد الربط تبدأ مزامنة التجربة: يُرفع ما على الجهاز ويُسحب ما على غيره',
      (tester) async {
        final clock = TestClock();
        final relay = _RecordingRelay();
        final h = await linkWithCode(
          tester,
          TrialLinkOutcome.linked(
            TrialClaim(
              clock.now.subtract(const Duration(days: 1)),
              devices: 2,
              contactKnown: true,
              linked: true,
            ),
          ),
          clock: clock,
          relay: relay,
        );
        expect(h.started.single, isNull);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
        expect(relay.pulls, greaterThan(0));
        expect(
          await tester.runAsync(() => TrialSyncEngine.isEnabled(h.runtime.db)),
          isTrue,
        );
      },
    );

    appTest('الخروج إلى أول شاشة يوقف المزامنة، ومتابعة التجربة تعيدها', (
      tester,
    ) async {
      final clock = TestClock();
      final relay = _RecordingRelay();
      final h = await linkWithCode(
        tester,
        TrialLinkOutcome.linked(
          TrialClaim(
            clock.now.subtract(const Duration(days: 1)),
            devices: 2,
            contactKnown: true,
            linked: true,
          ),
        ),
        clock: clock,
        relay: relay,
      );
      Future<void> rounds() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pump(SchoolBootstrap.trialSyncInterval);
        }
      }

      await rounds();
      expect(relay.pulls, greaterThan(0));

      unawaited(h.connection!.leaveSchool());
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await settle(tester);
      expect(h.stopped, [h.runtime]);
      final paused = relay.pulls;
      await rounds();
      expect(relay.pulls, paused, reason: 'لا مزامنة بعد إغلاق التجربة');

      final resume = find.widgetWithText(ClayButton, 'متابعة التجربة');
      await tester.ensureVisible(resume);
      await tester.tap(resume);
      await settle(tester);
      await rounds();
      expect(relay.pulls, greaterThan(paused));
    });

    appTest('تجربة على جهاز واحد لا تُزامَن', (tester) async {
      final relay = _RecordingRelay();
      final h = _Harness(
        tester,
        app: AppIdentity.admin,
        claims: FakeTrialClaims(),
        links: FakeTrialLinks(),
        relay: relay,
      );
      await h.mount();
      await settle(tester);
      final trial = find.widgetWithText(ClayButton, 'تجريب البرنامج');
      await tester.ensureVisible(trial);
      await tester.tap(trial);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'ابدأ التجربة'));
      await settle(tester);
      expect(h.started, [null], reason: 'التجربة بدأت');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(relay.pulls, 0);
      expect(relay.pushed, isEmpty);
    });

    appTest('رمز تجربة منتهية: شاشة انتهاء التجربة', (tester) async {
      final clock = TestClock();
      final h = await linkWithCode(
        tester,
        TrialLinkOutcome.linked(
          TrialClaim(
            clock.now.subtract(const Duration(days: 9)),
            devices: 2,
            contactKnown: true,
          ),
        ),
        clock: clock,
      );
      expect(find.text('انتهت أيام التجربة'), findsWidgets);
      expect(h.started, isEmpty);
    });

    appTest('حساب حوّله المطوّر: شاشة الدخول ببطاقة «مدرستك جاهزة»', (
      tester,
    ) async {
      final clock = TestClock();
      final h = await linkWithCode(
        tester,
        TrialLinkOutcome.linked(
          TrialClaim(
            clock.now.subtract(const Duration(days: 9)),
            contactKnown: true,
            converted: const TrialConversion(
              school: 'مدرسة النور',
              phoneHint: '05•••••368',
            ),
          ),
        ),
        clock: clock,
      );
      expect(h.started, isEmpty);
      expect(find.byKey(const ValueKey('trial-converted')), findsOneWidget);
      expect(find.textContaining('05•••••368'), findsOneWidget);
    });

    appTest('رمز خاطئ يبقى في الحوار برسالته', (tester) async {
      final h = await linkWithCode(
        tester,
        const TrialLinkOutcome.failed(TrialLinkFailure.invalid),
      );
      expect(find.text('الرمز غير صحيح أو انتهت صلاحيته'), findsOneWidget);
      expect(h.started, isEmpty);
    });
  });
}
