import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:android_id/android_id.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:school_core/school_core.dart';

/// بصمة هذا الجهاز لتسجيل «تجريب البرنامج» عند الدليل (مرة واحدة لكل جهاز)، أو `null` حيث لا معرّف ثابت (المتصفح).
///
/// المعرّف يبقى بعد حذف التطبيق وإعادة تثبيته: `ANDROID_ID` في Android (يتغير بإعادة ضبط المصنع)، ومعرّف الجهاز في Windows
/// (من سجل النظام)، ومعرّف المورّد في iPhone. المعرّف نفسه لا يغادر الجهاز: تُرسل بصمته المشفَّرة وحدها ([trialDeviceHash]).
Future<String?> trialDeviceFingerprint() async =>
    (await trialDeviceIdentity())?.primary;

/// قناة قيم العتاد في Android (`MainActivity.kt`).
const MethodChannel _androidSignals = MethodChannel(
  'dz.school.admin/trial_signals',
);

/// صندوق بصمات Windows المحسوبة مرة (تشغيل PowerShell يستغرق ثوانيَ).
const String windowsSignalsBox = 'trial_signals_admin';

/// مفتاح المعرّف العشوائي في Keychain بـiPhone.
const String _keychainKey = 'school_trial_keychain_id';

Future<TrialDeviceIdentity?>? _cached;

/// بصمات هذا الجهاز لتجربة البرنامج (§3.1 من الخطة): البصمة الأولى القديمة نفسها، وبصمات عتاد تبقى بعد الفورمات حيث أمكن،
/// ووصف الطراز للمطوّر. `null` في المتصفح وحيث لا يُقرأ أي معرّف. تُحسب مرة في كل تشغيل.
Future<TrialDeviceIdentity?> trialDeviceIdentity() =>
    _cached ??= _readIdentity().then((identity) {
      // فشل عابر لا يُحفظ فيُعاد في الطلب التالي.
      if (identity == null) _cached = null;
      return identity;
    });

Future<TrialDeviceIdentity?> _readIdentity() async {
  if (kIsWeb) return null;
  try {
    if (Platform.isAndroid) return await _android();
    if (Platform.isWindows) return await _windows();
    if (Platform.isIOS) return await _ios();
  } on Object {
    // لا يمنع العجز عن قراءة المعرّف التجربة؛ يقرّر الدليل وفق ما وصله.
  }
  return null;
}

Future<TrialDeviceIdentity?> _android() async {
  final id = (await const AndroidId().getId())?.trim();
  Map<Object?, Object?>? native;
  try {
    native = await _androidSignals.invokeMapMethod<Object?, Object?>('signals');
  } on Object {
    native = null;
  }
  return androidTrialIdentity(
    androidId: id,
    widevine: native?['widevine'] as String?,
    label: native?['label'] as String?,
  );
}

/// هوية جهاز Android من قيمه الخام (دالة خالصة مختبَرة).
TrialDeviceIdentity? androidTrialIdentity({
  required String? androidId,
  String? widevine,
  String? label,
}) {
  final id = androidId?.trim() ?? '';
  final signals = [
    if (id.isNotEmpty) TrialSignals.of('android_id', id),
    TrialSignals.of('widevine', widevine),
  ].nonNulls.toList();
  if (id.isEmpty) {
    // بلا ANDROID_ID تصير بصمة Widevine هي الأولى إن وُجدت.
    final widevineSignal = signals.where((s) => s.kind == 'widevine');
    if (widevineSignal.isEmpty) return null;
    return TrialDeviceIdentity(
      primary: widevineSignal.first.hash,
      signals: signals,
      platform: 'android',
      label: _label(label),
    );
  }
  return TrialDeviceIdentity(
    primary: trialDeviceHash(platform: 'android', deviceId: id),
    signals: signals,
    platform: 'android',
    label: _label(label),
  );
}

Future<TrialDeviceIdentity?> _windows() async {
  final info = await DeviceInfoPlugin().windowsInfo;
  final box = await AppRuntime.jsonBox(windowsSignalsBox);
  var saved = await box.read();
  if (saved == null || saved['v'] != 1) {
    final hardware = await _windowsHardware();
    final cache = windowsSignalsCache(hardware);
    // حتى الفشل يُحفظ (قائمة فارغة) فلا يُشغَّل PowerShell في كل فتح.
    await box.write(cache);
    saved = cache;
  }
  return windowsTrialIdentity(
    machineId: info.deviceId,
    cache: saved,
    computerName: info.computerName,
  );
}

/// سكربت PowerShell (CIM، لا `wmic` المحذوف من Windows 11) يطبع قيم العتاد سطر JSON واحداً.
const String windowsHardwareScript =
    r"$ErrorActionPreference='SilentlyContinue';"
    r'$p=Get-CimInstance Win32_ComputerSystemProduct;'
    r'$b=Get-CimInstance Win32_BaseBoard;'
    r'$s=Get-CimInstance Win32_BIOS;'
    r'$c=Get-CimInstance Win32_ComputerSystem;'
    r'$d=(Get-Partition -DriveLetter C | Get-Disk).SerialNumber;'
    r'[pscustomobject]@{smbios_uuid=$p.UUID;board_serial=$b.SerialNumber;'
    r'bios_serial=$s.SerialNumber;disk_serial=$d;'
    r'manufacturer=$c.Manufacturer;model=$c.Model}|ConvertTo-Json -Compress';

Future<Map<String, Object?>> _windowsHardware() async {
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      windowsHardwareScript,
    ]).timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) return const {};
    return parseWindowsHardware('${result.stdout}');
  } on Object {
    return const {};
  }
}

/// يقرأ سطر JSON الذي يطبعه [windowsHardwareScript]، أو خريطة فارغة لتالف.
Map<String, Object?> parseWindowsHardware(String stdout) {
  final text = stdout.trim();
  if (text.isEmpty) return const {};
  try {
    final json = jsonDecode(text);
    return json is Map ? json.cast<String, Object?>() : const {};
  } on FormatException {
    return const {};
  }
}

const List<String> _windowsKinds = [
  'smbios_uuid',
  'board_serial',
  'bios_serial',
  'disk_serial',
];

/// ما يُحفظ في [windowsSignalsBox]: بصمات العتاد المجزّأة ووصف الحاسوب، دون أي قيمة خام.
Map<String, Object?> windowsSignalsCache(Map<String, Object?> hardware) {
  final signals = [
    for (final kind in _windowsKinds)
      TrialSignals.of(kind, hardware[kind]?.toString()),
  ].nonNulls;
  final maker = [
    hardware['manufacturer'],
    hardware['model'],
  ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty);
  return {
    'v': 1,
    'signals': [for (final s in signals) s.toJson()],
    'model': maker.join(' '),
  };
}

/// هوية حاسوب Windows من معرّف السجل والبصمات المحفوظة (دالة خالصة مختبَرة).
TrialDeviceIdentity? windowsTrialIdentity({
  required String? machineId,
  required Map<String, Object?>? cache,
  String? computerName,
}) {
  final hardware = <TrialSignal>[];
  final saved = cache?['signals'];
  if (saved is List) {
    for (final item in saved) {
      if (item is! Map) continue;
      final kind = item['kind'];
      final hash = item['hash'];
      if (kind is String &&
          _windowsKinds.contains(kind) &&
          hash is String &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
        hardware.add(TrialSignal(kind, hash));
      }
    }
  }
  final id = machineId?.trim() ?? '';
  final signals = [
    if (id.isNotEmpty) TrialSignals.of('win_machine', id),
    ...hardware,
  ].nonNulls.toList();
  if (signals.isEmpty) return null;
  final model = cache?['model'];
  final name = computerName?.trim() ?? '';
  final label = [
    if (name.isNotEmpty) name,
    if (model is String && model.trim().isNotEmpty) model.trim(),
  ].join(' · ');
  return TrialDeviceIdentity(
    primary: id.isNotEmpty
        ? trialDeviceHash(platform: 'windows', deviceId: id)
        : signals.first.hash,
    signals: signals,
    platform: 'windows',
    label: _label(label),
  );
}

Future<TrialDeviceIdentity?> _ios() async {
  final info = await DeviceInfoPlugin().iosInfo;
  String? keychain;
  try {
    const storage = FlutterSecureStorage(
      iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    );
    keychain = await storage.read(key: _keychainKey);
    if (keychain == null || keychain.length < 16) {
      final random = Random.secure();
      keychain = [
        for (var i = 0; i < 16; i++)
          random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      await storage.write(key: _keychainKey, value: keychain);
    }
  } on Object {
    keychain = null;
  }
  final vendor = info.identifierForVendor?.trim() ?? '';
  final signals = [
    if (vendor.isNotEmpty) TrialSignals.of('ios_vendor', vendor),
    TrialSignals.of('keychain', keychain),
  ].nonNulls.toList();
  if (signals.isEmpty) return null;
  return TrialDeviceIdentity(
    primary: vendor.isNotEmpty
        ? trialDeviceHash(platform: 'ios', deviceId: vendor)
        : signals.first.hash,
    signals: signals,
    platform: 'ios',
    label: _label(info.utsname.machine),
  );
}

/// وصف لا يتجاوز 120 رمزاً (حدّ الدليل)، أو `null` إن كان فارغاً.
String? _label(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty) return null;
  return text.length > 120 ? text.substring(0, 120) : text;
}
