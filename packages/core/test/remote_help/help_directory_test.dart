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

void main() {
  late List<(String, Map<String, Object?>)> calls;
  HelpDirectory directory(Object? answer, {int status = 200}) {
    calls = [];
    return HelpDirectory(
      _config,
      client: MockClient((request) async {
        calls.add((
          request.url.pathSegments.last,
          (jsonDecode(request.body) as Map).cast(),
        ));
        return http.Response.bytes(utf8.encode(jsonEncode(answer)), status);
      }),
    );
  }

  Future<HelpFailure> failure(Future<Object?> call) async {
    try {
      await call;
    } on HelpException catch (e) {
      return e.failure;
    }
    fail('لم يُرفض');
  }

  test('صاحب المدرسة يفتح ثم يقبل', () async {
    final ticket = await directory({'id': 'i1', 'secret': 's1'})
        .open(schoolUrl: 'https://x', label: 'هاتف');
    expect((ticket.id, ticket.secret), ('i1', 's1'));
    expect(calls.single.$1, 'help_open');
    expect(calls.single.$2, {
      'p_school': 'https://x',
      'p_device': null,
      'p_label': 'هاتف',
    });

    final status = await directory({
      'stage': 'live',
      'number': '0042',
      'topic': 'tt',
      'seconds_left': 900,
      'reason': null,
    }).sync(ticket, action: 'accept', bytes: 5, messages: 2);
    expect(status.stage, HelpStage.live);
    expect(
      (status.number, status.topic, status.secondsLeft),
      ('0042', 'tt', 900),
    );
    expect(calls.single.$2['p_do'], 'accept');
    expect(calls.single.$2['p_bytes'], 5);
  });

  test('المطوّر يرى المنتظرين ويطلب', () async {
    final overview = await directory({
      'enabled': true,
      'trials': false,
      'month_bytes': 10,
      'month_limit': 100,
      'sessions': [
        {
          'id': 'i1',
          'name': 'أ',
          'label': 'هاتف',
          'trial': true,
          'stage': 'asked',
        },
        'تالف',
      ],
    }).overview('pw');
    expect(overview.waiting.single.stage, HelpStage.asked);
    expect(overview.waiting.single.trial, isTrue);
    expect((overview.enabled, overview.trials), (true, false));
    await directory({'stage': 'asked'}).developer('pw', 'i1', action: 'ask');
    expect(calls.single.$2, {'p_key': 'pw', 'p_id': 'i1', 'p_do': 'ask'});
  });

  test('أسباب الرفض', () async {
    expect(
      await failure(directory({'error': 'off'}).open(label: '')),
      HelpFailure.off,
    );
    expect(
      await failure(directory({'error': 'limit'}).developer('p', 'i')),
      HelpFailure.limit,
    );
    expect(
      await failure(
        directory({'message': 'rate_limited'}, status: 400).overview('p'),
      ),
      HelpFailure.rateLimited,
    );
    expect(
      await failure(directory('x', status: 500).overview('p')),
      HelpFailure.unavailable,
    );
    expect(
      await failure(directory({'stage': 'new'}).developer('p', 'i')),
      HelpFailure.unavailable,
    );
    final offline = HelpDirectory(
      _config,
      client: MockClient((_) async => throw const SocketException('x')),
    );
    expect(await failure(offline.overview('p')), HelpFailure.offline);
  });
}
