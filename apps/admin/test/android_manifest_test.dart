import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// إعداد أندرويد للتطبيقات الثلاثة. لا بناء Android هنا، فالفحص على الملفات نفسها: ما يُصدَّر لتطبيقات
/// أخرى، وما يخرج من الهاتف في النسخ الاحتياطي، والأذونات.
void main() {
  /// أذونات كل تطبيق: إذن جديد يحتاج سبباً مكتوباً هنا.
  const common = {
    'INTERNET',
    // التحديث الذاتي.
    'REQUEST_INSTALL_PACKAGES',
    // الإملاء على المساعد ورسائل المحادثة.
    'RECORD_AUDIO',
    // مسح QR وتصوير الصور.
    'CAMERA',
    'POST_NOTIFICATIONS',
  };
  const permissions = {
    'admin': {
      ...common,
      // إرسال رسائل المدرسة من شريحة الهاتف، والخدمة التي ترسلها.
      'SEND_SMS',
      'READ_PHONE_STATE',
      'WAKE_LOCK',
      'FOREGROUND_SERVICE',
      'FOREGROUND_SERVICE_SPECIAL_USE',
    },
    'teacher': common,
    'student': common,
  };

  String read(String app, String path) =>
      File('../$app/android/app/src/main/$path')
          .readAsStringSync()
          .replaceAll(RegExp('<!--.*?-->', dotAll: true), '');

  /// وسوم [name] كاملة بخصائصها.
  Iterable<String> tags(String xml, String name) =>
      RegExp('<$name\\b[^>]*>').allMatches(xml).map((match) => match.group(0)!);

  String? attribute(String tag, String name) =>
      RegExp('$name\\s*=\\s*"([^"]*)"').firstMatch(tag)?.group(1);

  for (final app in permissions.keys) {
    group('تطبيق $app', () {
      late final manifest = read(app, 'AndroidManifest.xml');
      late final application = tags(manifest, 'application').single;

      test('لا شيء منه في النسخ الاحتياطي للهاتف ولا في النقل إلى غيره', () {
        expect(attribute(application, 'android:allowBackup'), 'false');
        expect(
          attribute(application, 'android:dataExtractionRules'),
          '@xml/data_extraction_rules',
        );
        final rules = read(app, 'res/xml/data_extraction_rules.xml');
        expect(rules, isNot(contains('<include')));
        for (final section in ['cloud-backup', 'device-transfer']) {
          final body = RegExp(
            '<$section>(.*?)</$section>',
            dotAll: true,
          ).firstMatch(rules)!.group(1)!;
          expect(
            {
              for (final tag in tags(body, 'exclude'))
                attribute(tag, 'domain'): attribute(tag, 'path'),
            },
            {
              for (final domain in [
                'root',
                'file',
                'database',
                'sharedpref',
                'external',
              ])
                domain: '.',
            },
            reason: section,
          );
        }
      });

      test('لا يُفتح لتطبيقات أخرى إلا شاشته الرئيسية', () {
        final exported = [
          for (final kind in ['activity', 'service', 'receiver', 'provider'])
            for (final tag in tags(manifest, kind))
              if (attribute(tag, 'android:exported') != 'false')
                attribute(tag, 'android:name'),
        ];
        expect(exported, ['.MainActivity']);
        // ولا روابط تفتحه من متصفح أو تطبيق آخر: فلتر واحد للأيقونة.
        final filters = RegExp(
          '<intent-filter.*?</intent-filter>',
          dotAll: true,
        ).allMatches(manifest).map((m) => m.group(0)!).toList();
        expect(filters, hasLength(1));
        expect(filters.single, contains('android.intent.action.MAIN'));
        expect(filters.single, isNot(contains('<data')));
      });

      test('لا اتصال غير مشفّر ولا وضع تصحيح في النسخة المنشورة', () {
        expect(
          attribute(application, 'android:usesCleartextTraffic'),
          isNot('true'),
        );
        expect(attribute(application, 'android:networkSecurityConfig'), isNull);
        expect(attribute(application, 'android:debuggable'), isNull);
      });

      test('الأذونات هي المعروفة وحدها', () {
        expect({
          for (final tag in tags(manifest, 'uses-permission'))
            attribute(
              tag,
              'android:name',
            )!.replaceFirst('android.permission.', ''),
        }, permissions[app]);
      });
    });
  }
}
