import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

void main() {
  const config = DirectoryConfig(
    url: 'https://directorydirectorydi.supabase.co',
    key: 'sb_publishable_directory-key-1234',
  );
  const schoolUrl = 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';
  final identity = TrialDeviceIdentity(
    primary: trialDeviceHash(platform: 'windows', deviceId: 'MACHINE-1'),
    signals: [
      TrialSignals.of('win_machine', 'MACHINE-1')!,
      TrialSignals.of('smbios_uuid', '4C4C4544-0042-3510-8051-B4C04F4E3332')!,
    ],
    platform: 'windows',
    label: 'PC-1 · Dell',
  );

  http.Response json(Object? body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  HttpTrialClaimService claimsFor(
    Future<http.Response> Function(http.Request) handler,
  ) => HttpTrialClaimService(config, client: MockClient(handler));

  group('TrialClaim.tryParse', () {
    test('الشكل الجديد: الأجهزة ومعرفة الاسم والتحويل', () {
      final claim = TrialClaim.tryParse({
        'state': 'trial',
        'started_at': '2026-12-01T10:00:00+00:00',
        'now': '2026-12-06T10:00:00+00:00',
        'days': 14,
        'devices': 3,
        'contact_known': true,
        'converted': {'school': 'مدرسة النور', 'phone_hint': '05•••••368'},
      })!;
      expect(claim.isTrial, isTrue);
      expect(claim.startedAt, DateTime.utc(2026, 12, 1, 10));
      expect(claim.serverNow, DateTime.utc(2026, 12, 6, 10));
      expect(claim.days, 14);
      expect(claim.devices, 3);
      expect(claim.contactKnown, isTrue);
      expect(claim.converted?.school, 'مدرسة النور');
      expect(claim.converted?.phoneHint, '05•••••368');
      expect(claim.linked, isFalse);
    });

    test('state none: لا تجربة ولا وقت', () {
      final claim = TrialClaim.tryParse({
        'state': 'none',
        'now': '2026-12-06T10:00:00+00:00',
      })!;
      expect(claim.state, TrialClaimState.none);
      expect(claim.isTrial, isFalse);
      expect(claim.startedAt, isNull);
    });

    test('الشكل القديم يُقرأ تجربةً بجهاز واحد', () {
      final claim = TrialClaim.tryParse({
        'started_at': '2026-12-01T10:00:00+00:00',
        'now': '2026-12-06T10:00:00+00:00',
      })!;
      expect(claim.isTrial, isTrue);
      expect(claim.devices, 1);
      expect(claim.contactKnown, isFalse);
      expect(claim.converted, isNull);
      expect(claim.days, isNull);
    });

    test('تالف أو خطأ: null', () {
      expect(TrialClaim.tryParse(null), isNull);
      expect(TrialClaim.tryParse('x'), isNull);
      expect(TrialClaim.tryParse({'error': 'invalid'}), isNull);
      expect(TrialClaim.tryParse({'state': 'trial'}), isNull);
    });
  });

  group('HttpTrialClaimService', () {
    test('ينادي claim_trial_v2 بالبصمات والوصف والإحصاءات', () async {
      late http.Request seen;
      final claim =
          await claimsFor((request) async {
            seen = request;
            return json({
              'state': 'trial',
              'started_at': '2026-12-01T10:00:00+00:00',
              'now': '2026-12-06T10:00:00+00:00',
              'days': 3,
              'devices': 1,
              'contact_known': false,
              'converted': null,
            });
          }).claim(
            identity,
            start: true,
            schoolName: 'مدرسة الأمل',
            stats: const {'students': 12, 'teachers': 2, 'groups': 3},
            appVersion: '1.40.0',
          );
      expect(seen.url.path, '/rest/v1/rpc/claim_trial_v2');
      expect(seen.headers['apikey'], config.key);
      final body = jsonDecode(seen.body) as Map<String, Object?>;
      expect(body['p_device'], identity.primary);
      expect(body['p_signals'], [
        for (final s in identity.signals) {'kind': s.kind, 'hash': s.hash},
      ]);
      expect(body['p_platform'], 'windows');
      expect(body['p_label'], 'PC-1 · Dell');
      expect(body['p_app_version'], '1.40.0');
      expect(body['p_school_name'], 'مدرسة الأمل');
      expect(body['p_stats'], {'students': 12, 'teachers': 2, 'groups': 3});
      expect(body['p_start'], isTrue);
      expect(seen.body, isNot(contains('MACHINE-1')));
      expect(claim?.startedAt, DateTime.utc(2026, 12, 1, 10));
    });

    test('السؤال دون بدء على جهاز جديد: none دون إنشاء', () async {
      final bodies = <Map<String, Object?>>[];
      final claim = await claimsFor((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, Object?>);
        return json({'state': 'none', 'now': '2026-12-06T10:00:00+00:00'});
      }).claim(identity, start: false);
      expect(claim?.state, TrialClaimState.none);
      expect(bodies.single['p_start'], isFalse);
    });

    test('دليل قبل 0009 (404): البدء يرجع إلى claim_trial القديم', () async {
      final paths = <String>[];
      final claim = await claimsFor((request) async {
        paths.add(request.url.path);
        if (request.url.path.endsWith('claim_trial_v2')) return json({}, 404);
        expect(jsonDecode(request.body), {'p_device': identity.primary});
        return json({
          'started_at': '2026-11-30T10:00:00+00:00',
          'now': '2026-12-06T10:00:00+00:00',
          'days': 5,
        });
      }).claim(identity, start: true);
      expect(paths, [
        '/rest/v1/rpc/claim_trial_v2',
        '/rest/v1/rpc/claim_trial',
      ]);
      expect(claim?.startedAt, DateTime.utc(2026, 11, 30, 10));
      expect(claim?.days, 5);
    });

    test(
      'دليل قبل 0009: السؤال دون بدء لا ينادي القديم (لا يبدأ تجربة)',
      () async {
        final paths = <String>[];
        final claim = await claimsFor((request) async {
          paths.add(request.url.path);
          return json({}, 404);
        }).claim(identity, start: false);
        expect(claim, isNull);
        expect(paths, ['/rest/v1/rpc/claim_trial_v2']);
      },
    );

    test('دليل بلا تجارب أصلاً: null (لا قيد)', () async {
      expect(
        await claimsFor((_) async => json({}, 404))
            .claim(identity, start: true),
        isNull,
      );
    });

    test('أعطال الشبكة والدليل تُرمى استثناءات دليل', () async {
      Future<void> expectFailure(
        Future<http.Response> Function(http.Request) handler,
        DirectoryFailure failure,
      ) async {
        try {
          await claimsFor(handler).claim(identity, start: true);
          fail('كان يجب أن يرمي');
        } on DirectoryException catch (e) {
          expect(e.failure, failure);
        }
      }

      await expectFailure(
        (_) async => throw const SocketException('x'),
        DirectoryFailure.offline,
      );
      await expectFailure(
        (_) async => json({}, 429),
        DirectoryFailure.rateLimited,
      );
      await expectFailure(
        (_) async => json({}, 500),
        DirectoryFailure.unavailable,
      );
      await expectFailure(
        (_) async => http.Response('not json', 200),
        DirectoryFailure.unavailable,
      );
    });
  });

  group('HttpLicenseService مع آخر الظهور', () {
    test('يرسل p_app مع العنوان', () async {
      late http.Request seen;
      final info = await HttpLicenseService(
        config,
        client: MockClient((request) async {
          seen = request;
          return json({'state': 'perpetual', 'now': '2026-12-06T10:00:00Z'});
        }),
      ).fetch(schoolUrl, app: 'teacher');
      expect(jsonDecode(seen.body), {'p_url': schoolUrl, 'p_app': 'teacher'});
      expect(info?.kind, LicenseKind.perpetual);
    });

    test('دليل قبل 0009 لا يعرف p_app (404): يُعاد بالعنوان وحده', () async {
      final bodies = <Object?>[];
      final info = await HttpLicenseService(
        config,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          bodies.add(body);
          if (body.containsKey('p_app')) return json({}, 404);
          return json({
            'state': 'deposit',
            'until': '2027-01-05T10:00:00Z',
            'now': '2026-12-06T10:00:00Z',
          });
        }),
      ).fetch(schoolUrl, app: 'admin');
      expect(bodies, [
        {'p_url': schoolUrl, 'p_app': 'admin'},
        {'p_url': schoolUrl},
      ]);
      expect(info?.kind, LicenseKind.deposit);
    });

    test('دون p_app: طلب واحد، و404 لا قيد', () async {
      var calls = 0;
      final info = await HttpLicenseService(
        config,
        client: MockClient((_) async {
          calls++;
          return json({}, 404);
        }),
      ).fetch(schoolUrl);
      expect(info, isNull);
      expect(calls, 1);
    });

    test('LicenseKeeper يمرّر اسم التطبيق', () async {
      final apps = <String?>[];
      final keeper = LicenseKeeper(
        service: _RecordingLicense(apps),
        box: MemoryJsonBox(),
        schoolUrl: schoolUrl,
        app: 'student',
      );
      await keeper.refresh();
      expect(apps, ['student']);
    });
  });
}

class _RecordingLicense implements LicenseService {
  _RecordingLicense(this.apps);

  final List<String?> apps;

  @override
  Future<LicenseInfo?> fetch(String schoolUrl, {String? app}) async {
    apps.add(app);
    return null;
  }
}
