import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// خادم بثّ محلي يتكلم بروتوكول Realtime 2.0.0 كما في وثائق Supabase: دخول، نبض، ورسائل JSON وثنائية تصل إلى بقية من في القناة.
class FakeRealtimeServer {
  FakeRealtimeServer._(this._server) {
    _server.listen((request) async {
      _accept(await WebSocketTransformer.upgrade(request));
    });
  }

  static Future<FakeRealtimeServer> start() async => FakeRealtimeServer._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  );

  final HttpServer _server;
  final _members = <WebSocket, String>{};

  /// ما أرسله كل داخل عند الدخول.
  final joins = <({String topic, bool private})>[];

  /// قنوات يُقبل دخولها؛ null يقبل الكل.
  Set<String>? allowed;

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> dropEveryone() async {
    for (final socket in _members.keys.toList()) {
      await socket.close();
    }
  }

  Future<void> stop() => _server.close(force: true);

  void _accept(WebSocket socket) {
    socket.listen((data) {
      if (data is String) {
        final [joinRef, ref, topic as String, event, payload] =
            jsonDecode(data) as List;
        void reply(String status) => socket.add(
          jsonEncode([
            joinRef,
            ref,
            topic,
            'phx_reply',
            {'status': status, 'response': <String, Object?>{}},
          ]),
        );
        if (event == 'phx_join') {
          final config = (payload as Map)['config'] as Map;
          joins.add((topic: topic, private: config['private'] == true));
          if (!(allowed?.contains(topic) ?? true)) return reply('error');
          _members[socket] = topic;
          reply('ok');
        } else if (event == 'heartbeat' || event == 'phx_leave') {
          reply('ok');
        } else if (event == 'broadcast') {
          _relay(socket, jsonEncode([null, null, topic, event, payload]));
        }
      } else if (data is Uint8List && data[0] == 3) {
        // [3, طول joinRef، ref، الموضوع، الحدث، البيانات الوصفية، الترميز] ثم القيم بهذا الترتيب.
        final [_, join, ref, topic, event, meta, encoding] = data.sublist(0, 7);
        var at = 7 + join + ref;
        final rest = data.sublist(at);
        at = topic + event;
        _relay(
          socket,
          Uint8List.fromList([
            4,
            topic,
            event,
            meta,
            encoding,
            ...rest.sublist(0, at),
            ...rest.sublist(at),
          ]),
        );
      }
    }, onDone: () => _members.remove(socket));
  }

  void _relay(WebSocket from, Object message) {
    final topic = _members[from];
    for (final entry in _members.entries) {
      if (entry.key != from && entry.value == topic) entry.key.add(message);
    }
  }
}
