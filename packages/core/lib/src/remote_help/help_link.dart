import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart'
    show
        RealtimeChannel,
        RealtimeChannelConfig,
        RealtimeClient,
        RealtimeSubscribeStatus;

import '../app/school_directory.dart';

/// صيغة صورة الشاشة: فيديو H.264 من مرمِّز الجهاز، أو JPEG حيث لا مرمِّز.
enum HelpCodec { h264, jpeg }

/// صورة من شاشة التطبيق بعد ضغطها.
class HelpFrame {
  const HelpFrame({
    required this.codec,
    required this.key,
    required this.seq,
    required this.width,
    required this.height,
    required this.contentHeight,
    required this.data,
  });

  final HelpCodec codec;

  /// صورة كاملة تُفهم وحدها، دون ما قبلها.
  final bool key;
  final int seq;
  final int width;
  final int height;

  /// ما تشغله الشاشة من [height]؛ الباقي حشو ليكون الطول من مضاعفات 16.
  final int contentHeight;
  final Uint8List data;

  static const int _header = 14;

  /// رسائل القناة لا تتجاوز 256 كيلوبايت، فتُقسم الصورة الكبيرة.
  List<Uint8List> split([int maxBytes = 200 * 1024]) {
    final room = maxBytes - _header;
    final parts = math.max(1, (data.length / room).ceil());
    return [
      for (var i = 0; i < parts; i++)
        () {
          final body = Uint8List.sublistView(
            data,
            i * room,
            math.min(data.length, (i + 1) * room),
          );
          final out = Uint8List(_header + body.length)..setAll(_header, body);
          ByteData.sublistView(out)
            ..setUint8(0, codec.index)
            ..setUint8(1, key ? 1 : 0)
            ..setUint32(2, seq)
            ..setUint16(6, width)
            ..setUint16(8, height)
            ..setUint16(10, contentHeight)
            ..setUint8(12, i)
            ..setUint8(13, parts);
          return out;
        }(),
    ];
  }
}

/// يجمع أجزاء الصور. جزء تالف أو صورة ضاع منها جزء تُترك.
class HelpFrameJoiner {
  final _parts = <Uint8List>[];
  int _seq = -1;

  HelpFrame? add(Uint8List message) {
    if (message.length < HelpFrame._header) return null;
    final head = ByteData.sublistView(message);
    final codec = head.getUint8(0);
    final part = head.getUint8(12);
    final parts = head.getUint8(13);
    final seq = head.getUint32(2);
    if (codec >= HelpCodec.values.length || part >= parts) return null;
    if (part == 0) {
      _parts.clear();
      _seq = seq;
    } else if (seq != _seq || part != _parts.length) {
      _parts.clear();
      _seq = -1;
      return null;
    }
    _parts.add(Uint8List.sublistView(message, HelpFrame._header));
    if (_parts.length < parts) return null;
    final data = parts == 1
        ? _parts.single
        : (BytesBuilder(copy: false)..addAllParts(_parts)).takeBytes();
    _parts.clear();
    _seq = -1;
    return HelpFrame(
      codec: HelpCodec.values[codec],
      key: head.getUint8(1) == 1,
      seq: seq,
      width: head.getUint16(6),
      height: head.getUint16(8),
      contentHeight: head.getUint16(10),
      data: data,
    );
  }
}

/// SPS وPPS من أول صورة كاملة في تدفق H.264 (صيغة Annex B)، ومعهما رمز البداية: يطلبهما فاكّ الفيديو قبل أول صورة.
({Uint8List sps, Uint8List pps})? h264ParameterSets(Uint8List data) {
  final starts = <int>[
    for (var i = 0; i + 3 < data.length; i++)
      if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1) i,
  ];
  Uint8List? find(int type) {
    for (final (n, start) in starts.indexed) {
      if (data[start + 3] & 0x1f != type) continue;
      var end = n + 1 < starts.length ? starts[n + 1] : data.length;
      // رمز البداية التالي قد يكون بأربع بايتات.
      while (end > start + 4 && data[end - 1] == 0) {
        end--;
      }
      return Uint8List.fromList([0, ...data.getRange(start, end)]);
    }
    return null;
  }

  final sps = find(7);
  final pps = find(8);
  return sps == null || pps == null ? null : (sps: sps, pps: pps);
}

extension on BytesBuilder {
  void addAllParts(List<Uint8List> parts) => parts.forEach(add);
}

/// القناة بين الجهازين: صور (ثنائية) وأوامر صغيرة (JSON).
abstract interface class HelpLink {
  Stream<Uint8List> get pictures;
  Stream<Map<String, Object?>> get commands;

  /// هل القناة موصولة الآن؟ تعيد الوصل وحدها بعد الانقطاع.
  Stream<bool> get connected;

  void sendPicture(Uint8List bytes);
  void sendCommand(Map<String, Object?> command);
  Future<void> close();
}

/// قناة بثّ خاصة في مشروع الدليل، اسمها عشوائي لكل جلسة. لا شيء يُخزَّن فيها.
class RealtimeHelpLink implements HelpLink {
  RealtimeHelpLink(DirectoryConfig config, String topic)
    : _client = RealtimeClient(
        '${config.url.replaceAll(RegExp(r'/+$'), '').replaceFirst('http', 'ws')}'
        '/realtime/v1',
        params: {'apikey': config.key},
        headers: {'apikey': config.key},
      ) {
    _channel =
        _client.channel(
            'help:$topic',
            const RealtimeChannelConfig(private: true),
          )
          ..onBroadcast(
            event: 'v',
            callback: (message) {
              final bytes = message['payload'];
              if (bytes is Uint8List) _pictures.add(bytes);
            },
          )
          ..onBroadcast(
            event: 'c',
            callback: (message) {
              final command = message['payload'];
              if (command is Map) _commands.add(command.cast());
            },
          )
          ..subscribe((status, [_]) {
            _up = status == RealtimeSubscribeStatus.subscribed;
            if (!_connected.isClosed) _connected.add(_up);
          });
  }

  final RealtimeClient _client;
  late final RealtimeChannel _channel;
  bool _up = false;
  final _pictures = StreamController<Uint8List>.broadcast();
  final _commands = StreamController<Map<String, Object?>>.broadcast();
  final _connected = StreamController<bool>.broadcast();

  @override
  Stream<Uint8List> get pictures => _pictures.stream;

  @override
  Stream<Map<String, Object?>> get commands => _commands.stream;

  @override
  Stream<bool> get connected => _connected.stream;

  @override
  void sendPicture(Uint8List bytes) => _send('v', {'payload': bytes});

  @override
  void sendCommand(Map<String, Object?> command) =>
      _send('c', {'payload': command});

  void _send(String event, Map<String, Object?> payload) {
    // دون وصل تتحوّل الرسالة إلى طلب HTTP لكل واحدة، فتُترك: يلحقها طلب صورة كاملة بعد الوصل.
    if (!_client.isConnected || !_up) return;
    unawaited(_channel.sendBroadcastMessage(event: event, payload: payload));
  }

  @override
  Future<void> close() async {
    await _connected.close();
    await _client.removeChannel(_channel);
    await _client.disconnect();
    await _pictures.close();
    await _commands.close();
  }
}
