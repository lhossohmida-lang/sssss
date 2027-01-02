import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/more_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

AccessPolicy worker(WorkerPermissions permissions) =>
    AccessPolicy(role: UserRole.worker, permissions: permissions);

/// صلاحية واحدة على وحدة: الفعل المشترط أو «العرض» أو أول فعل للوحدة.
PermissionAction neededOf(AppPage page) =>
    page.anyActions?.first ??
    page.action ??
    (page.requires!.actions.contains(PermissionAction.view)
        ? PermissionAction.view
        : page.requires!.actions.first);

/// مسار نموذجي للصفحة بمعرّفات وهمية.
String sample(AppPage page) =>
    page.path.split('/').map((s) => s.startsWith(':') ? 'abc' : s).join('/');

/// عامل بكل الصلاحيات عدا [except].
WorkerPermissions everything({
  Map<PermissionModule, Set<PermissionAction>> except = const {},
}) {
  var result = WorkerPermissions.none;
  for (final module in PermissionModule.values) {
    for (final action in module.actions) {
      if (except[module]?.contains(action) ?? false) continue;
      result = result.withAction(module, action, allowed: true);
    }
  }
  return result;
}

/// المسار المفتوح الآن.
String locationOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .path;

/// يكتب [path] مباشرة كما في شريط عنوان المتصفح.
Future<void> type(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
  await tester.pumpAndSettle();
}

/// يفعّل نوعي الدراسة معاً، فلا يُمنع مسار لأن نوعه معطّل بل لأن الصلاحية ناقصة.
Future<void> enableAllFeatures(WidgetTester tester, AppRuntime runtime) =>
    tester.runAsync(() async {
      final db = runtime.db;
      const settings = SchoolSettings(
        schoolName: 'مدرسة النجاح',
        featuresChosen: true,
        privateClassesEnabled: true,
      );
      for (final entry in settings.toMap().entries) {
        await db
            .into(db.settings)
            .insert(
              SettingsCompanion.insert(
                key: entry.key,
                value: entry.value,
                updatedAt: 1,
              ),
            );
      }
    });

void main() {
  const owner = AccessPolicy(role: UserRole.owner);
  const teacher = AccessPolicy(role: UserRole.teacher);
  const parent = AccessPolicy(role: UserRole.parent);
  final nobody = worker(WorkerPermissions.none);

  group('صفحات الإدارة', () {
    test('كل صفحة تشترط إذناً أساسياً أو بديلاً', () {
      for (final page in adminPages) {
        expect(
          page.requires != null || page.anyPermissions?.isNotEmpty == true,
          isTrue,
          reason: page.path,
        );
      }
    });

    test('المسارات فريدة', () {
      final paths = adminPages.map((p) => p.path).toList();
      expect(paths.toSet(), hasLength(paths.length));
    });

    test('لا مسار ثابت تحجبه صفحة بمعامل قبله', () {
      for (var i = 0; i < adminPages.length; i++) {
        final page = adminPages[i];
        if (page.path.contains(':')) continue;
        final first = adminPages.firstWhere((p) => p.matches(page.path));
        expect(
          first.path,
          page.path,
          reason: '${page.path} يحجبه ${first.path}',
        );
      }
    });

    for (final page in adminPages) {
      test('${page.path}: المالك أو من فعّل كل صلاحياتها', () {
        if (page.requires == null) {
          final first = page.anyPermissions!.entries.first;
          final granted = worker(
            WorkerPermissions.none.withAction(
              first.key,
              first.value,
              allowed: true,
            ),
          );
          expect(page.visibleTo(owner), isTrue, reason: 'المالك');
          expect(page.visibleTo(granted), isTrue, reason: 'إذن بديل واحد');
          expect(page.visibleTo(nobody), isFalse, reason: 'دون أي إذن');
          return;
        }
        final module = page.requires!;
        final action = neededOf(page);
        var permissions = WorkerPermissions.none.withAction(
          module,
          action,
          allowed: true,
        );
        for (final requirement in page.requiredPermissions.entries) {
          permissions = permissions.withAction(
            requirement.key,
            requirement.value,
            allowed: true,
          );
        }
        final granted = worker(permissions);
        final other = PermissionModule.values.firstWhere((m) => m != module);
        final foreign = worker(
          WorkerPermissions.none.withModule(other, allowed: true),
        );

        expect(page.visibleTo(owner), isTrue, reason: 'المالك');
        if (page.ownerOnly) {
          expect(page.visibleTo(granted), isFalse, reason: 'المالك فقط');
        } else {
          expect(page.visibleTo(granted), isTrue, reason: 'عامل بصلاحيتها');
          expect(page.visibleTo(nobody), isFalse, reason: 'عامل بلا صلاحيات');
          expect(page.visibleTo(foreign), isFalse, reason: 'صلاحية وحدة أخرى');
          expect(page.visibleTo(teacher), isFalse, reason: 'الأستاذ');
          expect(page.visibleTo(parent), isFalse, reason: 'الوليّ');
        }
      });
    }

    test('نقص صلاحية واحدة مما تشترطه الصفحة يمنعها، ولو مُنح كل ما عداها', () {
      for (final page in adminPages) {
        final module = page.requires;
        final needs = <PermissionModule, Set<PermissionAction>>{
          ?module:
              page.anyActions ??
              {
                if (page.action case final action?)
                  action
                else
                  ...module.actions,
              },
        };
        for (final entry in needs.entries) {
          expect(
            page.visibleTo(
              worker(everything(except: {entry.key: entry.value})),
            ),
            isFalse,
            reason: '${page.path} دون ${entry.key.code}',
          );
        }
        for (final entry in page.requiredPermissions.entries) {
          expect(
            page.visibleTo(
              worker(
                everything(
                  except: {
                    entry.key: {entry.value},
                  },
                ),
              ),
            ),
            isFalse,
            reason: '${page.path} دون ${entry.key.code}',
          );
        }
        final any = page.anyPermissions;
        if (any != null) {
          expect(
            page.visibleTo(
              worker(
                everything(
                  except: {
                    for (final entry in any.entries) entry.key: {entry.value},
                  },
                ),
              ),
            ),
            isFalse,
            reason: '${page.path} دون كل بدائلها',
          );
        }
      }
    });

    test('صفحات الإضافة والتعديل لا يكفي لها العرض فقط', () {
      var checked = 0;
      for (final page in adminPages) {
        final action = page.action;
        if (action == null || action == PermissionAction.view) continue;
        if (!page.requires!.actions.contains(PermissionAction.view)) continue;
        final viewOnly = worker(
          WorkerPermissions.none.withAction(
            page.requires!,
            PermissionAction.view,
            allowed: true,
          ),
        );
        expect(
          page.visibleTo(viewOnly),
          isFalse,
          reason: '${page.path} تشترط ${action.code}',
        );
        checked++;
      }
      expect(checked, greaterThan(0));
    });
  });

  group('تبويبات الإدارة وقائمة المزيد', () {
    test('تبويب بشرط يختفي عن عامل بلا صلاحيات ويظهر بها', () {
      for (final tab in adminTabs) {
        // الأنواع التي يظهر بها التبويب (الأقسام مثلاً تحلّ محل الأفواج حين تُعطَّل).
        final flags = FeatureFlags(
          supportGroups: tab.onlyWhenOff != SchoolFeature.supportGroups,
          privateClasses: tab.onlyWhenOff != SchoolFeature.privateClasses,
        );
        final module = tab.requires;
        if (module == null) {
          expect(
            tab.visibleTo(nobody, flags: flags, wide: tab.wideOnly),
            isTrue,
            reason: tab.path,
          );
          continue;
        }
        expect(
          tab.visibleTo(nobody, flags: flags, wide: tab.wideOnly),
          isFalse,
          reason: tab.path,
        );
        expect(
          tab.visibleTo(
            worker(WorkerPermissions.none.withModule(module, allowed: true)),
            flags: flags,
            wide: tab.wideOnly,
          ),
          isTrue,
          reason: tab.path,
        );
        expect(
          tab.visibleTo(owner, flags: flags, wide: tab.wideOnly),
          isTrue,
          reason: tab.path,
        );
      }
    });

    test('الأقسام في الشريط متى فُعّلت (مع الأفواج أو دونها)، ومخفية حين لا تُفعَّل', () {
      final tab = adminTabs.singleWhere((t) => t.path == '/classes');
      final groups = adminTabs.singleWhere((t) => t.path == '/groups');
      const classesOnly = FeatureFlags(
        supportGroups: false,
        privateClasses: true,
      );
      expect(tab.visibleTo(owner, flags: classesOnly), isTrue);
      expect(groups.visibleTo(owner, flags: classesOnly), isFalse);
      expect(tab.visibleTo(owner, flags: FeatureFlags.all), isTrue);
      expect(groups.visibleTo(owner, flags: FeatureFlags.all), isTrue);
      expect(tab.visibleTo(owner, flags: FeatureFlags.supportOnly), isFalse);
      expect(groups.visibleTo(owner, flags: FeatureFlags.supportOnly), isTrue);
      expect(moreEntries.where((e) => e.path == '/classes'), isEmpty);
    });

    test('«النشاطات والفعاليات» لكل مدرسة، لمن يملك الفعاليات أو الأفواج', () {
      final page = adminPages.singleWhere((p) => p.path == '/activities');
      final entry = moreEntries.singleWhere((e) => e.path == '/activities');
      expect(entry.label, 'النشاطات والفعاليات');
      expect(entry.features, isEmpty);
      const classesOnly = FeatureFlags(
        supportGroups: false,
        privateClasses: true,
      );
      expect(page.visibleTo(owner, flags: classesOnly), isTrue);
      for (final module in [PermissionModule.events, PermissionModule.groups]) {
        final viewer = worker(
          WorkerPermissions.none.withAction(
            module,
            PermissionAction.view,
            allowed: true,
          ),
        );
        expect(page.visibleTo(viewer), isTrue, reason: module.code);
      }
      expect(page.visibleTo(nobody), isFalse);
      expect(page.visibleTo(parent), isFalse);
      // صفحات الفعالية نفسها للفعاليات وحدها: الأفواج لا تكفي.
      final groupsOnly = worker(
        WorkerPermissions.none.withAction(
          PermissionModule.groups,
          PermissionAction.view,
          allowed: true,
        ),
      );
      for (final path in ['/events/new', '/events/:id', '/events/:id/edit']) {
        final eventPage = adminPages.singleWhere((p) => p.path == path);
        expect(eventPage.visibleTo(groupsOnly), isFalse, reason: path);
        expect(eventPage.visibleTo(owner), isTrue, reason: path);
      }
    });

    test('الماسح تبويب على الهاتف فقط، وفي «المزيد» على الحاسوب فقط', () {
      final tab = adminTabs.singleWhere((t) => t.path == '/scan');
      expect(tab.phoneOnly, isTrue);
      expect(tab.visibleTo(owner), isTrue);
      expect(tab.visibleTo(owner, wide: true), isFalse);
      final entry = moreEntries.singleWhere((e) => e.path == '/scanner');
      expect(entry.wideOnly, isTrue);
    });

    test('المدفوعات في القائمة الجانبية للحاسوب، وفي «المزيد» على الهاتف', () {
      final tab = adminTabs.singleWhere((t) => t.path == '/payments');
      expect(tab.wideOnly, isTrue);
      expect(tab.visibleTo(owner), isFalse);
      expect(tab.visibleTo(owner, wide: true), isTrue);
      expect(tab.reachableBy(owner), isTrue);
      final entry = moreEntries.singleWhere((e) => e.path == '/payments');
      expect(entry.phoneOnly, isTrue);
      expect(entry.isTab, isTrue);
    });

    test('كل قسم في «المزيد» له صفحة بالشرط نفسه', () {
      for (final entry in moreEntries) {
        if (entry.isTab) {
          // يُفتح تبويباً: شرطه شرط التبويب نفسه.
          final tab = adminTabs.singleWhere((t) => t.path == entry.path);
          expect(tab.requires, entry.requires, reason: entry.label);
          continue;
        }
        final page = adminPages.where((p) => p.path == entry.path).firstOrNull;
        expect(page, isNotNull, reason: '${entry.label} بلا صفحة');
        expect(
          entry.requires != null || entry.anyPermissions?.isNotEmpty == true,
          isTrue,
          reason: entry.label,
        );
        expect(page!.requires, entry.requires, reason: entry.label);
        expect(page.ownerOnly, entry.ownerOnly, reason: entry.label);
        expect(
          page.requiredPermissions,
          entry.requiredPermissions,
          reason: entry.label,
        );
        expect(page.anyPermissions, entry.anyPermissions, reason: entry.label);
      }
    });

    test('الإحصائيات تفتح لمن لديه عرض أي وحدة من وحداتها', () {
      final entry = moreEntries.singleWhere(
        (item) => item.path == '/statistics',
      );
      final page = adminPages.singleWhere((item) => item.path == '/statistics');
      for (final permission in entry.anyPermissions!.entries) {
        final account = worker(
          WorkerPermissions.none.withAction(
            permission.key,
            permission.value,
            allowed: true,
          ),
        );
        expect(page.visibleTo(account), isTrue, reason: permission.key.code);
      }
      expect(entry.anyPermissions, page.anyPermissions);
      expect(page.visibleTo(nobody), isFalse);
    });

    test('أقسام «المزيد» بلا تكرار في المسار', () {
      final paths = moreEntries.map((e) => e.path).toList();
      expect(paths.toSet(), hasLength(paths.length));
    });

    test('Google Drive لا يظهر لعامل حتى إن فُعّلت له الإعدادات', () {
      final drive = moreEntries.singleWhere((entry) => entry.path == '/drive');
      expect(drive.ownerOnly, isTrue);
      expect(drive.requires, PermissionModule.settings);
    });
  });

  group('التنقل الفعلي', () {
    const reader = TestAccount(
      id: 'u-reader',
      email: 'reader@school.local',
      password: 'reader-pass-1',
      role: UserRole.worker,
      entityId: 'w1',
      displayName: 'عامل',
      permissions: '{"students":["view"]}',
    );

    appTest('عامل بصلاحية التلاميذ لا يبلغ المالية برابط مباشر', (
      tester,
    ) async {
      await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: const [reader],
        pages: adminPages,
      );
      await loginWith(tester, reader.email, reader.password);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      for (final path in [
        '/payments/new',
        '/payouts',
        '/workers',
        '/dues',
        '/settings',
        '/audit',
        '/scanner',
        '/attendance',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(
          GoRouter.of(tester.element(find.byType(Scaffold).first))
              .routerDelegate
              .currentConfiguration
              .uri
              .path,
          isNot(path),
          reason: '$path محجوبة عنه',
        );
      }
    });

    appTest('عامل بلا صلاحيات يكتب مسار كل صفحة وكل تبويب: يُعاد من الجميع', (
      tester,
    ) async {
      const empty = TestAccount(
        id: 'u-none',
        email: 'none@school.local',
        password: 'none-pass-1',
        role: UserRole.worker,
        entityId: 'w3',
        displayName: 'عامل',
        permissions: '{}',
      );
      final runtime = await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: const [empty],
        pages: adminPages,
      );
      await enableAllFeatures(tester, runtime);
      await loginWith(tester, empty.email, empty.password);
      final guarded = [
        for (final page in adminPages) sample(page),
        for (final tab in adminTabs)
          if (tab.requires != null) tab.path,
      ];
      expect(guarded.length, greaterThan(adminPages.length));
      for (final path in guarded) {
        for (final typed in [path, '$path/', '$path?x=1']) {
          await type(tester, typed);
          expect(locationOf(tester), isNot(startsWith(path)), reason: typed);
        }
      }
    });

    appTest('عامل بكل الصلاحيات يكتب مسار صفحات صاحب المدرسة: يُعاد منها', (
      tester,
    ) async {
      final full = TestAccount(
        id: 'u-full',
        email: 'full@school.local',
        password: 'full-pass-1',
        role: UserRole.worker,
        entityId: 'w4',
        displayName: 'عامل',
        permissions: everything().encode(),
      );
      final runtime = await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: [full],
        pages: adminPages,
      );
      await enableAllFeatures(tester, runtime);
      await loginWith(tester, full.email, full.password);
      final owners = adminPages.where((page) => page.ownerOnly).toList();
      expect(
        owners.map((page) => page.path),
        containsAll(['/staff-debts', '/drive', '/workers/:id/permissions']),
      );
      for (final page in owners) {
        await type(tester, sample(page));
        expect(locationOf(tester), isNot(sample(page)), reason: page.path);
      }
      // ويبلغ غيرها: المنع من «لصاحبها وحده» لا من خلل في الاختبار.
      await type(tester, '/expenses');
      expect(locationOf(tester), '/expenses');
    });

    appTest('دون دخول: كل مسار يعيد إلى شاشة الدخول', (tester) async {
      await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: const [reader],
        pages: adminPages,
      );
      for (final path in [
        for (final page in adminPages) sample(page),
        for (final tab in adminTabs) tab.path,
      ]) {
        await type(tester, path);
        expect(locationOf(tester), '/login', reason: path);
      }
    });

    appTest('عامل بلا صلاحيات: لا تبويبات إدارية ولا أقسام في المزيد', (
      tester,
    ) async {
      const empty = TestAccount(
        id: 'u-empty',
        email: 'empty@school.local',
        password: 'empty-pass-1',
        role: UserRole.worker,
        entityId: 'w2',
        displayName: 'عامل',
        permissions: '{}',
      );
      await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: const [empty],
        pages: adminPages,
      );
      await loginWith(tester, empty.email, empty.password);
      expect(find.text('التلاميذ'), findsNothing);
      expect(find.text('أفواج الدعم'), findsNothing);
      expect(find.text('المدفوعات'), findsNothing);
      await tester.tap(find.text('المزيد').last);
      await tester.pumpAndSettle();
      expect(find.text('لا توجد أقسام متاحة'), findsOneWidget);
    });

    appTest('المالك يرى كل أقسام المزيد (بالتمرير)', (tester) async {
      const boss = TestAccount(
        id: 'u-boss',
        email: 'boss@school.local',
        password: 'boss-pass-1',
        role: UserRole.owner,
        displayName: 'المدير',
      );
      await bootApp(
        tester,
        adminTabs,
        app: AppIdentity.admin,
        accounts: const [boss],
        pages: adminPages,
      );
      await loginWith(tester, boss.email, boss.password);
      await tester.tap(find.text('المزيد').last);
      await tester.pumpAndSettle();
      final scrollable = find.byType(Scrollable).last;
      // بترتيب ظهورها: مجموعة بعد مجموعة، لأن التمرير إلى الأسفل فقط.
      // المدرسة الجديدة: أفواج الدعم وحدها، فأقسام المدرسة الخاصة مخفية.
      // والمساعدة من بعيد مطفأة حتى يشغّلها المطوّر للمدرسة.
      bool shown(MoreEntry entry) =>
          entry.shown == null &&
          entry.features.every(FeatureFlags.supportOnly.has);
      final inPageOrder = [
        for (final section in MoreSection.values)
          ...moreEntries.where(
            (entry) => entry.section == section && shown(entry),
          ),
      ];
      expect(inPageOrder, hasLength(moreEntries.where(shown).length));
      expect(find.text('أقسام المدرسة'), findsNothing);
      expect(find.text('مساعدة من المطوّر'), findsNothing);
      for (final entry in inPageOrder) {
        final finder = find.text(entry.label);
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
        }
        expect(finder, findsOneWidget, reason: entry.label);
      }
    });
  });
}
