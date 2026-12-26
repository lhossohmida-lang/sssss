/// الأذونات التي يحتاجها هاتف الإرسال، ويطلبها المرشد واحداً بعد واحد.
enum SmsPermission { sms, phone, notifications }

/// ما يعرفه نظام أندرويد عن أذونات الإرسال على هذا الهاتف.
class SmsPermissionStatus {
  const SmsPermissionStatus({
    required this.sms,
    required this.phone,
    required this.notifications,
    this.smsRationale = false,
    this.phoneRationale = false,
    required this.sdk,
    required this.fromStore,
  });

  factory SmsPermissionStatus.fromMap(Map<String, Object?> map) =>
      SmsPermissionStatus(
        sms: map['sms']! as bool,
        phone: map['phone']! as bool,
        notifications: map['notifications']! as bool,
        smsRationale: map['smsRationale']! as bool,
        phoneRationale: map['phoneRationale']! as bool,
        sdk: map['sdk']! as int,
        fromStore: map['fromStore']! as bool,
      );

  final bool sms;
  final bool phone;
  final bool notifications;

  /// `shouldShowRequestPermissionRationale`: رُفض مرة ويقبل النظام أن يُسأل من جديد.
  final bool smsRationale;
  final bool phoneRationale;
  final int sdk;
  final bool fromStore;

  bool get canSend => sms && phone;

  /// أندرويد 15 فما فوق يمنع إذن الرسائل عن تطبيق ثُبّت من ملف APK حتى يسمح صاحبه من «معلومات التطبيق». لا
  /// يستطيع التطبيق أن يسأل النظام هل المنع قائم، فيُستنتج من [smsAfterRequest].
  bool get mayBeRestricted => sdk >= 35 && !fromStore;
}

/// ما يفعله المرشد بعد طلب إذن الرسائل أو الرجوع من الإعدادات.
enum SmsPermissionStep {
  /// مُنح.
  granted,

  /// المنع مفكوك وضغط الزبون «عدم السماح»: تُطلب النافذة من جديد.
  askAgain,

  /// ما زال المنع قائماً على الأرجح.
  stillRestricted,

  /// لا نافذة تظهر بعد الآن: يُمنح من صفحة الأذونات في الإعدادات.
  fromSettings,
}

/// القرار من حالة النظام وحدها؛ [failedReturns] مرات الرجوع من الإعدادات دون أن يُفك المنع.
SmsPermissionStep smsAfterRequest(
  SmsPermissionStatus status, {
  int failedReturns = 0,
}) {
  if (status.sms) return SmsPermissionStep.granted;
  if (status.smsRationale) return SmsPermissionStep.askAgain;
  if (status.mayBeRestricted && failedReturns < 2) {
    return SmsPermissionStep.stillRestricted;
  }
  return SmsPermissionStep.fromSettings;
}
