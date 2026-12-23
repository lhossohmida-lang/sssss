import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

UpdateRelease release(String tag, {int size = 95 * 1024 * 1024}) =>
    UpdateRelease(
      version: ReleaseVersion.tryParse(tag)!,
      assetName: 'school-admin.apk',
      url: Uri.parse(
        'https://github.com/o/r/releases/download/$tag/school-admin.apk',
      ),
      size: size,
      sha256: 'a' * 64,
    );

class _Source implements UpdateSource {
  UpdateRelease? result;

  @override
  Future<UpdateRelease?> latest() async => result;
}

class _Downloader extends UpdateDownloader {
  _Downloader(Directory directory) : super(directory: directory);

  final List<String> downloads = [];

  @override
  Future<File?> existing(UpdateRelease release) async => null;

  @override
  Future<bool> verify(UpdateRelease release, File file) async => true;

  @override
  Future<File> download(
    UpdateRelease release, {
    void Function(int received, int total)? onProgress,
  }) async {
    downloads.add(release.tag);
    return fileFor(release);
  }
}

class _Installer implements UpdateInstaller {
  final List<String> installed = [];

  /// يُبقي التثبيت «جارياً» حتى يُكمَل لاختبار الحالة المتوسطة.
  Completer<void>? gate;

  @override
  File? logFor(UpdateRelease release) => null;

  @override
  Future<void> install(
    File file,
    UpdateRelease release, {
    bool visible = false,
  }) async {
    installed.add(release.tag);
    await gate?.future;
  }
}

void main() {
  group('updateAssetName', () {
    test('Android apps look for their own APK', () {
      for (final app in AppIdentity.values) {
        expect(
          updateAssetName(app, platform: TargetPlatform.android),
          'school-${app.name}.apk',
        );
      }
    });

    test(
      'only the admin app updates itself on Windows, through the installer',
      () {
        expect(
          updateAssetName(AppIdentity.admin, platform: TargetPlatform.windows),
          'school-admin-setup.exe',
        );
        expect(
          updateAssetName(
            AppIdentity.teacher,
            platform: TargetPlatform.windows,
          ),
          isNull,
        );
        expect(
          updateAssetName(
            AppIdentity.student,
            platform: TargetPlatform.windows,
          ),
          isNull,
        );
      },
    );

    test(
      'iPhone apps look for their own IPA (announced, installed from a PC)',
      () {
        for (final app in AppIdentity.values) {
          expect(
            updateAssetName(app, platform: TargetPlatform.iOS),
            'school-${app.name}.ipa',
          );
        }
      },
    );

    test('other systems have no in-app update', () {
      for (final platform in [TargetPlatform.linux, TargetPlatform.macOS]) {
        expect(updateAssetName(AppIdentity.admin, platform: platform), isNull);
      }
    });
  });

  group('windowsSetupArguments', () {
    test(
      'a silent update writes over the folder of the copy that is running',
      () {
        final args = windowsSetupArguments(
          installDir: r'C:\Users\me\Desktop\School Admin',
          allUsers: false,
          log: r'C:\Users\me\AppData\Roaming\dz.school\admin\updates\install-preview-36.log',
        );
        expect(
          args,
          containsAll(<String>[
            '/VERYSILENT',
            '/SUPPRESSMSGBOXES',
            '/CURRENTUSER',
            '/relaunch=1',
            '/CLOSEAPPLICATIONS',
          ]),
        );
        expect(args, contains(r'/DIR=C:\Users\me\Desktop\School Admin'));
        expect(args.where((a) => a.startsWith('/LOG=')), hasLength(1));
        expect(args, isNot(contains('/ALLUSERS')));
      },
    );

    test('a copy in Program Files is updated for all users', () {
      final args = windowsSetupArguments(
        installDir: r'C:\Program Files\School Admin',
        allUsers: true,
      );
      expect(args, contains('/ALLUSERS'));
      expect(args, isNot(contains('/CURRENTUSER')));
      expect(args.any((a) => a.startsWith('/LOG=')), isFalse);
    });

    test('after an update that did not apply the installer is shown with its messages', () {
      final args = windowsSetupArguments(
        installDir: r'C:\School Admin',
        allUsers: false,
        visible: true,
      );
      expect(args, contains('/SILENT'));
      expect(args, isNot(contains('/VERYSILENT')));
      expect(args, isNot(contains('/SUPPRESSMSGBOXES')));
    });
  });

  group('UpdateBanner and UpdateSection', () {
    late Directory dir;
    late _Source source;
    late _Downloader downloader;
    late _Installer installer;
    var unmetered = true;
    late UpdateController controller;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('uiupd');
      source = _Source();
      downloader = _Downloader(dir);
      installer = _Installer();
      unmetered = true;
      controller = UpdateController(
        currentTag: 'preview-7',
        source: source,
        downloader: downloader,
        installer: installer,
        canDownloadAutomatically: () async => unmetered,
      );
    });

    tearDown(() {
      controller.dispose();
      dir.deleteSync(recursive: true);
    });

    Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
      ProviderScope(
        // بلا متحكم افتراضي (لا إعداد بناء في الاختبارات)؛ ما يحتاجه الاختبار يمرَّر صراحةً.
        overrides: [updateControllerProvider.overrideWithValue(null)],
        child: MaterialApp(
          theme: ClayThemeData.light(AppIdentity.admin),
          locale: AppIdentity.locale,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        ),
      ),
    );

    testWidgets(
      'an update that did not apply explains itself and offers a visible reinstall',
      (tester) async {
        controller.state.value = UpdateNotApplied(
          'preview-8',
          log: File('${dir.path}/install-preview-8.log'),
        );
        await pump(tester, UpdateBanner(controller: controller));
        expect(find.text('لم تُثبَّت النسخة preview-8'), findsOneWidget);
        expect(
          find.textContaining('ما زالت النسخة preview-7 تعمل'),
          findsOneWidget,
        );
        expect(find.textContaining('install-preview-8.log'), findsOneWidget);
        expect(find.text('تثبيت من جديد'), findsOneWidget);
        await tester.tap(find.text('إخفاء'));
        await tester.pump();
        expect(controller.state.value, isA<UpdateIdle>());
      },
    );

    testWidgets(
      'nothing shows without a controller or while idle or up to date',
      (tester) async {
        await pump(tester, const UpdateBanner());
        expect(find.byType(Card), findsNothing);
        expect(find.text('تثبيت الآن'), findsNothing);

        await pump(tester, UpdateBanner(controller: controller));
        expect(find.text('تثبيت الآن'), findsNothing);
        await controller.checkNow(manual: true);
        await tester.pump();
        expect(controller.state.value, isA<UpdateUpToDate>());
        expect(find.textContaining('نسخة جديدة'), findsNothing);
      },
    );

    testWidgets(
      'a downloaded release is offered for installation and hands the file over on tap',
      (tester) async {
        source.result = release('preview-8');
        await pump(tester, UpdateBanner(controller: controller));
        await tester.runAsync(controller.checkNow);
        await tester.pump();

        expect(
          find.text('نسخة جديدة (preview-8) جاهزة للتثبيت'),
          findsOneWidget,
        );
        expect(find.text('تثبيت الآن'), findsOneWidget);
        expect(downloader.downloads, ['preview-8']);

        installer.gate = Completer<void>();
        await tester.tap(find.text('تثبيت الآن'));
        await tester.pump();
        expect(installer.installed, ['preview-8']);
        expect(find.text('جارٍ بدء التثبيت…'), findsOneWidget);
        // نافذة النظام أُغلقت دون تثبيت: يعود الزر.
        installer.gate!.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(find.text('تثبيت الآن'), findsOneWidget);
      },
    );

    testWidgets(
      'progress is shown as a bar and a percentage while downloading',
      (tester) async {
        await pump(tester, UpdateBanner(controller: controller));
        controller.state.value = UpdateDownloading(
          release('preview-8', size: 1000),
          420,
        );
        await tester.pump();
        expect(
          find.text('جارٍ تنزيل النسخة الجديدة preview-8'),
          findsOneWidget,
        );
        expect(find.textContaining('42٪'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator),
              )
              .value,
          closeTo(0.42, 1e-9),
        );
      },
    );

    testWidgets('on a metered network the user decides: download or later', (
      tester,
    ) async {
      unmetered = false;
      source.result = release('preview-8');
      await pump(tester, UpdateBanner(controller: controller));
      await tester.runAsync(controller.checkNow);
      await tester.pump();

      expect(find.text('نسخة جديدة (preview-8) متاحة'), findsOneWidget);
      expect(find.textContaining('95 ميغابايت'), findsOneWidget);
      expect(downloader.downloads, isEmpty);

      await tester.tap(find.text('لاحقاً'));
      await tester.pump();
      expect(find.textContaining('متاحة'), findsNothing);

      controller.state.value = UpdateAvailable(release('preview-8'));
      await tester.pump();
      await tester.tap(find.text('تنزيل'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(downloader.downloads, ['preview-8']);
      expect(find.text('تثبيت الآن'), findsOneWidget);
    });

    testWidgets('a failed download shows the reason with retry and hide', (
      tester,
    ) async {
      await pump(tester, UpdateBanner(controller: controller));
      controller.state.value = UpdateFailed(
        'انقطع تنزيل التحديث',
        release: release('preview-8'),
      );
      await tester.pump();
      expect(find.text('انقطع تنزيل التحديث'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);

      await tester.tap(find.text('إخفاء'));
      await tester.pump();
      expect(find.text('انقطع تنزيل التحديث'), findsNothing);
    });

    testWidgets(
      'a failure without a release (a manual check) is not a banner',
      (tester) async {
        await pump(tester, UpdateBanner(controller: controller));
        controller.state.value = const UpdateFailed(
          'تعذّر الاتصال بخادم التحديثات',
        );
        await tester.pump();
        expect(find.text('تعذّر الاتصال بخادم التحديثات'), findsNothing);
      },
    );

    testWidgets(
      'with a hide callback the ready card offers later as well as install',
      (tester) async {
        var hidden = 0;
        source.result = release('preview-8');
        await pump(
          tester,
          UpdateBanner(controller: controller, onHide: () => hidden++),
        );
        await tester.runAsync(controller.checkNow);
        await tester.pump();
        expect(find.text('تثبيت الآن'), findsOneWidget);
        await tester.tap(find.text('لاحقاً'));
        expect(hidden, 1);
        // الإخفاء للبطاقة وحدها: النسخة تبقى جاهزة.
        expect(controller.state.value, isA<UpdateReady>());
      },
    );

    testWidgets(
      'on iPhone a new release is announced with the steps and nothing is downloaded',
      (tester) async {
        final ios = UpdateController(
          currentTag: 'preview-7',
          source: source,
          downloader: downloader,
          installer: installer,
          canDownload: false,
        );
        addTearDown(ios.dispose);
        source.result = release('preview-8');
        await pump(
          tester,
          UpdateBanner(
            controller: ios,
            platform: TargetPlatform.iOS,
            onHide: () {},
          ),
        );
        await tester.runAsync(() => ios.checkNow(manual: true));
        await tester.pump();
        expect(find.text('نسخة جديدة (preview-8) متاحة'), findsOneWidget);
        expect(find.textContaining('Sideloadly'), findsOneWidget);
        expect(find.text('خطوات التحديث'), findsOneWidget);
        expect(find.text('لاحقاً'), findsOneWidget);
        expect(find.text('تنزيل'), findsNothing);
        expect(downloader.downloads, isEmpty);
        await ios.downloadNow();
        expect(downloader.downloads, isEmpty);
      },
    );

    testWidgets(
      'the overlay card sits above every page, hides on later and comes back when the app is reopened',
      (tester) async {
        source.result = release('preview-8');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [updateControllerProvider.overrideWithValue(controller)],
            child: const ClayApp(
              app: AppIdentity.admin,
              home: Scaffold(body: Center(child: Text('الصفحة'))),
              overlay: UpdateOverlay(),
            ),
          ),
        );
        await tester.runAsync(controller.checkNow);
        await tester.pump();
        expect(find.text('الصفحة'), findsOneWidget);
        expect(find.text('تثبيت الآن'), findsOneWidget);

        // صفحة جديدة فوق الأولى: البطاقة تبقى ظاهرة فوقها.
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('صفحة أخرى')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('صفحة أخرى'), findsOneWidget);
        expect(find.text('تثبيت الآن'), findsOneWidget);

        await tester.tap(find.text('لاحقاً'));
        await tester.pump();
        expect(find.text('تثبيت الآن'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(find.text('تثبيت الآن'), findsOneWidget);
      },
    );

    testWidgets(
      'the account section reports the build, runs a manual check and says it is up to date',
      (tester) async {
        await pump(tester, UpdateSection(controller: controller));
        expect(find.text('الإصدار الحالي: preview-7'), findsOneWidget);
        expect(
          find.textContaining('تُفحص النسخ الجديدة تلقائياً'),
          findsOneWidget,
        );

        await tester.tap(find.text('التحقق من وجود تحديث'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(find.text('أنت على أحدث نسخة'), findsOneWidget);
      },
    );

    testWidgets(
      'the account section shows a found release and an error in plain words',
      (tester) async {
        source.result = release('preview-9');
        await pump(tester, UpdateSection(controller: controller));
        await tester.tap(find.text('التحقق من وجود تحديث'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(
          find.text('نسخة جديدة جاهزة للتثبيت: preview-9'),
          findsOneWidget,
        );

        controller.state.value = const UpdateFailed('تعذّر فحص التحديثات');
        await tester.pump();
        expect(find.text('تعذّر فحص التحديثات'), findsOneWidget);
      },
    );

    testWidgets(
      'without a controller the section only reports that updating is off',
      (tester) async {
        await pump(tester, const UpdateSection());
        expect(
          find.text('التحديث التلقائي غير مفعّل في هذا البناء'),
          findsOneWidget,
        );
        expect(find.text('التحقق من وجود تحديث'), findsNothing);
      },
    );
  });
}
