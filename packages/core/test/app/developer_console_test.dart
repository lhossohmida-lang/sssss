import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

const _config = DirectoryConfig(
  url: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
  key: 'sb_publishable_directory-public-key',
);
const _schoolUrl = 'https://bbbbbbbbbbbbbbbbbbbb.supabase.co';

http.Response _json(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _school({
  String state = 'deposit',
  String? until = '2026-12-01T10:00:00Z',
  int paid = 9000,
  Map<String, Object?>? features,
}) => {
  'slug': 'athena',
  'name': 'أكاديمية أثينة',
  'url': _schoolUrl,
  'key': 'sb_publishable_school',
  'listed': true,
  'created_at': '2026-11-01T10:00:00Z',
  'license_state': state,
  'license_until': until,
  'paid': paid,
  'features': ?features,
  'payments': [
    {
      'id': 'p1',
      'amount': 9000,
      'kind': 'deposit',
      'note': null,
      'paid_at': '2026-11-01T10:00:00Z',
    },
  ],
};

Map<String, Object?> _recovery() => {
  'id': 'r1',
  'request_id': '11111111-2222-3333-4444-555555555555',
  'token': 't' * 64,
  'name': 'أحمد بن علي',
  'role': 'teacher',
  'phone': '0661234567',
  'created_at': '2026-12-01T09:00:00Z',
  'school_name': 'أكاديمية أثينة',
  'school_url': _schoolUrl,
  'school_key': 'sb_publishable_school',
};

void main() {
  group('TrialLead', () {
    test('يقرأ من جرّب ويبني رابط واتساب ويعرف انتهاء التجربة', () async {
      late Map<String, Object?> sent;
      final console = DeveloperConsole(
        _config,
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, Object?>;
          if (request.url.path.endsWith('dev_follow_trial') ||
              request.url.path.endsWith('dev_set_trial_days')) {
            return _json({'ok': true});
          }
          return _json({
            'now': '2026-12-07T10:00:00Z',
            'schools': <Object?>[],
            'recoveries': <Object?>[],
            'trials': [
              {
                'device': 'c' * 64,
                'name': 'كريم',
                'phone': '0550123456',
                'started_at': '2026-12-06T08:00:00Z',
                'contact_at': null,
                'followed': false,
                'trial_days': 14,
              },
              {'device': 'broken'},
            ],
            'anonymous_trials': 3,
          });
        }),
      );
      final overview = await console.overview('secret');
      expect(overview.anonymousTrials, 3);
      final lead = overview.trials.single;
      expect(lead.name, 'كريم');
      expect(lead.activeAt(overview.now), isTrue);
      expect(lead.trialDays, 14);
      expect(lead.endsAt.toUtc(), DateTime.utc(2026, 12, 20, 8));
      expect(lead.activeAt(DateTime.utc(2026, 12, 19, 9)), isTrue);
      expect(lead.activeAt(DateTime.utc(2026, 12, 20, 9)), isFalse);
      expect(lead.whatsapp!.path, '/213550123456');
      expect(lead.whatsapp!.queryParameters['text'], contains('كريم'));

      await console.followTrial('secret', lead.device, followed: true);
      expect(sent, {
        'p_key': 'secret',
        'p_device': 'c' * 64,
        'p_followed': true,
      });

      await console.setTrialDays('secret', lead.device, 30);
      expect(sent, {'p_key': 'secret', 'p_device': 'c' * 64, 'p_days': 30});
    });

    test('دليل قديم بلا trial_days: ثلاثة أيام', () async {
      final console = DeveloperConsole(
        _config,
        client: MockClient(
          (_) async => _json({
            'now': '2026-12-07T10:00:00Z',
            'schools': <Object?>[],
            'recoveries': <Object?>[],
            'trials': [
              {
                'device': 'c' * 64,
                'name': 'كريم',
                'phone': '0550123456',
                'started_at': '2026-12-06T08:00:00Z',
                'followed': false,
              },
            ],
          }),
        ),
      );
      final lead = (await console.overview('secret')).trials.single;
      expect(lead.trialDays, 3);
    });

    test('دليل قديم بلا تجارب: قائمة فارغة', () async {
      final console = DeveloperConsole(
        _config,
        client: MockClient(
          (_) async => _json({
            'now': '2026-12-07T10:00:00Z',
            'schools': <Object?>[],
            'recoveries': <Object?>[],
          }),
        ),
      );
      final overview = await console.overview('secret');
      expect(overview.trials, isEmpty);
      expect(overview.anonymousTrials, 0);
    });
  });

  group('DeveloperConsole', () {
    test('يقرأ المدارس ومدفوعاتها وطلبات الاستعادة', () async {
      late Map<String, Object?> sent;
      late http.Request seen;
      final console = DeveloperConsole(
        _config,
        client: MockClient((request) async {
          seen = request;
          sent = jsonDecode(request.body) as Map<String, Object?>;
          return _json({
            'now': '2026-12-07T10:00:00Z',
            'schools': [
              _school(),
              {'slug': 'broken'},
            ],
            'recoveries': [
              _recovery(),
              {'id': 'x'},
            ],
          });
        }),
      );
      final overview = await console.overview('developer-secret');
      expect(seen.url.path, '/rest/v1/rpc/dev_overview');
      expect(seen.headers['apikey'], _config.key);
      expect(sent, {'p_key': 'developer-secret'});
      expect(overview.schools, hasLength(1));
      final school = overview.schools.single;
      expect(school.name, 'أكاديمية أثينة');
      expect(school.perpetual, isFalse);
      expect(school.paid, 9000);
      expect(school.payments.single.kind, PaymentKind.deposit);
      expect(school.expiredAt(overview.now), isTrue);
      expect(overview.totalPaid, 9000);
      final recovery = overview.recoveries.single;
      expect(recovery.roleLabel, 'أستاذ');
      expect(recovery.schoolUrl, _schoolUrl);
    });

    test('تسجيل الباقي يرسل نوعه ويعيد المدرسة نهائية', () async {
      late Map<String, Object?> sent;
      final console = DeveloperConsole(
        _config,
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, Object?>;
          return _json({
            'ok': true,
            'school': _school(state: 'perpetual', until: null, paid: 45000),
          });
        }),
      );
      final school = await console.recordPayment(
        'developer-secret',
        slug: 'athena',
        amount: 36000,
        kind: PaymentKind.remainder,
      );
      expect(sent['p_kind'], 'remainder');
      expect(sent['p_amount'], 36000);
      expect(school.perpetual, isTrue);
      expect(school.expiredAt(DateTime(2030)), isFalse);
      expect(school.paid, 45000);
    });

    test(
      'مفتاح ميزة لمدرسة: يرسل اسمها وقيمتها ويعيد المدرسة بمفاتيحها',
      () async {
        final sent = <Map<String, Object?>>[];
        final console = DeveloperConsole(
          _config,
          client: MockClient((request) async {
            expect(request.url.path, '/rest/v1/rpc/dev_set_feature');
            final body = jsonDecode(request.body) as Map<String, Object?>;
            sent.add(body);
            return _json({
              'ok': true,
              'school': _school(
                features: body['p_value'] == null
                    ? const {}
                    : {'assistant': body['p_value']},
              ),
            });
          }),
        );
        final off = await console.setFeature(
          'developer-secret',
          slug: 'athena',
          feature: SchoolFeatureKeys.assistant,
          value: false,
        );
        expect(sent.last, {
          'p_key': 'developer-secret',
          'p_slug': 'athena',
          'p_feature': 'assistant',
          'p_value': false,
        });
        expect(off.features.isOn(SchoolFeatureKeys.assistant), isFalse);
        expect(off.features.isOverridden(SchoolFeatureKeys.assistant), isTrue);
        expect(off.features.isOn(SchoolFeatureKeys.sheetImport), isTrue);

        final reset = await console.setFeature(
          'developer-secret',
          slug: 'athena',
          feature: SchoolFeatureKeys.assistant,
          value: null,
        );
        expect(sent.last['p_value'], isNull);
        expect(sent.last.containsKey('p_value'), isTrue);
        expect(reset.features, SchoolFeatureSwitches.none);
      },
    );

    test('رفض كلمة السر وكثرة المحاولات وانقطاع الاتصال', () async {
      Future<void> expectFailure(
        http.Response Function() reply,
        DeveloperFailure failure,
      ) async {
        final console = DeveloperConsole(
          _config,
          client: MockClient((_) async => reply()),
        );
        await expectLater(
          console.overview('wrong'),
          throwsA(
            isA<DeveloperException>().having(
              (e) => e.failure,
              'failure',
              failure,
            ),
          ),
        );
      }

      await expectFailure(
        () => _json({'error': 'denied'}),
        DeveloperFailure.denied,
      );
      await expectFailure(
        () => _json({'error': 'rate_limited'}),
        DeveloperFailure.rateLimited,
      );
      await expectFailure(
        () => _json({'error': 'not_configured'}),
        DeveloperFailure.notConfigured,
      );
      await expectFailure(
        () => _json('oops', 500),
        DeveloperFailure.unavailable,
      );
      await expectFailure(
        () => throw const SocketException('down'),
        DeveloperFailure.offline,
      );
    });

    test('إكمال الاستعادة: كلمة مؤقتة على خادم المدرسة ثم إنهاء الطلب', () async {
      final calls = <String, Map<String, Object?>>{};
      final console = DeveloperConsole(
        _config,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          calls['${request.url.host}${request.url.path}'] = body;
          if (request.url.path.endsWith('complete_password_recovery')) {
            expect(request.headers['apikey'], 'sb_publishable_school');
            return _json({
              'ok': true,
              'name': 'أحمد بن علي',
              'email': 'n-rt1@name.school.local',
              'role': 'teacher',
              'phone': '0661234567',
            });
          }
          return _json({'ok': true});
        }),
      );
      final request = RecoveryRequest.tryParse(_recovery())!;
      final account = await console.completeRecovery(
        'developer-secret',
        request,
        temporaryPassword: 'Temp2345',
      );
      final school =
          calls['bbbbbbbbbbbbbbbbbbbb.supabase.co/rest/v1/rpc/complete_password_recovery']!;
      expect(school['p_request'], request.requestId);
      expect(school['p_token'], request.token);
      expect(school['p_password'], 'Temp2345');
      final resolved =
          calls['aaaaaaaaaaaaaaaaaaaa.supabase.co/rest/v1/rpc/dev_resolve_recovery']!;
      expect(resolved, {
        'p_key': 'developer-secret',
        'p_id': 'r1',
        'p_status': 'done',
      });
      expect(account.login, 'أحمد بن علي');
      expect(account.password, 'Temp2345');
      expect(account.message, contains('Temp2345'));
      final link = account.whatsapp!;
      expect(link.host, 'wa.me');
      expect(link.path, '/213661234567');
      expect(link.queryParameters['text'], contains('Temp2345'));
    });

    test('رمز منتهٍ أو مستعمل لا يُنهي الطلب', () async {
      var resolved = false;
      final console = DeveloperConsole(
        _config,
        client: MockClient((request) async {
          if (request.url.path.endsWith('dev_resolve_recovery')) {
            resolved = true;
          }
          return _json({'error': 'invalid'});
        }),
      );
      await expectLater(
        console.completeRecovery(
          'developer-secret',
          RecoveryRequest.tryParse(_recovery())!,
        ),
        throwsA(
          isA<DeveloperException>().having(
            (e) => e.failure,
            'failure',
            DeveloperFailure.notFound,
          ),
        ),
      );
      expect(resolved, isFalse);
    });

    test('صاحب المدرسة يدخل برقم هاتفه، ولا رابط واتساب دون رقم', () {
      const owner = RecoveredAccount(
        name: 'المدير',
        login: '0550123456',
        phone: null,
        password: 'Temp2345',
      );
      expect(owner.whatsapp, isNull);
      expect(
        LoginCredentials.displayLogin(
          '0550123456@school.local',
          name: 'المدير',
        ),
        '0550123456',
      );
    });
  });

  group('PasswordRecoveryClient', () {
    test('يرسل الاسم والرقم وعنوان المدرسة ويقرأ النتيجة', () async {
      late http.Request seen;
      final client = PasswordRecoveryClient(
        client: MockClient((request) async {
          seen = request;
          return _json('sent');
        }),
      );
      final result = await client.request(
        schoolUrl: '$_schoolUrl/',
        key: 'sb_publishable_school',
        name: ' أحمد بن علي ',
        phone: '0661234567',
      );
      expect(result, RecoveryResult.sent);
      expect(result.success, isTrue);
      expect(
        seen.url.toString(),
        '$_schoolUrl/rest/v1/rpc/request_password_recovery',
      );
      expect(jsonDecode(seen.body), {
        'p_name': 'أحمد بن علي',
        'p_phone': '0661234567',
        'p_school_url': _schoolUrl,
      });
    });

    test('كل رد يصير رسالة مفهومة', () async {
      Future<RecoveryResult> reply(http.Response Function() response) =>
          PasswordRecoveryClient(client: MockClient((_) async => response()))
              .request(
                schoolUrl: _schoolUrl,
                key: 'k',
                name: 'أحمد',
                phone: '0661234567',
              );

      expect(await reply(() => _json('no_match')), RecoveryResult.noMatch);
      expect(await reply(() => _json('already')), RecoveryResult.already);
      expect(await reply(() => _json('busy')), RecoveryResult.busy);
      expect(
        await reply(() => _json('unavailable')),
        RecoveryResult.unavailable,
      );
      expect(await reply(() => _json('x', 404)), RecoveryResult.unavailable);
      expect(
        await reply(() => throw const SocketException('down')),
        RecoveryResult.offline,
      );
      expect(
        await PasswordRecoveryClient().request(
          schoolUrl: '',
          key: '',
          name: 'a',
          phone: 'b',
        ),
        RecoveryResult.unavailable,
      );
    });
  });
}
