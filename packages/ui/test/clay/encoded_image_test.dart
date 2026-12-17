import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/school_ui.dart';

void main() {
  final png = base64Encode(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xFF, 0xFF, 0x3F,
    0x00, 0x05, 0xFE, 0x02, 0xFE, 0xA7, 0x35, 0x81, 0x84, 0x00, 0x00, 0x00,
    0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);

  test('النص نفسه يعيد المزوّد نفسه فلا تُفك الصورة مع كل إعادة رسم', () {
    final first = encodedImage(png);
    expect(first, isA<MemoryImage>());
    expect(identical(encodedImage(png), first), isTrue);
  });

  test('بعرض: تُفك الصورة بحجم العرض، والمفتاح ثابت بين الإعادات', () {
    final small = encodedImage(png, width: 128);
    expect(small, isA<ResizeImage>());
    expect((small! as ResizeImage).width, 128);
    expect(encodedImage(png, width: 128), small);
  });

  test('نص تالف يعيد null بدل أن يكسر الشاشة', () {
    expect(encodedImage('ليس صورة!'), isNull);
  });

  test('المخزن محدود: الصور القديمة تخرج منه', () {
    final first = encodedImage(png);
    for (var i = 0; i < 80; i++) {
      encodedImage(base64Encode([i, 1, 2, 3]));
    }
    expect(identical(encodedImage(png), first), isFalse);
  });
}
