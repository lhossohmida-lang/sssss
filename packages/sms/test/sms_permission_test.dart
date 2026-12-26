import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_sms/school_sms.dart';

SmsPermissionStatus _status({
  bool sms = false,
  bool rationale = false,
  int sdk = 35,
  bool fromStore = false,
}) => SmsPermissionStatus(
  sms: sms,
  phone: false,
  notifications: false,
  smsRationale: rationale,
  sdk: sdk,
  fromStore: fromStore,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ممنوح: انتهى الأهم على كل هاتف', () {
    for (final sdk in [34, 35]) {
      for (final store in [true, false]) {
        expect(
          smsAfterRequest(_status(sms: true, sdk: sdk, fromStore: store)),
          SmsPermissionStep.granted,
        );
      }
    }
  });

  test('ضغط «عدم السماح» ويقبل النظام السؤال: نعيد النافذة', () {
    for (final sdk in [34, 35]) {
      for (final store in [true, false]) {
        expect(
          smsAfterRequest(
            _status(rationale: true, sdk: sdk, fromStore: store),
            failedReturns: 5,
          ),
          SmsPermissionStep.askAgain,
        );
      }
    }
  });

  test(
    'رُفض بصمت على أندرويد 15 من ملف APK: المنع قائم، ثم المسار الاحتياطي',
    () {
      expect(smsAfterRequest(_status()), SmsPermissionStep.stillRestricted);
      expect(
        smsAfterRequest(_status(), failedReturns: 1),
        SmsPermissionStep.stillRestricted,
      );
      expect(
        smsAfterRequest(_status(), failedReturns: 2),
        SmsPermissionStep.fromSettings,
      );
    },
  );

  test('رُفض بصمت حيث لا منع: المسار الاحتياطي فوراً', () {
    expect(smsAfterRequest(_status(sdk: 34)), SmsPermissionStep.fromSettings);
    expect(
      smsAfterRequest(_status(fromStore: true)),
      SmsPermissionStep.fromSettings,
    );
    expect(_status(sdk: 34).mayBeRestricted, isFalse);
    expect(_status(fromStore: true).mayBeRestricted, isFalse);
    expect(_status().mayBeRestricted, isTrue);
  });

  test('القناة: تُقرأ الحالة وتُمرَّر الطلبات كما هي', () async {
    const channel = MethodChannel('dz.school.admin/sms');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'permissionStatus' => {
          'sms': true,
          'phone': false,
          'notifications': true,
          'smsRationale': false,
          'phoneRationale': true,
          'sdk': 36,
          'fromStore': false,
        },
        'openAppSettings' => call.arguments == false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final platform = AndroidSmsPlatform();
    final status = await platform.permissionStatus();
    expect(
      (status.sms, status.phone, status.phoneRationale),
      (true, false, true),
    );
    expect(await platform.hasPermissions(), isFalse);
    await platform.requestPermission(SmsPermission.phone);
    expect(calls.last.arguments, 'phone');
    expect(await platform.openAppSettings(floating: true), isFalse);
    expect(await platform.openAppSettings(floating: false), isTrue);
  });
}
