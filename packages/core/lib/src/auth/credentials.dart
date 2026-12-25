import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../domain/person_names.dart';
import '../domain/phone.dart';
import '../i18n/app_language.dart';

/// بريد دخول وكلمة سر مولَّدان لحساب جديد.
class GeneratedCredentials {
  const GeneratedCredentials({required this.email, required this.password});

  final String email;
  final String password;

  @override
  bool operator ==(Object other) =>
      other is GeneratedCredentials &&
      other.email == email &&
      other.password == password;

  @override
  int get hashCode => Object.hash(email, password);

  @override
  String toString() => 'GeneratedCredentials($email)';
}

/// بيانات الدخول: توليدها عند إنشاء الحساب، والتحقق منها عند الدخول.
///
/// كل الحسابات تُنشأ من تطبيق الإدارة (إجابة ب1): الدخول بالاسم وكلمة السر (R28)، فيُبنى بريد
/// داخلي من الاسم الموحَّد، وكلمة السر ثمانية رموز عشوائية تُرسل في رسالة قصيرة. صاحب المدرسة
/// وحده يبقى على رقم الهاتف، والهاتف لغيره للرسائل فقط (R29). كلمة السر لا تحدد الحساب (R31).
abstract final class LoginCredentials {
  /// نطاق البريد المولَّد؛ لا يُرسل إليه بريد فعلاً، فهو اسم دخول فقط.
  static const String emailDomain = 'school.local';

  /// نطاق بريد الدخول المبني من الاسم.
  static const String nameDomain = 'name.school.local';

  /// نطاق يُنقل إليه حساب محذوف دخوله بالاسم، فيُتاح اسمه من جديد.
  static const String disabledDomain = 'disabled.school.local';

  /// بريد الدخول المبني على الاسم: بصمة الاسم الموحَّد (أ إ آ ا، ة ه، ى ي، والمسافات)، فلا يظهر
  /// الاسم في العنوان ويدخل من كتبه بأي من هذه الصيغ.
  static String emailForName(String name) {
    final folded = PersonNames.fold(name);
    if (folded.isEmpty) throw FormatException('اسم فارغ', name);
    final digest = sha256.convert(utf8.encode(folded)).toString();
    return 'n-${digest.substring(0, 32)}@$nameDomain';
  }

  /// هل بريد الدخول مبني من الاسم؟
  static bool isNameEmail(String email) =>
      normalizeEmail(email).endsWith('@$nameDomain');

  /// هل ما كُتب رقم (هاتف) لا اسم؟
  static bool _numeric(String text) =>
      RegExp(r'^[+()\-\s0-9\u0660-\u0669\u06F0-\u06F9]+$').hasMatch(text);

  /// طول كلمة السر المولَّدة.
  static const int generatedPasswordLength = 8;

  /// أقصر كلمة سر يقبلها النظام (ومثلها الحد الأدنى على الخادم).
  static const int minPasswordLength = 8;

  /// حروف وأرقام دون الملتبسة (0 و O، 1 و I و L)، فتُقرأ في الرسالة بلا خطأ.
  static const String passwordAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static final RegExp _email = RegExp(
    r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$',
  );

  /// يوحّد صيغة البريد قبل مقارنته أو إرساله إلى الخادم.
  static String normalizeEmail(String email) => email.trim().toLowerCase();

  /// هل البريد مكتوب بصيغة صالحة؟
  static bool isValidEmail(String email) =>
      _email.hasMatch(normalizeEmail(email));

  /// بريد الدخول المبني على رقم الهاتف، مثل `0550123456@school.local`.
  ///
  /// يرمي [FormatException] إن لم يكن الرقم هاتفاً جزائرياً صالحاً.
  static String emailForPhone(String phone) {
    final local = PhoneNumbers.normalize(phone);
    if (!PhoneNumbers.isValid(local)) {
      throw FormatException('رقم هاتف غير صالح', phone);
    }
    return '$local@$emailDomain';
  }

  /// يحوّل ما كتبه المستخدم في خانة الدخول إلى بريد الدخول الفعلي.
  ///
  /// البريد الكامل الصالح يُعاد موحَّداً، ورقم الهاتف الجزائري الصالح (صاحب المدرسة، أو حساب لم
  /// يُحوَّل بعد) يصير بريده، وغير الأرقام اسم يصير بريده المبني منه. رقم ناقص أو فارغ: `null`.
  static String? emailFromIdentifier(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    if (text.contains('@')) {
      final email = normalizeEmail(text);
      return isValidEmail(email) ? email : null;
    }
    if (PhoneNumbers.isValid(text)) return emailForPhone(text);
    if (_numeric(text) || PersonNames.fold(text).isEmpty) return null;
    return emailForName(text);
  }

  /// رقم الهاتف الذي بُني منه بريد الدخول المولَّد، أو `null` إن كان البريد
  /// عادياً (مثل بريد صاحب مدرسة في الوضع المحلي).
  static String? phoneOfEmail(String email) {
    final address = normalizeEmail(email);
    const suffix = '@$emailDomain';
    if (!address.endsWith(suffix)) return null;
    final local = address.substring(0, address.length - suffix.length);
    return PhoneNumbers.isValid(local) ? PhoneNumbers.normalize(local) : null;
  }

  /// ما يُعرض لصاحب الحساب كاسم دخول: اسمه [name] إن كان دخوله بالاسم، أو رقم هاتفه إن كان
  /// بريده مولَّداً منه، وإلا البريد نفسه.
  static String displayLogin(String email, {String name = ''}) {
    if (isNameEmail(email) && name.trim().isNotEmpty) return name.trim();
    return phoneOfEmail(email) ?? email;
  }

  /// سبب رفض خانة الدخول (اسم، أو رقم صاحب المدرسة) بالعربية، أو `null` إن كانت مقبولة.
  static String? identifierProblem(String input) {
    final text = input.trim();
    if (text.isEmpty) return tr('أدخل الاسم');
    if (emailFromIdentifier(text) != null) return null;
    return _numeric(text)
        ? tr('رقم الهاتف غير صحيح: يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام')
        : tr('اكتب اسمك كما سُجّل في المدرسة');
  }

  /// كلمة سر عشوائية من [generatedPasswordLength] رمزاً.
  static String generatePassword({Random? random}) {
    final source = random ?? Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < generatedPasswordLength; i++) {
      buffer.write(passwordAlphabet[source.nextInt(passwordAlphabet.length)]);
    }
    return buffer.toString();
  }

  /// بيانات دخول كاملة لصاحب الاسم [name].
  static GeneratedCredentials generateFor(String name, {Random? random}) =>
      GeneratedCredentials(
        email: emailForName(name),
        password: generatePassword(random: random),
      );

  /// سبب رفض كلمة السر بالعربية، أو `null` إن كانت مقبولة.
  static String? passwordProblem(String password) {
    if (password.isEmpty) return tr('أدخل كلمة السر');
    if (password.trim().length != password.length) {
      return tr('كلمة السر لا تبدأ ولا تنتهي بمسافة');
    }
    if (password.length < minPasswordLength) {
      return tr('كلمة السر {0} رموز على الأقل', [minPasswordLength]);
    }
    if (_guessable(password)) {
      return tr(
        'كلمة السر سهلة التخمين، اختر غيرها (لا رقم هاتف ولا أرقاماً متتابعة)',
      );
    }
    return null;
  }

  /// أول ما يجرّبه من يخمّن: رقم هاتف، رمز مكرر، تتابع، أو كلمة شائعة وحدها أو تليها أرقام.
  static bool _guessable(String password) {
    final text = password.toLowerCase();
    if (RegExp(r'^(\+?213|0)[567]\d{8}$').hasMatch(text)) return true;
    if (text.split('').toSet().length < 3) return true;
    const runs = [
      '01234567890123456789',
      '98765432109876543210',
      'azertyuiop',
      'qwertyuiop',
      'abcdefghijklmnopqrstuvwxyz',
    ];
    if (runs.any((run) => run.contains(text))) return true;
    return RegExp(
      r'^(password|motdepasse|azerty(uiop)?|qwerty(uiop)?|admin|school|ecole|algerie|algeria|bonjour)\d*$',
    ).hasMatch(text);
  }

  /// سبب رفض البريد بالعربية، أو `null` إن كان مقبولاً.
  static String? emailProblem(String email) {
    if (normalizeEmail(email).isEmpty) return tr('أدخل البريد');
    if (!isValidEmail(email)) return tr('البريد غير مكتوب بصيغة صحيحة');
    return null;
  }
}
