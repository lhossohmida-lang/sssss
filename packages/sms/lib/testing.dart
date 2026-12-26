/// أدوات اختبار الإرسال المشتركة. لا تُستعمل في كود الإنتاج.
library;

import 'school_sms.dart';

/// أذونات ممنوحة كلها، للمنصات الوهمية التي لا تختبر الأذونات.
mixin GrantedSmsPermissions implements SmsDispatchPlatform {
  @override
  Future<bool> hasPermissions() async => true;

  @override
  Future<SmsPermissionStatus> permissionStatus() async =>
      const SmsPermissionStatus(
        sms: true,
        phone: true,
        notifications: true,
        sdk: 34,
        fromStore: false,
      );

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> requestPermission(SmsPermission permission) async {}

  @override
  Future<bool> openAppSettings({required bool floating}) async => false;
}
