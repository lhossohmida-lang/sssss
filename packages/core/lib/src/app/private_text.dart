import 'package:drift/drift.dart' show CouldNotRollBackException;

/// نص الخطأ للعرض أو للسجل **دون** بيانات الناس: لا رقم هاتف ولا كلمة سر ولا رمز دخول.
///
/// خطأ قاعدة البيانات يحمل القيم التي كانت تُكتب، وردّ الخادم قد يذكر قيمة الخانة المكررة: يبقى نوع الخطأ والجملة
/// ومكانها (وهي ما يلزم للتشخيص) وتُحذف القيم. يُستعمل حيثما يُحفظ خطأ غير متوقَّع أو يُطبع أو يظهر على الشاشة.
String withoutPrivateData(Object? error) {
  if (error is CouldNotRollBackException) {
    return '${withoutPrivateData(error.exception)}\n'
        '${withoutPrivateData(error.cause)}';
  }
  var text = '$error';
  for (final (pattern, replacement) in _rules) {
    text = text.replaceAll(pattern, replacement);
  }
  return text.replaceAllMapped(_named, (m) => '${m[1]}${m[2]}…');
}

/// ما سُمّي كلمة سر أو رمزاً: يبقى اسمه وتُحذف قيمته.
final RegExp _named = RegExp(
  r'''\b(\w*(?:token|api_?key|password|secret|authorization))(["']?\s*[:=]\s*["']?)[^\s"',&}]+''',
  caseSensitive: false,
);

final List<(RegExp, String)> _rules = [
  // القيم التي نُفّذت بها جملة SQL، إلى آخر الخطأ (قد تكون القيمة نفسها عدة أسطر). ما حُذف من قبل لا يُعاد، فيبقى
  // ما كُتب بعده (مكان الخطأ).
  (RegExp(r', parameters: (?!…)[\s\S]*'), ', parameters: …'),
  // Postgres: «Key (phone)=(…) already exists» و«Failing row contains (…)».
  (RegExp(r'\)=\([^)]*\)'), ')=(…)'),
  (RegExp(r'Failing row contains \([\s\S]*\)'), 'Failing row contains (…)'),
  // رموز الدخول ومفاتيح الخدمات بأشكالها المعروفة.
  (RegExp(r'\beyJ[\w-]+\.[\w-]+(?:\.[\w-]*)?'), '…'),
  (RegExp(r'\bBearer\s+[\w.~+/=-]+', caseSensitive: false), 'Bearer …'),
  (
    RegExp(r'\b(?:sk|sb_secret|sb_publishable|ya29|gh[pousr])[-_.][\w.-]+'),
    '…',
  ),
  // أرقام الهواتف الجزائرية، بمسافات أو دونها، محلية أو دولية.
  (
    RegExp(
      r'(?<![\w-])(?:(?:\+|00)?213[\s.]?0?|0)[2-7](?:[\s.]?\d){7,8}(?![\w-])',
    ),
    '…',
  ),
];
