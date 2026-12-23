import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// فاصل المسارات على هذا النظام؛ في المتصفح (نسخة الويب) لا `Platform` فيُستعمل `/`.
String get platformPathSeparator => kIsWeb ? '/' : Platform.pathSeparator;

/// اسم ملف آمن للكتابة على القرص من اسم جاء من شخص آخر (مرفق محادثة، ملف فوج): اسم واحد بلا مجلدات، ولا
/// رموز يرفضها النظام، ولا رموز اتجاه تُظهر امتداداً غير الحقيقي. الفارغ يصير [fallback].
String safeFileName(String name, {String fallback = 'file'}) {
  final last = name.split(RegExp(r'[\\/]')).last;
  var clean = last
      .replaceAll(
        RegExp('[\u0000-\u001f\u007f\u200e\u200f\u202a-\u202e\u2066-\u2069]'),
        '',
      )
      .replaceAll(RegExp(r'[:*?"<>|]'), '_')
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  const maxLength = 120;
  if (clean.length > maxLength) {
    final dot = clean.lastIndexOf('.');
    final extension = dot > 0 && clean.length - dot <= 12
        ? clean.substring(dot)
        : '';
    clean = clean.substring(0, maxLength - extension.length) + extension;
  }
  if (clean.isEmpty) return fallback;
  // أسماء محجوزة في Windows مهما كان امتدادها.
  final reserved = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$',
    caseSensitive: false,
  );
  return reserved.hasMatch(clean) ? '_$clean' : clean;
}
