// استعلام قراءة على اتصال ثانٍ بملف القاعدة، يُقطع حين تنتهي مهلته: لا يمر بخيط قاعدة التطبيق، فلا
// يؤخر كتابة ولا شاشة مهما ثقل. في المتصفح لا ملف، فلا يُستدعى هناك.
export 'read_only_query_exception.dart';
export 'read_only_query_web.dart'
    if (dart.library.ffi) 'read_only_query_native.dart';
