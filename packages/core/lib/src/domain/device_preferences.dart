import 'package:uuid/uuid.dart';

import '../data/local/app_database.dart';
import '../i18n/app_language.dart';

/// تفضيلات هذا الجهاز لمدرسته: قيم نصية صغيرة في جدول `device_info` المحلي.
///
/// لا تُزامَن، فلا تصل بقية أجهزة المدرسة ولا تُقرأ من حسابات المعلمين والأولياء (جدول
/// `settings` مقروء للجميع)؛ وهي لمدرسة واحدة لأن لكل مدرسة قاعدة محلية مستقلة، وتبقى عند
/// استعادة نسخة احتياطية. لا تُحفظ فيها أسرار.
class DevicePreferences {
  DevicePreferences(this.db);

  final AppDatabase db;

  /// بريد حساب Google الذي يُسمح له بربط Drive على هذا الجهاز (صاحب المدرسة).
  static const String driveOwnerEmailKey = 'drive_owner_email';

  /// معرّف هذا الجهاز لهذه المدرسة (عشوائي، يُنشأ مرة ويبقى).
  static const String deviceIdKey = 'device_id';

  /// دورة المدرسة التي تنتمي إليها بيانات هذا الجهاز (انظر [SchoolEpochSource]). غيابها يعني
  /// الدورة الفارغة: مدرسة لم تُعَد قط.
  static const String schoolEpochKey = 'school_epoch';

  /// هل طُلبت من المستخدم صلاحية إرسال الرسائل على هذا الجهاز من قبل؟
  static const String smsPermissionAskedKey = 'sms_permission_asked';

  /// هل قرأ من على هذا الهاتف كيف تعمل رسائل SMS؟ لا يرسل قبلها.
  static const String smsExplainedKey = 'sms_explained';

  /// وقت آخر محاولة إرسال SMS من هذا الهاتف (ms). يُحفظ لئلا يضيع الفاصل بين رسالتين بإغلاق التطبيق.
  static const String smsLastSendKey = 'sms_last_send_at';

  /// آخر شريحة أرسل منها هذا الهاتف (رقمها عند أندرويد، ولا يتكرر لشريحتين)، ومتى بدأ الإرسال منها (ms).
  static const String smsSimKey = 'sms_sim';
  static const String smsSimSinceKey = 'sms_sim_since';

  /// رمز طلب «نسيت كلمة السر؟» في التجربة ([TrialRecoveryClient]): يبقى حتى تُحفظ الكلمة الجديدة، فيُغلق التطبيق ويُرجع
  /// إليه. لا ينفع وحده: يلزمه أن يوافق المطوّر، ومن هذا الجهاز.
  static const String trialRecoveryKey = 'trial_recovery';

  Future<String>? _deviceId;

  /// معرّف هذا الجهاز: يُنشأ عند أول طلب ويبقى، فيُعرف به الجهاز المعيَّن للإرسال.
  Future<String> deviceId() => _deviceId ??= _loadDeviceId();

  Future<String> _loadDeviceId() async {
    final saved = await read(deviceIdKey);
    if (saved != null) return saved;
    final created = const Uuid().v4();
    await write(deviceIdKey, created);
    return created;
  }

  /// القيمة المحفوظة، أو `null` إن لم تُحفظ.
  Future<String?> read(String key) async {
    final row = await (db.select(
      db.deviceInfo,
    )..where((d) => d.key.equals(key))).getSingleOrNull();
    return _clean(row?.value);
  }

  /// القيمة وتتحدث مع كل تغيير.
  Stream<String?> watch(String key) =>
      (db.select(db.deviceInfo)..where((d) => d.key.equals(key)))
          .watchSingleOrNull()
          .map((row) => _clean(row?.value));

  /// يحفظ [value]، ويحذف المفتاح إن كانت فارغة أو `null`.
  Future<void> write(String key, String? value) async {
    final text = _clean(value);
    if (text == null) {
      await (db.delete(db.deviceInfo)..where((d) => d.key.equals(key))).go();
      return;
    }
    await db
        .into(db.deviceInfo)
        .insertOnConflictUpdate(
          DeviceInfoCompanion.insert(key: key, value: text),
        );
  }

  /// بريد مالك Drive المحفوظ على هذا الجهاز.
  Future<String?> driveOwnerEmail() => read(driveOwnerEmailKey);

  /// يحفظ بريد مالك Drive بعد تنظيفه. يرمي [FormatException] برسالة عربية إن لم يكن بريداً
  /// صالحاً؛ والفارغ يمسح المحفوظ.
  Future<String?> saveDriveOwnerEmail(String? value) async {
    final email = GoogleAccountEmail.normalize(value);
    await write(driveOwnerEmailKey, email);
    return email;
  }
}

/// تنظيف بريد حساب Google والتحقق من شكله (يُقارَن بالأحرف الصغيرة).
abstract final class GoogleAccountEmail {
  static final RegExp _shape = RegExp(
    r'^[a-z0-9._%+\-]+@[a-z0-9\-]+(\.[a-z0-9\-]+)*\.[a-z]{2,}$',
  );

  /// البريد بأحرف صغيرة ودون مسافات، أو `null` إن كان فارغاً. يرمي [FormatException]
  /// إن كان غير فارغ وشكله غير صالح.
  static String? normalize(String? value) {
    final text = value?.trim().toLowerCase() ?? '';
    if (text.isEmpty) return null;
    if (text.length > 254 || !_shape.hasMatch(text)) {
      throw FormatException(
        tr('أدخل بريد حساب Google صالحاً، مثل name@gmail.com'),
      );
    }
    return text;
  }
}

String? _clean(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}
