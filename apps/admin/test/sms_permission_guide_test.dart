import 'dart:async';
import 'dart:ui' as ui;

import 'package:admin/screens/sms_permission_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_sms/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'groups_screens_test.dart' hide main;
import 'sms_auto_sender_test.dart' hide main;

/// هاتف أندرويد وهمي: [restricted] منع الإعدادات المحظورة، ومعه يُرفض كل طلب بصمت.
class _Phone with GrantedSmsPermissions {
  _Phone({this.sdk = 35, this.restricted = true});

  final int sdk;
  bool restricted;
  bool floatingSupported = true;
  final Set<SmsPermission> granted = {};

  /// ما يضغطه الزبون في نافذة النظام: `true` سماح.
  bool answer = true;
  bool rationale = false;
  final List<SmsPermission> asked = [];
  int autoRequests = 0;
  final List<bool> settingsOpened = [];
  final List<String> sent = [];

  @override
  Future<SmsPermissionStatus> permissionStatus() async => SmsPermissionStatus(
    sms: granted.contains(SmsPermission.sms),
    phone: granted.contains(SmsPermission.phone),
    notifications: granted.contains(SmsPermission.notifications),
    smsRationale: rationale,
    sdk: sdk,
    fromStore: false,
  );

  @override
  Future<bool> hasPermissions() async => (await permissionStatus()).canSend;

  @override
  Future<bool> requestPermissions() async {
    autoRequests++;
    return hasPermissions();
  }

  @override
  Future<void> requestPermission(SmsPermission permission) async {
    asked.add(permission);
    if (permission == SmsPermission.sms && restricted) return;
    if (answer) {
      granted.add(permission);
      rationale = false;
    } else {
      rationale = true;
    }
  }

  @override
  Future<bool> openAppSettings({required bool floating}) async {
    if (floating && !floatingSupported) return false;
    settingsOpened.add(floating);
    return true;
  }

  @override
  Future<List<SmsSimCard>> availableSimCards() async => const [
    SmsSimCard(
      slotIndex: 0,
      subscriptionId: 1,
      displayName: 'SIM',
      carrierName: 'Carrier',
    ),
  ];

  @override
  Future<void> startForegroundService() async {}

  @override
  Future<void> stopForegroundService() async {}

  @override
  Future<void> send(SmsQueueRow message, {required int simSlotIndex}) async =>
      sent.add(message.message);
}

const _card = 'رسائل الأولياء متوقفة. فعّلها في دقيقة';
final _target = find.byKey(const Key('sms-guide-target'));

void main() {
  void usePhone(WidgetTester tester, [String language = 'ar']) {
    tester.platformDispatcher.localeTestValue = ui.Locale(language);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  }

  /// لا pumpAndSettle: الإصبع تتحرك بلا نهاية.
  Future<void> settle(WidgetTester tester) => letItSend(tester);

  Future<void> tapText(WidgetTester tester, String label) async {
    final button = find.widgetWithText(ClayButton, label);
    await tester.ensureVisible(button);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> tapTarget(WidgetTester tester) async {
    await tester.tap(_target);
    await settle(tester);
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
  }

  Future<AppRuntime> openGuide(WidgetTester tester, _Phone phone) async {
    final runtime = await bootWithSms(tester, account: owner, platform: phone);
    await settle(tester);
    expect(find.text(_card), findsOneWidget);
    await tapText(tester, 'ابدأ');
    return runtime;
  }

  /// أ1 إلى أ6 ثم فتح الإعدادات.
  Future<void> throughRestricted(WidgetTester tester) async {
    await tapText(tester, 'ابدأ');
    for (var i = 0; i < 3; i++) {
      await tapTarget(tester);
    }
    await tapText(tester, 'فهمت');
    await tapText(tester, 'افتح الإعدادات');
  }

  appTest('أندرويد 15 من APK: من المنع إلى إرسال الرسائل المنتظرة', (
    tester,
  ) async {
    usePhone(tester);
    final phone = _Phone();
    final runtime = await openGuide(tester, phone);
    await enqueue(tester, runtime, '0550123456', 'رسالة تنتظر');
    expect(phone.autoRequests, 0, reason: 'لا طلب بلا شرح على هاتف ممنوع');
    expect(find.textContaining('اتبع الإصبع فقط'), findsOneWidget);

    await tapText(tester, 'ابدأ');
    expect(find.text('الخطوة 1 من 5'), findsOneWidget);
    // الضغط خارج الهدف لا ينقل ولا يطلب شيئاً.
    final mock = tester.getRect(find.byKey(const Key('sms-guide-mock')));
    await tester.tapAt(mock.topLeft + const Offset(20, 20));
    await settle(tester);
    expect(find.text('الخطوة 1 من 5'), findsOneWidget);
    expect(phone.asked, isEmpty);

    await tapTarget(tester);
    expect(phone.asked, [SmsPermission.sms], reason: 'النافذة الحقيقية');
    expect(find.text('الخطوة 2 من 5'), findsOneWidget);
    await tapTarget(tester);
    expect(
      find.textContaining('السماح بالإعدادات المحظورة» (أو المقيَّدة)'),
      findsOneWidget,
    );
    await tapTarget(tester);
    await tapText(tester, 'فهمت');
    await tapText(tester, 'افتح الإعدادات');
    expect(phone.settingsOpened, [true]);
    expect(find.byType(ClayAppBar), findsNothing, reason: 'النافذة العائمة');

    phone.restricted = false;
    await resume(tester);
    await tapTarget(tester);
    expect(find.textContaining('شريحة الإرسال فقط'), findsOneWidget);
    expect(find.textContaining('تم!'), findsNothing);
    await tapTarget(tester);
    await tapTarget(tester);
    expect(phone.asked.sublist(1), SmsPermission.values);
    expect(find.text('تم! الرسائل تُرسل الآن وحدها.'), findsOneWidget);
    await settle(tester);
    expect(phone.sent, ['رسالة تنتظر']);

    await tapText(tester, 'إنهاء');
    await settle(tester);
    expect(find.text(_card), findsNothing);
  });

  appTest('المنع باقٍ بعد الرجوع: إعادة، ثم حلول، ثم صفحة الأذونات', (
    tester,
  ) async {
    usePhone(tester);
    final phone = _Phone();
    await openGuide(tester, phone);
    await throughRestricted(tester);

    await resume(tester);
    expect(
      find.widgetWithText(ClayButton, 'لم أجد النقاط الثلاث'),
      findsOneWidget,
    );
    await tapTarget(tester);
    expect(find.text('لم تكتمل الخطوة بعد'), findsOneWidget);

    await tapText(tester, 'لم أجد النقاط الثلاث');
    expect(find.textContaining('انزل إلى آخر الصفحة'), findsOneWidget);
    await tapText(tester, 'لم ينفع، حل آخر');
    await tapText(tester, 'لم ينفع، حل آخر');
    expect(find.widgetWithText(ClayButton, 'انسخ طراز الهاتف'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sms-guide-back')));
    await settle(tester);
    expect(find.text('لم تكتمل الخطوة بعد'), findsOneWidget);

    await tapText(tester, 'أعد المحاولة');
    await tapText(tester, 'افتح الإعدادات');
    await resume(tester);
    await tapTarget(tester);
    expect(find.textContaining('من صفحة الأذونات'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tapTarget(tester);
    }
    await tapText(tester, 'افتح الإعدادات');
    phone.granted.addAll([SmsPermission.sms, SmsPermission.phone]);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('تم، ارجع إلى التطبيق'), findsOneWidget);
    await resume(tester);
    await tapTarget(tester);
    expect(find.text('تم! الرسائل تُرسل الآن وحدها.'), findsOneWidget);
  });

  appTest('هاتف بلا نافذة عائمة: الضغطات مرقمة ثم الإعدادات', (tester) async {
    usePhone(tester);
    final phone = _Phone()..floatingSupported = false;
    await openGuide(tester, phone);
    await throughRestricted(tester);
    expect(phone.settingsOpened, isEmpty);
    expect(find.textContaining('1. اضغط على النقاط الثلاث'), findsOneWidget);
    await tapText(tester, 'افتح الإعدادات');
    expect(phone.settingsOpened, [false]);
  });

  appTest('أندرويد 14: من نافذة «سماح» مباشرة، و«عدم السماح» تُعاد', (
    tester,
  ) async {
    usePhone(tester);
    final phone = _Phone(sdk: 34, restricted: false)..answer = false;
    await openGuide(tester, phone);
    expect(phone.autoRequests, 1, reason: 'الطلب التلقائي الواحد');
    expect(find.textContaining('بقيت ضغطة واحدة'), findsOneWidget);
    await tapTarget(tester);
    expect(find.textContaining('لا بأس، نعيدها'), findsOneWidget);
    phone.answer = true;
    await tapTarget(tester);
    expect(find.textContaining('شريحة الإرسال فقط'), findsOneWidget);
    // «لاحقاً» يخرج من المرشد في أي خطوة، والبطاقة باقية حتى يُمنح الإذن.
    await tester.tap(find.byKey(const Key('sms-guide-later')));
    await settle(tester);
    expect(find.byType(SmsPermissionGuide), findsNothing);
    expect(find.text(_card), findsOneWidget);
  });

  for (final (language, dotsOnLeft) in [('ar', true), ('fr', false)]) {
    appTest('النقاط الثلاث حيث هي في هاتف بلغة $language', (tester) async {
      usePhone(tester, language);
      await openGuide(tester, _Phone());
      await tapText(tester, 'ابدأ');
      await tapTarget(tester);
      final mock = tester.getRect(find.byKey(const Key('sms-guide-mock')));
      final dots = tester.getRect(_target);
      expect(dots.center.dx < mock.center.dx, dotsOnLeft);
      expect(dots.shortestSide, greaterThanOrEqualTo(48));
      expect(
        find.text(language == 'ar' ? 'معلومات التطبيق' : "Infos sur l'appli"),
        findsOneWidget,
      );
      // جملة المرشد بلغة التطبيق في الحالتين.
      expect(find.text('اضغط على النقاط الثلاث.'), findsOneWidget);
    });
  }

  appTest('خمس مرات رجوع وإذن ناقص ورسالة في الطابور: لا طلب', (tester) async {
    final phone = _Phone();
    final runtime = await bootWithSms(tester, account: owner, platform: phone);
    await enqueue(tester, runtime, '0550123456', 'رسالة');
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      await resume(tester);
    }
    expect(phone.autoRequests, 0);
    expect(phone.asked, isEmpty);
    expect(phone.sent, isEmpty);
  });

  appTest('هاتف صغير بخط كبير: كل خطوة تظهر وتُضغط، والنافذة العائمة لا تفيض', (
    tester,
  ) async {
    usePhone(tester, 'fr');
    await openGuide(tester, _Phone());
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tapText(tester, 'ابدأ');
    for (var i = 0; i < 3; i++) {
      await tester.ensureVisible(_target);
      await tester.pump(const Duration(milliseconds: 300));
      await tapTarget(tester);
    }
    await tapText(tester, 'فهمت');
    await tapText(tester, 'افتح الإعدادات');
    tester.view.physicalSize = const Size(150, 200);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
    }
    tester.view.physicalSize = const Size(320, 568);
    await resume(tester);
    expect(find.textContaining('بقيت ضغطة واحدة'), findsOneWidget);
  });

  group('لا يظهر المرشد', () {
    Future<void> expectNoGuide(WidgetTester tester) async {
      await settle(tester);
      expect(find.text(_card), findsNothing);
      unawaited(
        GoRouter.of(tester.element(find.byType(ShellPage)))
            .push<void>('/sms/permission'),
      );
      await settle(tester);
      expect(_target, findsNothing);
      expect(find.textContaining('اتبع الإصبع'), findsNothing);
    }

    appTest('على الحاسوب والويب وiPhone', (tester) async {
      await bootWithSms(tester, account: owner, platform: null);
      await expectNoGuide(tester);
    });

    appTest('على هاتف ليس هو المرسل', (tester) async {
      await bootWithSms(
        tester,
        account: owner,
        platform: _Phone(),
        seed: (db) => db
            .into(db.settings)
            .insert(
              SettingsCompanion.insert(
                key: SettingKeys.smsSenderDevice,
                value: 'phone-of-the-school',
                updatedAt: 1,
              ),
            ),
      );
      await expectNoGuide(tester);
    });

    appTest('لمن لا يملك استعمال الرسائل', (tester) async {
      await bootWithSms(tester, account: smsViewOnly, platform: _Phone());
      await expectNoGuide(tester);
    });
  });

  appTest('رسائل قديمة على هاتف صار مرسلاً: بطاقة في الرئيسية وقرار المدير', (
    tester,
  ) async {
    final phone = _Phone(restricted: false)
      ..granted.addAll(SmsPermission.values);
    await bootWithSms(
      tester,
      account: owner,
      platform: phone,
      seed: (db) async {
        final old = DateTime(2026, 11, 12, 10);
        final queue = SmsQueueService(
          db,
          SyncWriter(
            db,
            actor: () => const Actor(userId: 'o', userName: 'م'),
            clock: () => old.toUtc().millisecondsSinceEpoch,
          ),
          now: () => old,
        );
        for (var i = 0; i < 3; i++) {
          await queue.enqueue(
            phone: '055012345$i',
            message: 'قديمة $i',
            kind: SmsTemplateKeys.paymentReceipt,
          );
        }
      },
    );
    await settle(tester);
    expect(phone.sent, isEmpty);
    expect(find.text('3 رسالة قديمة تنتظر قرارك'), findsOneWidget);

    await tapText(tester, 'أرسلها');
    expect(phone.sent, isEmpty, reason: 'قبل التأكيد');
    await tester.tap(find.widgetWithText(ClayButton, 'أرسلها').last);
    await letItSend(tester);
    expect(phone.sent, hasLength(1));
    for (var i = 0; i < 2; i++) {
      await passTime(tester, SmsQueueService.minSendGap);
    }
    expect(phone.sent, hasLength(3));
    expect(find.text('3 رسالة قديمة تنتظر قرارك'), findsNothing);
  });
}
