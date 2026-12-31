import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'admin_tabs.dart';
import 'developer/developer_screen.dart';
import 'screens/drive_screen.dart';
import 'screens/events/event_expiry_lifecycle.dart';
import 'screens/global_scan_host.dart';
import 'screens/late_students_window.dart';
import 'screens/sms_auto_sender.dart';
import 'trial_device.dart';

/// فوق كل الشاشات: نافذة التلاميذ المتأخرين، ثم قارئ الباركود (USB أو Bluetooth) وبطاقة المسح، ثم شرح رسائل SMS
/// لمن صار هاتفه هو المرسل.
const Widget adminOverlay = Stack(
  fit: StackFit.expand,
  children: [LateStudentsWindow(), GlobalScanHost(), SmsExplainWindow()],
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // ضغطة مطوّلة على اسم التطبيق في شاشة الدخول تفتح واجهة المطوّر (بكلمة سره).
  AuthScaffold.developerEntry = openDeveloperScreen;
  runApp(
    SchoolBootstrap(
      app: AppIdentity.admin,
      // «تجريب البرنامج» مرة واحدة لكل جهاز ولو أعيد تثبيت التطبيق.
      // بصمات العتاد تبقى بعد الفورمات حيث أمكن (Widevine في Android، اللوحة الأم والقرص في Windows، Keychain في iPhone).
      deviceIdentity: trialDeviceIdentity,
      deviceHash: trialDeviceFingerprint,
      tabs: adminTabs,
      pages: adminPages,
      // مسح الكاميرا على Android وiPhone؛ وقارئ الباركود في كل الشاشات (R15).
      cameraFactory: cameraScanningSupported ? MobileScannerSource.new : null,
      appOverlay: adminOverlay,
      // النسخ الاحتياطي لـDrive، وإرسال الرسائل القصيرة تلقائياً من هاتف Android، وكنس مهل الفعاليات.
      wrapApp: (app) => DriveBackupLifecycle(
        child: SmsAutoSenderLifecycle(
          child: EventExpirySweeperLifecycle(child: app),
        ),
      ),
      // «إعادة تعيين بيانات الجهاز» تمسح أيضاً رموز Drive المحفوظة في التخزين الآمن.
      wipeData: (app) async {
        try {
          await const FlutterSecureStorage().deleteAll();
        } on Object {
          // لا يمنع مسح بقية البيانات.
        }
        await SchoolBootstrap.defaultWipe(app);
      },
    ),
  );
}
