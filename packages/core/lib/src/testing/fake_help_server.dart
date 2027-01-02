import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../app/school_directory.dart';
import '../remote_help/help_directory.dart';

/// دليل مزيَّف لجلسة مساعدة واحدة، بمراحل `0017_remote_help.sql`.
class FakeHelpServer {
  static const String password = 'developer-secret';

  String stage = 'waiting';
  String? number;
  String? reason;
  bool opened = false;
  bool enabled = true;
  bool trials = true;
  int secondsLeft = 900;
  int bytes = 0;
  final calls = <(String, Map<String, Object?>)>[];

  late final HelpDirectory directory = HelpDirectory(
    const DirectoryConfig(url: 'https://xyz.supabase.co', key: 'k'),
    client: MockClient((request) async {
      final body = (jsonDecode(request.body) as Map).cast<String, Object?>();
      final name = request.url.pathSegments.last;
      calls.add((name, body));
      return http.Response.bytes(
        utf8.encode(jsonEncode(_answer(name, body))),
        200,
      );
    }),
  );

  Map<String, Object?> get _state => {
    'stage': stage,
    'number': number,
    'topic': stage == 'live' ? 'topic' : null,
    'seconds_left': stage == 'live' ? secondsLeft : null,
    'reason': reason,
  };

  void _move(String to, {String? code, String? why}) {
    stage = to;
    number = code;
    reason = why;
  }

  Map<String, Object?> _answer(String name, Map<String, Object?> body) {
    if (name.startsWith('dev_') && body['p_key'] != password) {
      return {'error': 'denied'};
    }
    switch ((name, body['p_do'])) {
      case ('help_open', _):
        if (!enabled) return {'error': 'off'};
        opened = true;
        _move('waiting');
        return {'id': 'session', 'secret': 'secret'};
      case ('help_sync', 'accept') when stage == 'asked':
        stage = 'live';
      case ('help_sync', 'extend') when stage == 'live':
        secondsLeft = 900;
      case ('help_sync', 'refuse'):
        _move('ended', why: 'refused');
      case ('help_sync', 'end'):
        _move('ended', why: 'customer');
      case ('dev_help', 'ask') when stage == 'waiting':
        _move('asked', code: '4821');
      case ('dev_help', 'end'):
        _move('ended', why: 'developer');
      case ('dev_help_list' || 'dev_help_config', _):
        enabled = body['p_enabled'] as bool? ?? enabled;
        trials = body['p_trials'] as bool? ?? trials;
        return {
          'enabled': enabled,
          'trials': trials,
          'month_bytes': bytes,
          'month_limit': 2147483648,
          'sessions': [
            if (opened && stage != 'ended')
              {
                'id': 'session',
                'stage': stage,
                'label': 'هاتف',
                'trial': true,
                'name': 'مدرسة النور',
              },
          ],
        };
    }
    if (name == 'help_sync') bytes = body['p_bytes']! as int;
    return _state;
  }
}
