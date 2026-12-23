import '../../domain/setting_keys.dart';

/// الجداول المحلية فقط التي لا تُرسل إلى الخادم.
const Set<String> localOnlyTables = {
  'outbox',
  'sync_state',
  'upload_queue',
  'device_session',
  'local_credentials',
  'device_info',
  'pending_accounts',
  'undo_entries',
};

/// أعمدة تخص الجهاز الذي كتبها: مسار الملف على قرصه، ومعه عمود رابط الملف نفسه على الخادم.
///
/// لا تُرسل إلى الخادم، ولا يُؤخذ مسار جاء منه: لا يفتح التطبيق على هذا الجهاز ولا يحذف إلا ملفاً كتبه هو.
const Map<String, String> deviceFileColumns = {
  'photo_local_path': 'photo_url',
  'invoice_photo_local_path': 'invoice_photo_url',
  'attachment_local_path': 'attachment_url',
  'local_path': 'file_url',
};

/// مثل [deviceFileColumns] لما يُحفظ في الإعدادات: مفتاح المسار على الجهاز، ومعه مفتاح رابط الملف.
const Map<String, String> deviceFileSettings = {
  SettingKeys.schoolLogoLocal: SettingKeys.schoolLogo,
};
