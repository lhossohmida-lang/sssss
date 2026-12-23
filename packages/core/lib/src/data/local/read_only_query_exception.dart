/// استعلام رفضته القاعدة أو تعذّر فتحها للقراءة؛ [message] كما قالته SQLite.
class ReadOnlyQueryException implements Exception {
  const ReadOnlyQueryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// رسالة انتهاء المهلة: يقرؤها المساعد فيضيّق استعلامه.
String readOnlyQueryTimeoutMessage(Duration timeout) =>
    'استغرق الاستعلام أكثر من ${timeout.inSeconds} ثوانٍ: ضيّقه بشروط أو بتجميع';
