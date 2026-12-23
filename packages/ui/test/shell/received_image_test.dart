import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/src/shell/received_image.dart';

/// صورة PNG سليمة من نقطة واحدة.
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// ترويسة PNG تصف صورة [width]×[height] بلا بياناتها.
Uint8List _header(int width, int height) {
  final bytes = Uint8List.fromList(_pixel);
  final data = ByteData.sublistView(bytes)
    ..setUint32(16, width)
    ..setUint32(20, height);
  // رمز التحقق لقطعة IHDR (النوع والبيانات).
  var crc = 0xffffffff;
  for (var i = 12; i < 29; i++) {
    crc ^= bytes[i];
    for (var bit = 0; bit < 8; bit++) {
      crc = crc.isOdd ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  data.setUint32(29, crc ^ 0xffffffff);
  return bytes;
}

Future<void> _show(WidgetTester tester, Uint8List bytes) async {
  await tester.pumpWidget(
    ClayApp(
      app: AppIdentity.teacher,
      home: Scaffold(body: ReceivedImage(bytes)),
    ),
  );
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  final refused = find.textContaining('تعذّر عرض هذه الصورة');

  testWidgets('صورة سليمة تُعرض', (tester) async {
    await _show(tester, _pixel);
    expect(find.byType(Image), findsOneWidget);
    expect(refused, findsNothing);
  });

  testWidgets('ملف ليس صورة: رسالة مكانها', (tester) async {
    await _show(tester, Uint8List.fromList(utf8.encode('not an image')));
    expect(refused, findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ملف صغير يصف صورة هائلة: لا تُفكّ', (tester) async {
    await _show(tester, _header(60000, 60000));
    expect(refused, findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
