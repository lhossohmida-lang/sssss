import 'package:flutter/foundation.dart';
import 'package:school_core/school_core.dart' show withoutPrivateData;

/// ما يُكتب في سجل الجهاز (`debugPrint`، ومنه أخطاء Flutter نفسها) يمرّ بـ[withoutPrivateData]: لا هاتف ولا كلمة
/// سر ولا رمز. وعلى الأجهزة يُكتب به أيضاً الخطأ الذي لم يلتقطه أحد؛ أما المتصفح فيبقى على عادته (يعتمد عليه فحص
/// نسخة الويب في CI).
void installPrivateErrorLog() {
  final write = debugPrint;
  debugPrint = (message, {wrapWidth}) => write(
    message == null ? null : withoutPrivateData(message),
    wrapWidth: wrapWidth,
  );
  if (kIsWeb) return;
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('school-uncaught: ${withoutPrivateData(error)}\n$stack');
    return true;
  };
}
