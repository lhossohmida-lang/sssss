import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart' show tr;

/// ملف اختاره المستخدم: اسمه وبياناته.
class PickedFile {
  const PickedFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// مصدر الملفات: يفتح منتقي ملفات المنصة ويعيد الملف المختار، أو `null` عند
/// الإلغاء. التطبيق الحقيقي منتقي النظام (Android وWindows)، وتُستبدل في
/// الاختبارات بنسخة وهمية.
abstract interface class FileSource {
  /// يختار ملفاً من [extensions] (بلا نقطة). يرمي [FileSystemException] إن
  /// تعذّرت قراءة الملف.
  Future<PickedFile?> pick(
    BuildContext context, {
    required List<String> extensions,
  });
}

/// منتقي ملفات النظام. الحجم المقبول يُفحص في خدمة الملفات (لا هنا) فيظهر خطؤه
/// على الحقل نفسه؛ وهنا يُرفض قبل القراءة ما تجاوز [maxBytes] فلا يملأ ذاكرة الجهاز.
class PlatformFileSource implements FileSource {
  const PlatformFileSource();

  /// أكبر ملف يُقرأ كاملاً في الذاكرة (المقبول في التطبيق كله 10 ميغابايت).
  static const int maxBytes = 64 * 1024 * 1024;

  @override
  Future<PickedFile?> pick(
    BuildContext context, {
    required List<String> extensions,
  }) async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (files.isEmpty) return null;
    final file = files.first;
    if (await file.length() > maxBytes) {
      throw FileSystemException(tr('الملف كبير جداً'), file.name);
    }
    final bytes = await file.readAsBytes();
    return PickedFile(name: file.name, bytes: bytes);
  }
}

final Provider<FileSource> fileSourceProvider = Provider<FileSource>(
  (ref) => const PlatformFileSource(),
);

/// مصدر المجلدات: يفتح منتقي المجلدات ويعيد مساره، أو `null` عند الإلغاء. يُستبدل في الاختبارات.
abstract interface class DirectorySource {
  Future<String?> pick(BuildContext context, {required String title});
}

/// منتقي مجلدات النظام (ويندوز وأندرويد).
class PlatformDirectorySource implements DirectorySource {
  const PlatformDirectorySource();

  @override
  Future<String?> pick(BuildContext context, {required String title}) =>
      FilePicker.getDirectoryPath(dialogTitle: title);
}

final Provider<DirectorySource> directorySourceProvider =
    Provider<DirectorySource>((ref) => const PlatformDirectorySource());
