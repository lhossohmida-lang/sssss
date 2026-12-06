// نقل بيانات «تجريب البرنامج» إلى المدرسة الحقيقية بعد الدفع. لا قاعدة ملفات في المتصفح فلا نقل هناك.
export 'trial_transfer_types.dart';
export 'trial_transfer_web.dart'
    if (dart.library.ffi) 'trial_transfer_native.dart';
