import 'dart:io';

/// على الهاتف والحاسوب وحدهما؛ قاعدة المتصفح ليست ملفاً يُفتح باتصال ثانٍ.
Future<List<Map<String, Object?>>> runReadOnlyQuery(
  File database,
  String sql, {
  required int maxRows,
  Duration timeout = const Duration(seconds: 10),
}) => throw UnsupportedError('ملف القاعدة لا يوجد في المتصفح');
