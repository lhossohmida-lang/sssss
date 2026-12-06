import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// صندوق صغير يحفظ خريطة JSON واحدة على الجهاز (ملف في التطبيقات، وتفضيلات المتصفح في الويب).
///
/// يحفظ ما لا يخصّ مدرسة بعينها ولا يُمسح مع ربطها: بدء التجربة وآخر ترخيص قرأه الجهاز.
abstract interface class JsonBox {
  /// المحفوظ، أو `null` إن لم يُحفظ شيء أو كان تالفاً.
  Future<Map<String, Object?>?> read();

  Future<void> write(Map<String, Object?> json);
}

/// في الذاكرة (الاختبارات).
class MemoryJsonBox implements JsonBox {
  MemoryJsonBox([Map<String, Object?>? initial]) : value = initial;

  Map<String, Object?>? value;

  @override
  Future<Map<String, Object?>?> read() async => value;

  @override
  Future<void> write(Map<String, Object?> json) async => value = json;
}

/// في تفضيلات المتصفح (نسخة الويب).
class PreferencesJsonBox implements JsonBox {
  PreferencesJsonBox(this.preferences, this.key);

  final SharedPreferences preferences;
  final String key;

  @override
  Future<Map<String, Object?>?> read() async {
    final raw = preferences.getString(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> json) =>
      preferences.setString(key, jsonEncode(json));
}

/// في ملف JSON صغير بجانب قاعدة التطبيق.
class FileJsonBox implements JsonBox {
  FileJsonBox(this.file);

  final File file;

  @override
  Future<Map<String, Object?>?> read() async {
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> json) async {
    await file.parent.create(recursive: true);
    // ملف مؤقت ثم إعادة تسمية: انقطاع التيار لا يترك ملفاً نصف مكتوب.
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);
  }
}
