import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// ماسح الباركود الأصلي في الهاتف: على Android ماسح خدمات Google Play، يفتح الكاميرا بواجهته،
/// ويقرّب وحده حين يكون الرمز صغيراً أو بعيداً، ويقرأ كل أنواع الرموز بأي اتجاه، ثم يعيد الرمز
/// إلى التطبيق فيُعالج كأي مسح.
abstract interface class SystemBarcodeScanner {
  /// هل يوجد ماسح أصلي على هذا الجهاز؟
  bool get available;

  /// يفتح الماسح ويعيد الرمز المقروء، أو `null` إن أُغلق دون مسح.
  Future<String?> scan();
}

/// الماسح الأصلي عبر قناة تطبيق Android (`MainActivity`).
class PlatformSystemBarcodeScanner implements SystemBarcodeScanner {
  const PlatformSystemBarcodeScanner();

  static const MethodChannel _channel = MethodChannel(
    'dz.school.admin/system_scanner',
  );

  @override
  bool get available => !kIsWeb && Platform.isAndroid;

  @override
  Future<String?> scan() => _channel.invokeMethod<String>('scan');
}

/// ماسح الهاتف الأصلي؛ تبدّله الاختبارات.
final Provider<SystemBarcodeScanner> systemBarcodeScannerProvider =
    Provider<SystemBarcodeScanner>(
      (ref) => const PlatformSystemBarcodeScanner(),
    );
