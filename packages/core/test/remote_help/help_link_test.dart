import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

HelpFrame _frame(int seq, int size, {bool key = true}) => HelpFrame(
  codec: HelpCodec.h264,
  key: key,
  seq: seq,
  width: 544,
  height: 1184,
  contentHeight: 1180,
  data: Uint8List.fromList(List.generate(size, (i) => (i * 7 + seq) & 255)),
);

void main() {
  group('تقسيم الصور', () {
    test('صورة صغيرة في رسالة واحدة، وكبيرة في رسائل لا تتجاوز الحد', () {
      final joiner = HelpFrameJoiner();
      final small = _frame(1, 900).split();
      expect(small, hasLength(1));
      final back = joiner.add(small.single)!;
      expect(
        (back.seq, back.key, back.width, back.height, back.contentHeight),
        (1, true, 544, 1184, 1180),
      );
      expect(back.data, _frame(1, 900).data);

      final parts = _frame(2, 1000).split(300);
      expect(parts, hasLength(4));
      expect(parts.map((p) => p.length).reduce(max), lessThanOrEqualTo(300));
      for (final part in parts.take(3)) {
        expect(joiner.add(part), isNull);
      }
      expect(joiner.add(parts.last)!.data, _frame(2, 1000).data);
    });

    test('جزء ضائع أو تالف لا يُخرج صورة، وما بعده يُجمع', () {
      final joiner = HelpFrameJoiner();
      final broken = _frame(3, 1000).split(300);
      expect(joiner.add(broken[0]), isNull);
      expect(joiner.add(broken[2]), isNull);
      expect(joiner.add(broken[3]), isNull);
      expect(joiner.add(Uint8List(5)), isNull);
      expect(joiner.add(Uint8List(20)..[0] = 99), isNull);
      expect(joiner.add(_frame(4, 10).split().single)!.seq, 4);
    });
  });

  test(
    'قناة البث: خاصة، والصور تصل ثنائية كما هي والأوامر JSON، وتعود بعد انقطاع',
    () async {
      final server = await FakeRealtimeServer.start();
      addTearDown(server.stop);
      final config = DirectoryConfig(url: server.url, key: 'sb_publishable_x');
      final host = RealtimeHelpLink(config, 'abc');
      final viewer = RealtimeHelpLink(config, 'abc');
      final stranger = RealtimeHelpLink(config, 'other');
      addTearDown(() async {
        await host.close();
        await viewer.close();
        await stranger.close();
      });
      final leaked = <Object>[];
      stranger.pictures.listen(leaked.add);
      await Future.wait([
        host.connected.firstWhere((up) => up),
        viewer.connected.firstWhere((up) => up),
        stranger.connected.firstWhere((up) => up),
      ]);
      expect(server.joins.every((j) => j.private), isTrue);
      expect(server.joins.first.topic, 'realtime:help:abc');

      final frame = _frame(7, 60000);
      final picture = viewer.pictures.first;
      host.sendPicture(frame.split().single);
      expect(HelpFrameJoiner().add(await picture)!.data, frame.data);

      final command = host.commands.first;
      viewer.sendCommand({
        't': 'p',
        'e': [
          [0, 0.5, 0.25, 0],
        ],
      });
      final got = await command;
      expect(got['t'], 'p');
      expect((got['e']! as List).single, [0, 0.5, 0.25, 0]);
      expect(leaked, isEmpty);

      // انقطاع: لا ترمي الإرسالات شيئاً، ثم تعود القناة وحدها.
      final down = viewer.connected.firstWhere((up) => !up);
      final back = viewer.connected
          .firstWhere((up) => !up)
          .then((_) => viewer.connected.firstWhere((up) => up));
      await server.dropEveryone();
      await down;
      viewer.sendCommand({'t': 'key'});
      await back;
    },
  );
}
