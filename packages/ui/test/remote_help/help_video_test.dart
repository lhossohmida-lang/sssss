import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// صورة كاملة كما يخرجها مرمِّز الجهاز: SPS ثم PPS ثم الصورة.
final _key = Uint8List.fromList([
  ...[0, 0, 0, 1, 0x67, 66, 0, 31],
  ...[0, 0, 0, 1, 0x68, 0xce],
  ...[0, 0, 0, 1, 0x65, 7, 7, 7],
]);

HelpFrame _frame(int seq, Uint8List data, {required bool key}) => HelpFrame(
  codec: HelpCodec.h264,
  key: key,
  seq: seq,
  width: 544,
  height: 1184,
  contentHeight: 1178,
  data: data,
);

void main() {
  final calls = <MethodCall>[];
  Object? Function(MethodCall call)? answer;

  setUp(() {
    calls.clear();
    answer = null;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(helpChannel, (call) async {
          calls.add(call);
          return answer?.call(call);
        });
  });

  testWidgets('المرمِّز: الصور كما يعيدها الجهاز، وقد لا تخرج صورة بعد', (
    tester,
  ) async {
    final encoder = await openHelpEncoder({HelpCodec.h264, HelpCodec.jpeg});
    expect(encoder.codec, HelpCodec.h264);
    final image = HelpImage(Uint8List(16 * 16 * 4), 16, 16, 16);
    answer = (_) => <Object?>[];
    expect(await encoder.encode(image, key: true), isEmpty);
    answer = (_) => <Object?>[
      <Object?, Object?>{'data': _key, 'key': true},
      <Object?, Object?>{'data': Uint8List(3), 'key': false},
    ];
    final pictures = await encoder.encode(image, key: false);
    expect(pictures.map((p) => (p.data.length, p.key)), [
      (_key.length, true),
      (3, false),
    ]);
    final sent = calls.last.arguments as Map<Object?, Object?>;
    expect(sent.keys, {'rgba', 'width', 'height', 'key', 'bitrate'});
  });

  testWidgets('العرض: يفتح الفاكّ من أول صورة كاملة، ويطلب غيرها إن تعطّل', (
    tester,
  ) async {
    var broken = 0;
    final player = HelpPlayer(onBroken: () => broken++);
    addTearDown(player.dispose);
    answer = (call) => call.method == 'decoderOpen' ? 5 : null;

    player.show(_frame(1, Uint8List(9), key: false));
    await tester.pumpAndSettle();
    expect(broken, 1);
    expect(calls, isEmpty);

    player.show(_frame(2, _key, key: true));
    player.show(_frame(3, Uint8List(9), key: false));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), ['decoderOpen', 'decode', 'decode']);
    final opened = calls.first.arguments as Map<Object?, Object?>;
    expect(opened['sps'], [0, 0, 0, 1, 0x67, 66, 0, 31]);
    expect(opened['pps'], [0, 0, 0, 1, 0x68, 0xce]);
    expect(player.content, const Size(544, 1178));

    answer = (call) => throw PlatformException(code: 'video');
    player.show(_frame(4, Uint8List(9), key: false));
    await tester.pumpAndSettle();
    expect(broken, 2);
    expect(calls.last.method, 'decoderClose');
  });
}
