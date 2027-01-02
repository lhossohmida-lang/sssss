import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

const _config = DirectoryConfig(
  url: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
  key: 'sb_publishable_directory',
);

TrialRecoveryClient _client(http.Response Function(http.Request) reply) =>
    TrialRecoveryClient(
      _config,
      client: MockClient((request) async => reply(request)),
    );

http.Response _json(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('الطلب وحاله واستعمال الموافقة: بالجهاز والرمز وحدهما', () async {
    final calls = <String, Object?>{};
    final client = _client((request) {
      calls[request.url.pathSegments.last] = jsonDecode(request.body);
      return request.url.path.endsWith('_use')
          ? _json({'ok': true})
          : _json({
              'status': 'pending',
              'code': '0042',
              'phone_hint': '05•••••456',
            });
    });
    final token = TrialRecoveryClient.newToken();
    expect(token, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(TrialRecoveryClient.newToken(), isNot(token));

    final request = await client.request('device', token);
    expect(request.status, TrialRecoveryStatus.pending);
    expect(request.code, '0042');
    expect(request.phoneHint, '05•••••456');
    expect(request.message, contains('0042'));
    expect(request.message, isNot(contains(token)));
    await client.status('device', token);
    expect(await client.use('device', token), isTrue);
    expect(calls.keys, [
      'trial_recovery_request',
      'trial_recovery_status',
      'trial_recovery_use',
    ]);
    expect(
      calls.values,
      everyElement({'p_device': 'device', 'p_token': token}),
    );
  });

  test('كل حال يعيده الدليل، وما لا يُعرف كأنه لا طلب', () async {
    Future<TrialRecoveryStatus> of(Map<String, Object?> body) async =>
        (await _client((_) => _json(body)).status('d', 't')).status;
    for (final status in TrialRecoveryStatus.values) {
      expect(await of({'status': status.name}), status);
    }
    expect(await of({'status': 'used'}), TrialRecoveryStatus.none);
    expect(await of({}), TrialRecoveryStatus.none);
    expect(await _client((_) => _json({'ok': false})).use('d', 't'), isFalse);
  });

  test('الرفض والانقطاع ودليل بلا الدالة أسباب مفهومة', () async {
    Future<void> fails(
      http.Response Function(http.Request) reply,
      DirectoryFailure failure,
    ) => expectLater(
      _client(reply).request('d', 't'),
      throwsA(
        isA<DirectoryException>().having((e) => e.failure, 'السبب', failure),
      ),
    );
    await fails(
      (_) => throw const SocketException('down'),
      DirectoryFailure.offline,
    );
    await fails(
      (_) => _json({'error': 'rate_limited'}),
      DirectoryFailure.rateLimited,
    );
    await fails(
      (_) => _json({'error': 'no_trial'}),
      DirectoryFailure.unavailable,
    );
    await fails(
      (_) => _json({'code': 'PGRST202'}, 404),
      DirectoryFailure.unavailable,
    );
    await fails(
      (_) => http.Response('<html>', 200),
      DirectoryFailure.unavailable,
    );
  });
}
