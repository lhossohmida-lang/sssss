import 'dart:async';
import 'dart:typed_data';

import 'package:school_core/school_core.dart';

/// طرفا قناة في الذاكرة: ما يرسله أحدهما يصل إلى الآخر بعد [delay]، ويمكن قطعها أو إضاعة رسائل منها.
class FakeHelpLink implements HelpLink {
  FakeHelpLink._(this.delay);

  static (FakeHelpLink, FakeHelpLink) pair({
    Duration delay = const Duration(milliseconds: 100),
  }) {
    final (a, b) = (FakeHelpLink._(delay), FakeHelpLink._(delay));
    a._other = b;
    b._other = a;
    return (a, b);
  }

  final Duration delay;
  late final FakeHelpLink _other;
  final _pictures = StreamController<Uint8List>.broadcast();
  final _commands = StreamController<Map<String, Object?>>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  bool up = false;
  bool closed = false;

  /// يسقط الصور المرسلة.
  bool dropPictures = false;
  final sentPictures = <Uint8List>[];
  final sentCommands = <Map<String, Object?>>[];

  void connect({bool value = true}) {
    up = value;
    _connected.add(value);
  }

  @override
  Stream<Uint8List> get pictures => _pictures.stream;
  @override
  Stream<Map<String, Object?>> get commands => _commands.stream;
  @override
  Stream<bool> get connected => _connected.stream;

  @override
  void sendPicture(Uint8List bytes) {
    if (!up || closed) return;
    sentPictures.add(bytes);
    if (dropPictures) return;
    Timer(delay, () {
      if (_other.up && !_other.closed) _other._pictures.add(bytes);
    });
  }

  @override
  void sendCommand(Map<String, Object?> command) {
    if (!up || closed) return;
    sentCommands.add(command);
    Timer(delay, () {
      if (_other.up && !_other.closed) _other._commands.add(command);
    });
  }

  @override
  Future<void> close() async {
    closed = true;
    await _pictures.close();
    await _commands.close();
    await _connected.close();
  }
}
