import 'dart:typed_data';

/// يتحقق أن محتوى الملف من نوع امتداده: الاسم وحده لا يكفي (برنامج سُمّي `درس.pdf`).
///
/// يُقرأ أول الملف فقط: بصمات PDF وPNG وJPEG وWebP المعروفة، وهي كل ما يقبله التطبيق مرفقاً.
abstract final class FileSignature {
  /// رسالة الرفض.
  static const String mismatch = 'محتوى الملف ليس PDF ولا صورة صالحة';

  /// قارئات PDF تقبل بضعة بايتات قبل الترويسة، وبعض البرامج تكتبها.
  static const int _pdfSearch = 1024;

  /// هل يبدأ [bytes] ببصمة ملف امتداده [extension] (بلا نقطة)؟ امتداد غير مقبول: `false`.
  ///
  /// الصور تُقبل بأي امتداد من امتدادات الصور: الهاتف يسمّي أحياناً صورة PNG باسم jpg، وتُعرض صحيحة.
  static bool matches(String extension, Uint8List bytes) =>
      switch (extension.toLowerCase()) {
        'pdf' => _isPdf(bytes),
        'png' || 'jpg' || 'jpeg' || 'webp' => _isImage(bytes),
        _ => false,
      };

  static bool _isPdf(Uint8List bytes) {
    const header = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-
    final last = bytes.length - header.length;
    for (var at = 0; at <= last && at < _pdfSearch; at++) {
      if (_has(bytes, at, header)) return true;
    }
    return false;
  }

  static bool _isImage(Uint8List bytes) =>
      _has(bytes, 0, const [0xFF, 0xD8, 0xFF]) ||
      _has(bytes, 0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) ||
      (_has(bytes, 0, const [0x52, 0x49, 0x46, 0x46]) && // RIFF....WEBP
          _has(bytes, 8, const [0x57, 0x45, 0x42, 0x50]));

  static bool _has(Uint8List bytes, int at, List<int> expected) {
    if (bytes.length < at + expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (bytes[at + i] != expected[i]) return false;
    }
    return true;
  }
}
