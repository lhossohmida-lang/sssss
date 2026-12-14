import 'dart:math';

import 'package:school_core/school_core.dart';

/// روابط ثابتة يفتحها معالج تحويل التجربة (§6 من الخطة). لا يُحفظ فيها ولا معها أي سرّ.
abstract final class DeveloperLinks {
  /// مستودع المشروع على GitHub.
  static const String repo = 'lhossohmida-lang/sssss';

  static final Uri supabaseSignUp = Uri.parse(
    'https://supabase.com/dashboard/sign-up',
  );
  static final Uri supabaseNewProject = Uri.parse(
    'https://supabase.com/dashboard/new',
  );
  static final Uri supabaseTokens = Uri.parse(
    'https://supabase.com/dashboard/account/tokens',
  );

  static Uri supabaseApiKeys(String projectRef) => Uri.parse(
    'https://supabase.com/dashboard/project/$projectRef/settings/api-keys',
  );

  static final Uri newEnvironment = Uri.parse(
    'https://github.com/$repo/settings/environments/new',
  );
  static final Uri environments = Uri.parse(
    'https://github.com/$repo/settings/environments',
  );
  static final Uri preflight = Uri.parse(
    'https://github.com/$repo/actions/workflows/preflight.yml',
  );
  static final Uri deploy = Uri.parse(
    'https://github.com/$repo/actions/workflows/supabase-deploy.yml',
  );
  static final Uri latestRelease = Uri.parse(
    'https://github.com/$repo/releases/latest',
  );

  /// واتساب إلى رقم جزائري بصيغته المحلية، أو `null` لرقم غير صالح.
  static Uri? whatsapp(String? phone, String message) {
    if (phone == null || !PhoneNumbers.isValid(phone)) return null;
    final local = PhoneNumbers.normalize(phone);
    return Uri.https('wa.me', '/213${local.substring(1)}', {'text': message});
  }
}

/// «منذ…» لآخر ظهور: الآن، منذ 5 د، منذ 3 س، أمس، منذ 12 يوماً، أو «لم يُرَ بعد».
String lastSeenLabel(DateTime? at, DateTime now) {
  if (at == null) return tr('لم يُرَ بعد');
  final gap = now.difference(at);
  if (gap.inMinutes < 1) return tr('الآن');
  if (gap.inMinutes < 60) return tr('منذ {0} د', [gap.inMinutes]);
  if (gap.inHours < 24) return tr('منذ {0} س', [gap.inHours]);
  if (gap.inDays < 2) return tr('أمس');
  return tr('منذ {0} يوماً', [gap.inDays]);
}

/// اقتراح اسم مختصر لاتيني من اسم المدرسة (`^[a-z0-9-]{3,30}$`)، يتجنّب [taken].
String suggestSlug(String name, {Set<String> taken = const {}}) {
  const map = {
    'ا': 'a', 'أ': 'a', 'إ': 'i', 'آ': 'a', 'ب': 'b', 'ت': 't', 'ث': 'th', //
    'ج': 'j', 'ح': 'h', 'خ': 'kh', 'د': 'd', 'ذ': 'dh', 'ر': 'r', 'ز': 'z',
    'س': 's', 'ش': 'ch', 'ص': 's', 'ض': 'd', 'ط': 't', 'ظ': 'z', 'ع': 'a',
    'غ': 'gh', 'ف': 'f', 'ق': 'k', 'ك': 'k', 'ل': 'l', 'م': 'm', 'ن': 'n',
    'ه': 'h', 'ة': 'a', 'و': 'w', 'ي': 'i', 'ى': 'a', 'ئ': 'i', 'ؤ': 'o',
    'ء': '',
  };
  final out = StringBuffer();
  for (final char in name.toLowerCase().split('')) {
    if (RegExp('[a-z0-9]').hasMatch(char)) {
      out.write(char);
    } else if (map.containsKey(char)) {
      out.write(map[char]);
    } else {
      out.write('-');
    }
  }
  var slug = out
      .toString()
      .replaceAll(RegExp('-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  // «مدرسة» و«ال» في أول الاسم لا تفيد الاسم المختصر.
  slug = slug
      .replaceFirst(RegExp('^mdrsa-'), '')
      .replaceFirst(RegExp('^al'), '');
  slug = slug.replaceAll(RegExp(r'^-|-$'), '');
  if (slug.length > 30) {
    slug = slug.substring(0, 30).replaceAll(RegExp(r'-$'), '');
  }
  if (slug.length < 3) slug = 'school';
  var candidate = slug;
  for (var n = 2; taken.contains(candidate); n++) {
    final suffix = '-$n';
    final base = slug.length + suffix.length > 30
        ? slug.substring(0, 30 - suffix.length)
        : slug;
    candidate = '$base$suffix';
  }
  return candidate;
}

/// صيغة الاسم المختصر لمدرسة (اسم Environment في GitHub).
bool validSlug(String slug) => RegExp(r'^[a-z0-9-]{3,30}$').hasMatch(slug);

/// صيغة معرّف مشروع Supabase.
bool validProjectRef(String ref) => RegExp(r'^[a-z]{20}$').hasMatch(ref);

/// سبب رفض المفتاح الذي لُصق كمفتاح عام، أو `null` إن كان مفتاحاً عاماً.
String? publishableKeyProblem(String key) {
  final value = key.trim();
  if (value.startsWith('sb_secret_') ||
      value.startsWith('sbp_') ||
      value.contains('service_role')) {
    return tr(
      'هذا مفتاح سرّي! لا تلصقه هنا ولا في أي مكان. انسخ المفتاح العام الذي يبدأ بـ sb_publishable_',
    );
  }
  if (value.startsWith('eyJ')) {
    return tr(
      'هذا مفتاح قديم (JWT). انسخ المفتاح العام الذي يبدأ بـ sb_publishable_',
    );
  }
  if (!RegExp(r'^sb_publishable_[A-Za-z0-9_\-]{10,}$').hasMatch(value)) {
    return tr('المفتاح العام يبدأ بـ sb_publishable_');
  }
  return null;
}

/// كلمة سر عشوائية آمنة: [length] رمزاً من حروف وأرقام سهلة القراءة (لا 0/O ولا 1/l/I).
String generatePassword(int length, {Random? random}) {
  const chars = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789';
  final rng = random ?? Random.secure();
  return [for (var i = 0; i < length; i++) chars[rng.nextInt(chars.length)]]
      .join();
}
