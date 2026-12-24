import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

void main() {
  Uint8List bytes(List<int> values) => Uint8List.fromList(values);

  final pdf = bytes(utf8.encode('%PDF-1.7\n…'));
  final jpeg = bytes([0xFF, 0xD8, 0xFF, 0xE0, 0, 16]);
  final png = bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]);
  final webp = bytes([
    ...'RIFF'.codeUnits,
    1,
    2,
    3,
    4,
    ...'WEBPVP8 '.codeUnits,
  ]);

  test('ملف من نوعه مقبول', () {
    expect(FileSignature.matches('pdf', pdf), isTrue);
    expect(FileSignature.matches('PDF', pdf), isTrue);
    expect(FileSignature.matches('jpg', jpeg), isTrue);
    expect(FileSignature.matches('jpeg', jpeg), isTrue);
    expect(FileSignature.matches('png', png), isTrue);
    expect(FileSignature.matches('webp', webp), isTrue);
  });

  test('صورة بامتداد صورة أخرى مقبولة: الهاتف يسمّيها هكذا أحياناً', () {
    expect(FileSignature.matches('jpg', png), isTrue);
    expect(FileSignature.matches('png', webp), isTrue);
  });

  test('ترويسة PDF بعد بضعة بايتات مقبولة، وبعيداً عن أوله لا', () {
    expect(
      FileSignature.matches('pdf', bytes([0xEF, 0xBB, 0xBF, ...pdf])),
      isTrue,
    );
    expect(
      FileSignature.matches('pdf', bytes([...List.filled(5000, 65), ...pdf])),
      isFalse,
    );
  });

  test('محتوى من نوع آخر، أو ناقص، أو امتداد غير معروف: مرفوض', () {
    final program = bytes('MZ\u0090\u0000'.codeUnits);
    final page = bytes(utf8.encode('<html><script>alert(1)</script></html>'));
    for (final extension in ['pdf', 'jpg', 'jpeg', 'png', 'webp']) {
      expect(
        FileSignature.matches(extension, program),
        isFalse,
        reason: extension,
      );
      expect(
        FileSignature.matches(extension, page),
        isFalse,
        reason: extension,
      );
      expect(FileSignature.matches(extension, Uint8List(0)), isFalse);
    }
    expect(FileSignature.matches('pdf', jpeg), isFalse);
    expect(FileSignature.matches('jpg', pdf), isFalse);
    expect(
      FileSignature.matches('webp', bytes('RIFF1234WAVE'.codeUnits)),
      isFalse,
    );
    for (final extension in ['exe', 'svg', 'html', 'apk', 'js', '']) {
      expect(FileSignature.matches(extension, pdf), isFalse, reason: extension);
    }
  });
}
