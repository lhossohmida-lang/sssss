import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import 'app_update_test.dart'
    show FakeDownloader, FakeInstaller, FakeSource, sample;

void main() {
  late Directory root;
  late Directory updates;
  late File ledger;

  ReleaseHousekeeping keeper() =>
      ReleaseHousekeeping(ledger: ledger, versionBound: [updates]);

  void plantInstaller(String name) {
    updates.createSync(recursive: true);
    File('${updates.path}/$name').writeAsStringSync('old setup');
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('release_keep');
    updates = Directory('${root.path}/updates');
    ledger = File('${root.path}/release_state_admin.json');
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('ReleaseHousekeeping', () {
    test('the first run records the version and clears leftovers', () async {
      plantInstaller('preview-34-school-admin-setup.exe');
      final report = await keeper().onStart('preview-35');
      expect(report.previousTag, isNull);
      expect(report.versionChanged, isFalse);
      expect(report.notAppliedTag, isNull);
      expect(updates.listSync(), isEmpty);
      expect(
        jsonDecode(ledger.readAsStringSync()),
        containsPair('last_run', 'preview-35'),
      );
    });

    test('the same version again leaves the update folder alone', () async {
      await keeper().onStart('preview-35');
      plantInstaller('preview-36-school-admin-setup.exe');
      final report = await keeper().onStart('preview-35');
      expect(report.versionChanged, isFalse);
      expect(report.removedFiles, 0);
      expect(updates.listSync(), hasLength(1));
    });

    test('after an update the previous version\'s files are removed', () async {
      await keeper().onStart('preview-35');
      plantInstaller('preview-36-school-admin-setup.exe');
      plantInstaller('install-preview-36.log');
      Directory('${updates.path}/extracted').createSync();
      await keeper().markInstalling(sample('preview-36'));

      final report = await keeper().onStart('preview-36');
      expect(report.previousTag, 'preview-35');
      expect(report.versionChanged, isTrue);
      expect(report.notAppliedTag, isNull);
      expect(report.removedFiles, 3);
      expect(updates.listSync(), isEmpty);
    });

    test(
      'an update that did not take effect is reported once, with its log',
      () async {
        await keeper().onStart('preview-35');
        plantInstaller('preview-36-school-admin-setup.exe');
        final log = File('${updates.path}/install-preview-36.log')
          ..writeAsStringSync('Setup aborted');
        await keeper().markInstalling(sample('preview-36'), log: log);

        final report = await keeper().onStart('preview-35');
        expect(report.notAppliedTag, 'preview-36');
        expect(report.installLog?.path, log.path);
        expect(report.versionChanged, isFalse);
        // الملف المنزَّل يبقى لإعادة المحاولة.
        expect(updates.listSync(), hasLength(2));

        final again = await keeper().onStart('preview-35');
        expect(again.notAppliedTag, isNull);
      },
    );

    test('a damaged ledger counts as a first run', () async {
      ledger.writeAsStringSync('{not json');
      final report = await keeper().onStart('preview-35');
      expect(report.previousTag, isNull);
      expect(report.notAppliedTag, isNull);
    });
  });

  group('UpdateController with housekeeping', () {
    late FakeSource source;
    late FakeDownloader downloader;
    late FakeInstaller installer;

    UpdateController build(String current) => UpdateController(
      currentTag: current,
      source: source,
      downloader: downloader,
      installer: installer,
      housekeeping: keeper(),
      firstCheckDelay: const Duration(milliseconds: 1),
      checkEvery: const Duration(hours: 6),
    );

    setUp(() {
      source = FakeSource();
      downloader = FakeDownloader(updates);
      installer = FakeInstaller();
    });

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 50));

    test('marks the install, then the next run of the same version says it did not apply', () async {
      source.result = sample('preview-36');
      downloader.cached = {'preview-36'};
      final first = build('preview-35')..start();
      await settle();
      expect(first.state.value, isA<UpdateReady>());
      await first.install();
      expect(installer.installed, ['preview-36']);
      expect(installer.visibility, [false]);
      first.dispose();

      // النسخة القديمة فُتحت من جديد: التحديث لم يُطبَّق.
      final second = build('preview-35')..start();
      await settle();
      final state = second.state.value;
      expect(state, isA<UpdateNotApplied>());
      expect((state as UpdateNotApplied).tag, 'preview-36');

      // الفحص الدوري لا يخفي الرسالة.
      await second.checkNow();
      expect(second.state.value, isA<UpdateNotApplied>());

      // «تثبيت من جديد» يُظهر المثبّت هذه المرة.
      await second.retryInstall();
      expect(installer.installed, ['preview-36', 'preview-36']);
      expect(installer.visibility, [false, true]);
      second.dispose();
    });

    test(
      'a successful update opens on the new version with nothing to report',
      () async {
        source.result = sample('preview-36');
        downloader.cached = {'preview-36'};
        final old = build('preview-35')..start();
        await settle();
        await old.install();
        old.dispose();

        final fresh = build('preview-36')..start();
        await settle();
        expect(fresh.startReport?.versionChanged, isTrue);
        expect(fresh.startReport?.notAppliedTag, isNull);
        expect(fresh.state.value, isNot(isA<UpdateNotApplied>()));
        fresh.dispose();
      },
    );

    test('dismiss hides the not-applied notice', () async {
      source.result = sample('preview-36');
      downloader.cached = {'preview-36'};
      await keeper().onStart('preview-35');
      await keeper().markInstalling(sample('preview-36'));
      final controller = build('preview-35')..start();
      await settle();
      expect(controller.state.value, isA<UpdateNotApplied>());
      controller.dismiss();
      expect(controller.state.value, isA<UpdateIdle>());
      controller.dispose();
    });
  });
}
