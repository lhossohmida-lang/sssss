import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  group('TrialSignals.clean', () {
    test('القيم الوهمية والفارغة والقصيرة لا تُرسل', () {
      for (final raw in [
        null,
        '',
        '   ',
        '0',
        'abc',
        '00000000-0000-0000-0000-000000000000',
        'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF',
        '03000200-0400-0500-0006-000700080009',
        'Default string',
        'To be filled by O.E.M.',
        'To Be Filled By O.E.M.',
        'None',
        'Not Applicable',
        'System Serial Number',
        'Base Board Serial Number',
        'Chassis Serial Number',
        '123456789',
        '0000 0000',
      ]) {
        expect(TrialSignals.clean('smbios_uuid', raw), isNull, reason: raw);
      }
    });

    test('القيمة الحقيقية تبقى كما هي دون مسافات الطرفين', () {
      expect(TrialSignals.clean('board_serial', '  PF2ABC12  '), 'PF2ABC12');
      expect(
        TrialSignals.clean(
          'smbios_uuid',
          '4C4C4544-0042-3510-8051-B4C04F4E3332',
        ),
        '4C4C4544-0042-3510-8051-B4C04F4E3332',
      );
    });
  });

  group('TrialSignals.of', () {
    test('التجزئة نفسها التي يُبنى بها trialDeviceHash', () {
      final signal = TrialSignals.of('widevine', 'abcd-1234')!;
      expect(signal.kind, 'widevine');
      expect(
        signal.hash,
        sha256
            .convert(utf8.encode('school-trial|widevine|abcd-1234'))
            .toString(),
      );
      expect(signal.hash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
        trialDeviceHash(platform: 'android', deviceId: 'x'),
        TrialSignals.hash('android', 'x'),
      );
    });

    test('النوع جزء من التجزئة، والقيمة الخام لا تظهر', () {
      final a = TrialSignals.of('board_serial', 'PF2ABC12')!;
      final b = TrialSignals.of('bios_serial', 'PF2ABC12')!;
      expect(a.hash, isNot(b.hash));
      expect(a.toJson().values.join(), isNot(contains('PF2ABC12')));
      expect(a.toString(), isNot(contains('PF2ABC12')));
    });

    test('قيمة وهمية: لا بصمة', () {
      expect(TrialSignals.of('smbios_uuid', 'Default string'), isNull);
    });
  });

  test('الأوزان كما في الدليل: 2 لما يكفي وحده و1 لعتاد قد يتكرر', () {
    expect(TrialSignals.weights['widevine'], 2);
    expect(TrialSignals.weights['android_id'], 2);
    expect(TrialSignals.weights['win_machine'], 2);
    expect(TrialSignals.weights['keychain'], 2);
    expect(TrialSignals.weights['smbios_uuid'], 1);
    expect(TrialSignals.weights['disk_serial'], 1);
    expect(TrialSignals.weights.containsKey('web_local'), isFalse);
  });

  test('هوية الجهاز تُرسل البصمات أنواعاً وتجزئات فقط', () {
    final identity = TrialDeviceIdentity(
      primary: 'a' * 64,
      signals: [
        TrialSignals.of('win_machine', 'MACHINE-GUID-1')!,
        TrialSignals.of('smbios_uuid', '4C4C4544-0042-3510-8051-B4C04F4E3332')!,
      ],
      platform: 'windows',
      label: 'PC-1 · Dell',
    );
    final json = identity.signalsJson();
    expect(json.map((s) => s['kind']), ['win_machine', 'smbios_uuid']);
    expect(jsonEncode(json), isNot(contains('MACHINE-GUID-1')));
  });
}
