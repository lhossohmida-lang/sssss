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
  final device = trialDeviceHash(platform: 'android', deviceId: 'x');
  final identity = TrialDeviceIdentity(
    primary: device,
    signals: [TrialSignals.of('widevine', 'abcd-1234-efgh')!],
    platform: 'android',
    label: 'Samsung A12',
  );

  http.Response json(Object? body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  HttpTrialLinkService serviceFor(
    Future<http.Response> Function(http.Request) handler,
  ) => HttpTrialLinkService(config, client: MockClient(handler));

  group('normalizeLinkCode', () {
    test('أرقام لاتينية وعربية وهندية ومسافات', () {
      expect(normalizeLinkCode('123456'), '123456');
      expect(normalizeLinkCode('123 456'), '123456');
      expect(normalizeLinkCode('١٢٣ ٤٥٦'), '123456');
      expect(normalizeLinkCode('۱۲۳۴۵۶'), '123456');
      expect(normalizeLinkCode(' 12-34-56 '), '123456');
    });

    test('غير 6 أرقام أو فيه حروف: مرفوض', () {
      expect(normalizeLinkCode(''), isNull);
      expect(normalizeLinkCode('12345'), isNull);
      expect(normalizeLinkCode('1234567'), isNull);
      expect(normalizeLinkCode('12a456'), isNull);
    });
  });

  group('HttpTrialLinkService.create', () {
    test('يطلب trial_link_create بالبصمة ويقرأ الرمز وصلاحيته', () async {
      late http.Request seen;
      final code = await serviceFor((request) async {
        seen = request;
        return json({
          'code': '042318',
          'expires_at': '2026-12-06T10:10:00+00:00',
          'now': '2026-12-06T10:00:00+00:00',
        });
      }).create(device);
      expect(seen.url.path, '/rest/v1/rpc/trial_link_create');
      expect(seen.headers['apikey'], config.key);
      expect(jsonDecode(seen.body), {'p_device': device});
      expect(code.code, '042318');
      expect(code.display, '042 318');
      expect(code.validFor, const Duration(minutes: 10));
    });

    test('لا تجربة، و404، والانقطاع، وكثرة الطلبات', () async {
      Future<void> expectFailure(
        Future<http.Response> Function(http.Request) handler,
        TrialLinkFailure failure,
      ) async {
        try {
          await serviceFor(handler).create(device);
          fail('كان يجب أن يرمي');
        } on TrialLinkException catch (e) {
          expect(e.failure, failure);
        }
      }

      await expectFailure(
        (_) async => json({'error': 'no_trial'}),
        TrialLinkFailure.noTrial,
      );
      await expectFailure(
        (_) async => json({}, 404),
        TrialLinkFailure.unavailable,
      );
      await expectFailure(
        (_) async => throw const SocketException('x'),
        TrialLinkFailure.offline,
      );
      await expectFailure(
        (_) async => json({}, 429),
        TrialLinkFailure.rateLimited,
      );
      await expectFailure(
        (_) async => json({'code': 'abc'}),
        TrialLinkFailure.unavailable,
      );
    });
  });

  group('HttpTrialLinkService.redeem', () {
    test('يرسل البصمات والوصف ويقرأ حساب التجربة بعد الربط', () async {
      late http.Request seen;
      final outcome = await serviceFor((request) async {
        seen = request;
        return json({
          'state': 'trial',
          'started_at': '2026-12-01T10:00:00+00:00',
          'now': '2026-12-06T10:00:00+00:00',
          'days': 7,
          'devices': 2,
          'contact_known': true,
          'converted': null,
          'linked': true,
        });
      }).redeem(identity, '٠٤٢ ٣١٨', appVersion: '1.40.0');
      expect(seen.url.path, '/rest/v1/rpc/trial_link_redeem');
      expect(jsonDecode(seen.body), {
        'p_device': device,
        'p_code': '042318',
        'p_signals': [
          {'kind': 'widevine', 'hash': identity.signals.single.hash},
        ],
        'p_platform': 'android',
        'p_label': 'Samsung A12',
        'p_app_version': '1.40.0',
      });
      expect(outcome.linked, isTrue);
      final claim = outcome.claim!;
      expect(claim.startedAt, DateTime.utc(2026, 12, 1, 10));
      expect(claim.days, 7);
      expect(claim.devices, 2);
      expect(claim.contactKnown, isTrue);
      expect(claim.linked, isTrue);
      expect(claim.converted, isNull);
    });

    test('رمز مكتوب خطأ لا يصل الدليل', () async {
      var calls = 0;
      final outcome = await serviceFor((_) async {
        calls++;
        return json({});
      }).redeem(identity, '12');
      expect(outcome.failure, TrialLinkFailure.invalid);
      expect(calls, 0);
    });

    test('ردود الرفض لا ترمي بل تعود سبباً', () async {
      Future<void> expectOutcome(
        Future<http.Response> Function(http.Request) handler,
        TrialLinkFailure failure,
      ) async {
        final outcome = await serviceFor(handler).redeem(identity, '123456');
        expect(outcome.linked, isFalse);
        expect(outcome.failure, failure);
      }

      await expectOutcome(
        (_) async => json({'error': 'invalid'}),
        TrialLinkFailure.invalid,
      );
      await expectOutcome(
        (_) async => json({'error': 'rate_limited'}),
        TrialLinkFailure.rateLimited,
      );
      await expectOutcome(
        (_) async => throw const SocketException('x'),
        TrialLinkFailure.offline,
      );
      await expectOutcome(
        (_) async => json({}, 404),
        TrialLinkFailure.unavailable,
      );
      await expectOutcome(
        (_) async => json({'state': 'none', 'now': '2026-12-06T10:00:00Z'}),
        TrialLinkFailure.unavailable,
      );
    });

    test('تجربة حُوِّلت إلى مدرسة: يُعاد اسمها وتلميح الرقم', () async {
      final outcome = await serviceFor(
        (_) async => json({
          'state': 'trial',
          'started_at': '2026-11-01T10:00:00+00:00',
          'now': '2026-12-06T10:00:00+00:00',
          'days': 3,
          'devices': 2,
          'contact_known': true,
          'converted': {'school': 'مدرسة النور', 'phone_hint': '05•••••368'},
          'linked': true,
        }),
      ).redeem(identity, '123456');
      expect(outcome.claim?.converted?.school, 'مدرسة النور');
      expect(outcome.claim?.converted?.phoneHint, '05•••••368');
    });
  });

  group('HttpTrialLinkService.status', () {
    test('أجهزة الحساب وهل استُعمل الرمز ومن استعمله', () async {
      late http.Request seen;
      final status = await serviceFor((request) async {
        seen = request;
        return json({
          'devices': [
            {
              'platform': 'windows',
              'label': 'PC-1 · Dell',
              'last_seen_at': '2026-12-06T09:00:00+00:00',
            },
            {'platform': 'android', 'label': null, 'last_seen_at': null},
          ],
          'code_used': true,
          'used_label': 'Samsung A12',
        });
      }).status(device);
      expect(seen.url.path, '/rest/v1/rpc/trial_link_status');
      expect(jsonDecode(seen.body), {'p_device': device});
      expect(status.devices, hasLength(2));
      expect(status.devices.first.label, 'PC-1 · Dell');
      expect(status.devices.first.lastSeenAt, DateTime.utc(2026, 12, 6, 9));
      expect(status.devices.last.label, isNull);
      expect(status.codeUsed, isTrue);
      expect(status.usedLabel, 'Samsung A12');
    });

    test('لا تجربة: يرمي', () async {
      expect(
        () =>
            serviceFor((_) async => json({'error': 'no_trial'})).status(device),
        throwsA(
          isA<TrialLinkException>().having(
            (e) => e.failure,
            'failure',
            TrialLinkFailure.noTrial,
          ),
        ),
      );
    });
  });
}
