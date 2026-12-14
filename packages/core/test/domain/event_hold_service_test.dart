import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

void main() {
  test('كل نتائج الخادم تُقرأ، والمجهول «غير متاح»', () {
    for (final code in [
      'ok',
      'confirmed',
      'exists',
      'full',
      'closed',
      'level',
      'limit',
      'denied',
      'not_found',
      'paid',
    ]) {
      expect(EventHoldResult.fromCode(code).code, code);
    }
    expect(EventHoldResult.fromCode('???'), EventHoldResult.unavailable);
    expect(EventHoldResult.fromCode(null), EventHoldResult.unavailable);
  });

  test('التسجيل يرسل المعرّف المحسوم، والنجاح يطلب مزامنة', () async {
    final calls = <(String, Map<String, Object?>)>[];
    var synced = 0;
    final service = EventHoldService((function, params) async {
      calls.add((function, params));
      return function == 'register_event_hold' ? 'ok' : 'ok';
    }, onChanged: () async => synced++);
    expect(await service.register('e1', 's1'), EventHoldResult.ok);
    expect(calls.single.$1, 'register_event_hold');
    expect(calls.single.$2, {
      'p_event_id': 'e1',
      'p_student_id': 's1',
      'p_participant_id': StableId.eventParticipant('e1', 's1'),
    });
    expect(synced, 1);
    expect(await service.cancel('e1', 's1'), EventHoldResult.cancelled);
    expect(calls.last.$1, 'cancel_event_hold');
    expect(synced, 2);
  });

  test('الرفض لا يطلب مزامنة، وفشل الاتصال يُترجم', () async {
    var synced = 0;
    final full = EventHoldService(
      (_, _) async => 'full',
      onChanged: () async => synced++,
    );
    expect(await full.register('e1', 's1'), EventHoldResult.full);
    expect(synced, 0);
    final offline = EventHoldService(
      (_, _) async => throw const EventHoldFailure(EventHoldResult.offline),
    );
    expect(await offline.register('e1', 's1'), EventHoldResult.offline);
    expect(await offline.seatsLeft(['e1']), isNull);
  });

  test('العميل البعيد: جلسة المستخدم، و404 «غير متاح»، والأماكن', () async {
    final requests = <http.Request>[];
    var status = 200;
    Object? body = 'ok';
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
    });
    String? token = 'user-token';
    final service = EventHoldService.remote(
      url: 'https://school.example/',
      apiKey: 'anon-key',
      accessToken: () => token,
      client: client,
    );
    expect(await service.register('e1', 's1'), EventHoldResult.ok);
    final sent = requests.single;
    expect(
      sent.url.toString(),
      'https://school.example/rest/v1/rpc/register_event_hold',
    );
    expect(sent.headers['Authorization'], 'Bearer user-token');
    expect(sent.headers['apikey'], 'anon-key');

    body = {'e1': 3, 'e2': 0};
    expect(await service.seatsLeft(['e1', 'e2']), {'e1': 3, 'e2': 0});
    expect(jsonDecode(requests.last.body), {
      'p_event_ids': ['e1', 'e2'],
    });

    status = 404;
    expect(await service.register('e1', 's1'), EventHoldResult.unavailable);
    token = null;
    status = 200;
    expect(await service.register('e1', 's1'), EventHoldResult.unavailable);
  });
}
