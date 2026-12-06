import 'dart:io';

import 'package:android_id/android_id.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:school_core/school_core.dart';

/// بصمة هذا الجهاز لتسجيل «تجريب البرنامج» عند الدليل (مرة واحدة لكل جهاز)، أو `null` حيث لا معرّف ثابت (المتصفح).
///
/// المعرّف يبقى بعد حذف التطبيق وإعادة تثبيته: `ANDROID_ID` في Android (يتغير بإعادة ضبط المصنع)، ومعرّف الجهاز في Windows
/// (من سجل النظام)، ومعرّف المورّد في iPhone. المعرّف نفسه لا يغادر الجهاز: تُرسل بصمته المشفَّرة وحدها ([trialDeviceHash]).
Future<String?> trialDeviceFingerprint() async {
  if (kIsWeb) return null;
  try {
    final String platform;
    final String? id;
    if (Platform.isAndroid) {
      platform = 'android';
      id = await const AndroidId().getId();
    } else if (Platform.isWindows) {
      platform = 'windows';
      id = (await DeviceInfoPlugin().windowsInfo).deviceId;
    } else if (Platform.isIOS) {
      platform = 'ios';
      id = (await DeviceInfoPlugin().iosInfo).identifierForVendor;
    } else {
      return null;
    }
    if (id == null || id.trim().isEmpty) return null;
    return trialDeviceHash(platform: platform, deviceId: id.trim());
  } on Object {
    // لا يمنع العجز عن قراءة المعرّف التجربة؛ تُحسب على الجهاز وحده.
    return null;
  }
}
