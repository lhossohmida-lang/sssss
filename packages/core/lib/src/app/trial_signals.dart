import 'dart:convert';

import 'package:crypto/crypto.dart';

/// بصمة واحدة من بصمات الجهاز: تجزئة SHA-256 لمعرّف من عتاده (المعرّف نفسه لا يغادر الجهاز).
class TrialSignal {
  const TrialSignal(this.kind, this.hash);

  /// نوعها، مثل `widevine` أو `smbios_uuid`.
  final String kind;

  /// 64 خانة سداسية.
  final String hash;

  Map<String, String> toJson() => {'kind': kind, 'hash': hash};

  @override
  bool operator ==(Object other) =>
      other is TrialSignal && other.kind == kind && other.hash == hash;

  @override
  int get hashCode => Object.hash(kind, hash);

  @override
  String toString() => 'TrialSignal($kind)';
}

/// ما يعرّف جهاز التجربة عند الدليل: البصمة الأولى (القديمة نفسها، للتوافق) وبصمات العتاد، والمنصة، ووصف للمطوّر.
class TrialDeviceIdentity {
  const TrialDeviceIdentity({
    required this.primary,
    this.signals = const [],
    required this.platform,
    this.label,
  });

  /// البصمة القديمة ([trialDeviceHash]).
  final String primary;

  /// بصمات العتاد بأنواعها (قد تكون فارغة).
  final List<TrialSignal> signals;

  /// `android` أو `windows` أو `ios` أو `web`…
  final String platform;

  /// وصف يراه المطوّر (طراز الجهاز أو اسم الحاسوب)، لا معرّف خام.
  final String? label;

  List<Map<String, String>> signalsJson() => [
    for (final signal in signals) signal.toJson(),
  ];
}

/// تنقية قيم العتاد وتجزئتها: القيم الوهمية التي يكتبها بعض المصنّعين (أصفار، «To be filled by O.E.M.»…) لا تُرسل، فلا
/// يُعدّ جهازان مختلفان جهازاً واحداً.
abstract final class TrialSignals {
  /// أوزان الأنواع كما يحسبها الدليل (`app.weight_of`): 2 لمعرّف يكفي وحده، و1 لقيمة عتاد قد تتكرر.
  static const Map<String, int> weights = {
    'android_id': 2,
    'widevine': 2,
    'win_machine': 2,
    'ios_vendor': 2,
    'keychain': 2,
    'smbios_uuid': 1,
    'board_serial': 1,
    'bios_serial': 1,
    'disk_serial': 1,
  };

  static const Set<String> _placeholders = {
    '03000200-0400-0500-0006-000700080009',
    'default string',
    'to be filled by o.e.m.',
    'none',
    'not applicable',
    'system serial number',
    'base board serial number',
    'chassis serial number',
    '0',
    '123456789',
    'n/a',
    'null',
    'unknown',
  };

  /// القيمة منقّاة، أو `null` إن كانت فارغة أو وهمية أو أقصر من 4 رموز.
  static String? clean(String kind, String? raw) {
    final value = raw?.trim() ?? '';
    if (value.length < 4) return null;
    final lower = value.toLowerCase();
    if (_placeholders.contains(lower)) return null;
    final bare = lower.replaceAll(RegExp(r'[\s\-:._]'), '');
    if (bare.isEmpty) return null;
    if (RegExp(r'^0+$').hasMatch(bare) || RegExp(r'^f+$').hasMatch(bare)) {
      return null;
    }
    return value;
  }

  /// بصمة [kind] من قيمته الخام، أو `null` إن لم تصلح القيمة.
  static TrialSignal? of(String kind, String? raw) {
    final value = clean(kind, raw);
    if (value == null) return null;
    return TrialSignal(kind, hash(kind, value));
  }

  /// التجزئة نفسها التي تُبنى بها البصمة الأولى: `sha256('school-trial|<kind>|<value>')`.
  static String hash(String kind, String value) =>
      sha256.convert(utf8.encode('school-trial|$kind|$value')).toString();
}
