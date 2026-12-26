import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// عائلة أيقونات واحدة في الكود: الخطية (`_outlined`)، ترسمها `ClayIcon` بعائلة الشكل المختار.
void main() {
  test('لا أيقونة من عائلة أخرى', () {
    final outside = <String>[];
    for (final root in ['../../packages', '../../apps']) {
      for (final file in Directory(root).listSync(recursive: true)) {
        final path = file.path.replaceAll(r'\', '/');
        if (file is! File ||
            !path.endsWith('.dart') ||
            !path.contains('/lib/') ||
            // روابط إضافات Flutter في مجلدات البناء: ليست من التطبيق.
            path.contains('/ephemeral/') ||
            path.endsWith('clay_icons.dart')) {
          continue;
        }
        final code = file.readAsStringSync();
        for (final match in RegExp(r'\bIcons\.(\w+)').allMatches(code)) {
          if (!match[1]!.endsWith('_outlined')) {
            outside.add('$path: ${match[0]}');
          }
        }
        // `ClayIcon` يرسم أيقونة الشكل المختار؛ `Icon` وحدها تبقى خطية في الشكلين.
        if (RegExp(r'\bIcon\(').hasMatch(code)) outside.add('$path: Icon(');
      }
    }
    expect(outside, isEmpty);
  });
}
