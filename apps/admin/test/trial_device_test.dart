import 'package:admin/trial_device.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  group('Android', () {
    test('البصمة الأولى هي القديمة، ومعها Widevine', () {
      final id = androidTrialIdentity(
        androidId: 'abc123def',
        widevine: '0a1b2c3d4e5f',
        label: 'Samsung SM-A515F',
      )!;
      expect(
        id.primary,
        trialDeviceHash(platform: 'android', deviceId: 'abc123def'),
      );
      expect(id.platform, 'android');
      expect(id.label, 'Samsung SM-A515F');
      expect(id.signals.map((s) => s.kind), ['android_id', 'widevine']);
      expect(
        id.signals.last.hash,
        TrialSignals.hash('widevine', '0a1b2c3d4e5f'),
      );
    });

    test('بعد ضبط المصنع: ANDROID_ID جديد وWidevine نفسه', () {
      final before = androidTrialIdentity(
        androidId: 'aaaa1111',
        widevine: 'ffee0011',
      );
      final after = androidTrialIdentity(
        androidId: 'bbbb2222',
        widevine: 'ffee0011',
      );
      expect(before!.primary, isNot(after!.primary));
      expect(before.signals.last, after.signals.last);
    });

    test('Widevine وهمي أو غائب لا يُرسل', () {
      final id = androidTrialIdentity(
        androidId: 'abc123def',
        widevine: '0000000000',
      )!;
      expect(id.signals.map((s) => s.kind), ['android_id']);
    });

    test('بلا ANDROID_ID: Widevine هي الأولى، وبلا الاثنين لا هوية', () {
      final id = androidTrialIdentity(androidId: null, widevine: 'ffee0011')!;
      expect(id.primary, TrialSignals.hash('widevine', 'ffee0011'));
      expect(androidTrialIdentity(androidId: '', widevine: null), isNull);
    });
  });

  group('Windows', () {
    test('سطر PowerShell يُقرأ، والتالف خريطة فارغة', () {
      expect(parseWindowsHardware('{"smbios_uuid":"X"}'), {'smbios_uuid': 'X'});
      expect(parseWindowsHardware(''), isEmpty);
      expect(parseWindowsHardware('not json'), isEmpty);
      expect(parseWindowsHardware('[1,2]'), isEmpty);
    });

    test('المحفوظ تجزئات فقط، والقيم الوهمية تُرمى', () {
      final cache = windowsSignalsCache({
        'smbios_uuid': '4C4C4544-0042-3510-8051-B4C04F4B4C32',
        'board_serial': 'To be filled by O.E.M.',
        'bios_serial': 'CN1234567',
        'disk_serial': null,
        'manufacturer': 'Dell Inc.',
        'model': 'Latitude 5490',
      });
      final signals = (cache['signals']! as List).cast<Map<String, String>>();
      expect(signals.map((s) => s['kind']), ['smbios_uuid', 'bios_serial']);
      expect(cache.toString(), isNot(contains('CN1234567')));
      expect(cache['model'], 'Dell Inc. Latitude 5490');
    });

    test('بعد إعادة تثبيت Windows: معرّف السجل جديد واللوحة نفسها', () {
      final cache = windowsSignalsCache({
        'smbios_uuid': '4C4C4544-0042-3510-8051-B4C04F4B4C32',
        'board_serial': '/7XYZ123/CNWS200',
      });
      final before = windowsTrialIdentity(
        machineId: 'OLD-ID-1',
        cache: cache,
        computerName: 'PC-1',
      )!;
      final after = windowsTrialIdentity(
        machineId: 'NEW-ID-2',
        cache: cache,
        computerName: 'PC-1',
      )!;
      expect(
        before.primary,
        trialDeviceHash(platform: 'windows', deviceId: 'OLD-ID-1'),
      );
      expect(before.primary, isNot(after.primary));
      final hardware = before.signals.where((s) => s.kind != 'win_machine');
      expect(after.signals, containsAll(hardware));
      expect(before.label, 'PC-1');
    });

    test('محفوظ تالف أو بلا شيء: معرّف السجل وحده، وبلا شيء لا هوية', () {
      final id = windowsTrialIdentity(
        machineId: 'ID-1',
        cache: {
          'signals': [
            {'kind': 'smbios_uuid', 'hash': 'xyz'},
            {'kind': 'secret', 'hash': 'a' * 64},
          ],
          'model': 'Acer Aspire',
        },
        computerName: 'HOME',
      )!;
      expect(id.signals.map((s) => s.kind), ['win_machine']);
      expect(id.label, 'HOME · Acer Aspire');
      expect(windowsTrialIdentity(machineId: null, cache: null), isNull);
    });
  });
}
