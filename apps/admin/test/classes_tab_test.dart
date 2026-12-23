import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/classes_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'support/golden_support.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

TestAccount _worker(String permissions) => TestAccount(
  id: 'u-w',
  email: 'w@school.local',
  password: 'w-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل',
  permissions: permissions,
);

/// خادم لا يُطلب منه شيء: الاختبار يطبّق الصف القادم مباشرة كما تفعل المزامنة بعد سحبه.
class _NoRemote extends Fake implements RemoteStore {}

/// مدرسة اختار مديرها أنواعها، والأقسام فيها [classes].
SchoolSettings _school({required bool classes}) => SchoolSettings(
  schoolName: 'مدرسة النجاح',
  featuresChosen: true,
  privateClassesEnabled: classes,
);

/// يفتح تطبيق الإدارة الحقيقي على هاتف 360×800 بالإعدادات [settings] و[classCount] من الأقسام.
Future<AppRuntime> _open(
  WidgetTester tester, {
  required SchoolSettings settings,
  TestAccount account = _owner,
  int classCount = 0,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: [account],
    pages: adminPages,
  );
  final db = runtime.db;
  await tester.runAsync(() async {
    // صفوف مكتوبة مباشرة كأنها وصلت بالمزامنة: «false» محفوظة لا غائبة، كما في مدرسة أُطفئت أقسامها.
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
    if (classCount == 0) return;
    await db
        .into(db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'lv1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 201,
          ),
        );
    for (var i = 1; i <= classCount; i++) {
      await db
          .into(db.schoolClasses)
          .insert(
            SchoolClassesCompanion.insert(
              id: 'c$i',
              createdAt: 1,
              updatedAt: 1,
              levelId: 'lv1',
              name: 'القسم $i',
            ),
          );
    }
  });
  await loginWith(tester, account.email, account.password);
  return runtime;
}

/// صف إعداد كُتب على جهاز آخر ووصل بالمزامنة.
Future<void> _arrives(
  WidgetTester tester,
  AppRuntime runtime,
  String key,
  String value,
) async {
  final engine = SyncEngine(
    runtime.db,
    _NoRemote(),
    tables: SyncProfile.forRole(UserRole.owner),
  );
  final applied = await runDb(
    tester,
    () => engine.applyRemoteChange('settings', {
      'key': key,
      'value': value,
      'updated_at': DateTime.now()
          .add(const Duration(minutes: 1))
          .millisecondsSinceEpoch,
      'deleted_at': null,
    }),
  );
  expect(applied, isTrue);
  await tester.pumpAndSettle();
}

/// خانة في الشريط السفلي باسمها.
Finder _navItem(String label) =>
    find.descendant(of: find.byType(ClayBottomNav), matching: find.text(label));

/// خانة كتابة في شاشة الإعدادات بعنوانها.
Finder _field(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(TextField),
);

const _classesSwitch = Key('feature-private-classes');
const _saveLabel = 'حفظ الإعدادات';
const _showLabel = 'إظهار الأقسام';
const _keepLabel = 'أبقها مخفية';
const _offRow = 'الأقسام (غير مفعّلة)';

/// مفاتيح الإعدادات التي كتبها هذا الجهاز وتنتظر الإرسال.
Future<List<String>> _writtenSettings(
  WidgetTester tester,
  AppRuntime runtime,
) async {
  final rows = await runDb(
    tester,
    () => runtime.db.select(runtime.db.outbox).get(),
  );
  return [
    for (final row in rows)
      if (row.targetTable == 'settings') row.rowId,
  ];
}

/// ينزل في القائمة المفتوحة حتى يظهر [finder] (القائمة تبني ما يقترب من الشاشة فقط).
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.dragUntilVisible(
    finder,
    find.byType(ListView).last,
    const Offset(0, -200),
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(setUpGoldens);

  group('خانة «الأقسام» على الهاتف', () {
    appTest('المالك والأقسام مفعّلة: في الشريط، وتُضغط فتفتح شاشتها', (
      tester,
    ) async {
      await _open(tester, settings: _school(classes: true), classCount: 1);
      expect(_navItem('الأقسام'), findsOneWidget);
      await tester.tap(_navItem('الأقسام'));
      await tester.pumpAndSettle();
      expect(find.byType(ClassesScreen), findsOneWidget);
    });

    appTest('التفعيل على جهاز آخر يظهرها هنا دون إعادة تشغيل', (tester) async {
      final runtime = await _open(tester, settings: _school(classes: false));
      expect(_navItem('الأقسام'), findsNothing);
      await _arrives(
        tester,
        runtime,
        SettingKeys.featurePrivateClasses,
        'true',
      );
      expect(_navItem('الأقسام'), findsOneWidget);
      await tester.tap(_navItem('الأقسام'));
      await tester.pumpAndSettle();
      expect(find.byType(ClassesScreen), findsOneWidget);
    });

    appTest('الأقسام معطّلة: لا خانة لها في الشريط', (tester) async {
      await _open(tester, settings: _school(classes: false), classCount: 1);
      expect(_navItem('الأقسام'), findsNothing);
      expect(_navItem('أفواج الدعم'), findsOneWidget);
    });

    appTest('عامل له صلاحية الأقسام: تظهر له', (tester) async {
      await _open(
        tester,
        settings: _school(classes: true),
        account: _worker('{"classes":["view"]}'),
        classCount: 1,
      );
      expect(_navItem('الأقسام'), findsOneWidget);
    });

    appTest('عامل بلا صلاحية الأقسام: لا تظهر له', (tester) async {
      await _open(
        tester,
        settings: _school(classes: true),
        account: _worker('{"students":["view"]}'),
        classCount: 1,
      );
      expect(_navItem('الأقسام'), findsNothing);
      expect(_navItem('التلاميذ'), findsOneWidget);
    });

    appTest(
      'الشريط بكل خاناته وخط الهاتف مكبَّر 1.3: الخانات الست ولا اسم «الأقسام» يُقطع',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _open(tester, settings: _school(classes: true), classCount: 1);
        const labels = [
          'الرئيسية',
          'التلاميذ',
          'أفواج الدعم',
          'الأقسام',
          'الماسح',
          'المزيد',
        ];
        for (final label in labels) {
          expect(_navItem(label), findsOneWidget, reason: label);
          final text = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: _navItem(label),
              matching: find.byType(RichText),
            ),
          );
          // «أفواج الدعم» وحده يُختصر عند 1.3، وعلاجه في الشريط المشترك (`ClayBottomNav`).
          if (label == 'أفواج الدعم') continue;
          expect(text.didExceedMaxLines, isFalse, reason: '$label مقطوع');
        }
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('إعادة الأقسام المعطّلة', () {
    appTest(
      'المالك وفي مدرسته أقسام: بطاقة في الرئيسية تُظهرها بضغطة، ولا يُكتب غير مفتاحها',
      (tester) async {
        final runtime = await _open(
          tester,
          settings: _school(classes: false),
          classCount: 3,
        );
        expect(find.text('في مدرستك 3 قسم مخفي'), findsOneWidget);
        await tester.tap(find.widgetWithText(ClayButton, _showLabel));
        await tester.pumpAndSettle();
        expect(_navItem('الأقسام'), findsOneWidget);
        expect(find.text('في مدرستك 3 قسم مخفي'), findsNothing);
        expect(
          find.text('ظهرت «الأقسام» في الشريط أسفل الشاشة.'),
          findsOneWidget,
        );
        expect(await _writtenSettings(tester, runtime), [
          SettingKeys.featurePrivateClasses,
        ]);
        await tester.tap(_navItem('الأقسام'));
        await tester.pumpAndSettle();
        expect(find.byType(ClassesScreen), findsOneWidget);
        expect(find.textContaining('القسم 1'), findsWidgets);
      },
    );

    appTest(
      '«أبقها مخفية»: تختفي البطاقة على هذا الجهاز وحده والإعداد كما هو',
      (tester) async {
        final runtime = await _open(
          tester,
          settings: _school(classes: false),
          classCount: 1,
        );
        await tester.tap(find.widgetWithText(ClayButton, _keepLabel));
        await tester.pumpAndSettle();
        expect(find.text('في مدرستك 1 قسم مخفي'), findsNothing);
        expect(_navItem('الأقسام'), findsNothing);
        expect(await _writtenSettings(tester, runtime), isEmpty);
        // ومن أرادها لاحقاً وجدها في «المزيد».
        await tester.tap(_navItem('المزيد'));
        await tester.pumpAndSettle();
        expect(find.text(_offRow), findsOneWidget);
      },
    );

    appTest('أُظهرت ثم أُطفئت مرة أخرى: تعود البطاقة ولو أُخفيت من قبل', (
      tester,
    ) async {
      final runtime = await _open(
        tester,
        settings: _school(classes: false),
        classCount: 1,
      );
      await tester.tap(find.widgetWithText(ClayButton, _keepLabel));
      await tester.pumpAndSettle();
      expect(find.text('في مدرستك 1 قسم مخفي'), findsNothing);
      const key = SettingKeys.featurePrivateClasses;
      await _arrives(tester, runtime, key, 'true');
      await _arrives(tester, runtime, key, 'false');
      expect(find.text('في مدرستك 1 قسم مخفي'), findsOneWidget);
    });

    appTest('مدرسة بلا أقسام: لا بطاقة، والسطر في «المزيد» يفعّلها بتأكيد', (
      tester,
    ) async {
      final runtime = await _open(tester, settings: _school(classes: false));
      expect(find.widgetWithText(ClayButton, _showLabel), findsNothing);
      await tester.tap(_navItem('المزيد'));
      await tester.pumpAndSettle();
      expect(find.text(_offRow), findsOneWidget);

      await tester.tap(find.text(_offRow));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'إلغاء'));
      await tester.pumpAndSettle();
      expect(_navItem('الأقسام'), findsNothing);
      expect(await _writtenSettings(tester, runtime), isEmpty);

      await tester.tap(find.text(_offRow));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ClayButton, 'تفعيل'));
      await tester.pumpAndSettle();
      expect(_navItem('الأقسام'), findsOneWidget);
      expect(find.text(_offRow), findsNothing);
      expect(await _writtenSettings(tester, runtime), [
        SettingKeys.featurePrivateClasses,
      ]);
    });

    appTest('الأقسام مفعّلة: لا بطاقة ولا سطر', (tester) async {
      await _open(tester, settings: _school(classes: true), classCount: 1);
      expect(find.widgetWithText(ClayButton, _showLabel), findsNothing);
      await tester.tap(_navItem('المزيد'));
      await tester.pumpAndSettle();
      expect(find.text(_offRow), findsNothing);
    });

    for (final (who, permissions, sees) in [
      (
        'يعدّل الإعدادات وله الأقسام',
        '{"settings":["view","edit"],"classes":["view"],"students":["view"]}',
        true,
      ),
      ('يعدّل الإعدادات بلا الأقسام', '{"settings":["view","edit"]}', false),
      (
        'له الأقسام ولا يعدّل الإعدادات',
        '{"settings":["view"],"classes":["view"]}',
        false,
      ),
    ]) {
      appTest('عامل $who: ${sees ? 'يراهما' : 'لا بطاقة ولا سطر'}', (
        tester,
      ) async {
        await _open(
          tester,
          settings: _school(classes: false),
          account: _worker(permissions),
          classCount: 2,
        );
        final matcher = sees ? findsOneWidget : findsNothing;
        expect(find.text('في مدرستك 2 قسم مخفي'), matcher);
        await tester.tap(_navItem('المزيد'));
        await tester.pumpAndSettle();
        expect(find.text('دليل الاستخدام'), findsOneWidget);
        expect(find.text(_offRow), matcher);
      });
    }
  });

  group('تفعيلها من شاشة الإعدادات على الهاتف', () {
    Future<void> openSwitch(WidgetTester tester) async {
      await openMoreEntry(tester, 'الإعدادات');
      await _scrollTo(tester, find.byKey(_classesSwitch));
    }

    Future<void> turnOn(WidgetTester tester) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(_classesSwitch),
          matching: find.byType(ClayToggle),
        ),
      );
      await tester.pumpAndSettle();
    }

    appTest('تشغيل المفتاح وحده لا يكفي، والشاشة تقول إنه ينتظر الحفظ', (
      tester,
    ) async {
      await _open(tester, settings: _school(classes: false));
      await openSwitch(tester);
      const hint = 'اضغط «حفظ الإعدادات» أسفل الصفحة ليُطبَّق هذا التغيير.';
      expect(find.text(hint), findsNothing);
      await turnOn(tester);
      expect(find.text(hint).hitTestable(), findsOneWidget);
      await _scrollTo(tester, find.widgetWithText(ClayButton, _saveLabel));
      await tester.tap(find.widgetWithText(ClayButton, _saveLabel));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsNothing);
      await tester.tap(find.byTooltip('رجوع'));
      await tester.pumpAndSettle();
      expect(_navItem('الأقسام'), findsOneWidget);
    });

    appTest(
      'فُعّلت من جهاز آخر والشاشة مفتوحة: حفظ اسم المدرسة هنا لا يطفئها',
      (tester) async {
        final runtime = await _open(tester, settings: _school(classes: false));
        await openMoreEntry(tester, 'الإعدادات');
        await _arrives(
          tester,
          runtime,
          SettingKeys.featurePrivateClasses,
          'true',
        );
        await _scrollTo(tester, _field('اسم المدرسة'));
        await tester.enterText(_field('اسم المدرسة'), 'مدرسة الأمل');
        await _scrollTo(tester, find.widgetWithText(ClayButton, _saveLabel));
        await tester.tap(find.widgetWithText(ClayButton, _saveLabel));
        await tester.pumpAndSettle();
        expect(find.text('تم حفظ الإعدادات'), findsOneWidget);
        expect(await _writtenSettings(tester, runtime), [
          SettingKeys.schoolName,
        ]);
        // وتعرض الشاشة ما هو محفوظ فعلاً، لا ما كان عند فتحها.
        await tester.dragUntilVisible(
          find.byKey(_classesSwitch),
          find.byType(ListView).last,
          const Offset(0, 200),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ClayToggle>(
                find.descendant(
                  of: find.byKey(_classesSwitch),
                  matching: find.byType(ClayToggle),
                ),
              )
              .value,
          isTrue,
        );
        await tester.tap(find.byTooltip('رجوع'));
        await tester.pumpAndSettle();
        expect(_navItem('الأقسام'), findsOneWidget);
      },
    );

    appTest('حفظ مرفوض لخطأ في خانة بعيدة: يُقال ذلك قرب زر الحفظ', (
      tester,
    ) async {
      await _open(tester, settings: _school(classes: false));
      await openMoreEntry(tester, 'الإعدادات');
      final phone = _field('هاتف المدرسة');
      await _scrollTo(tester, phone);
      await tester.enterText(phone, '033861234');
      await _scrollTo(tester, find.byKey(_classesSwitch));
      await turnOn(tester);
      await _scrollTo(tester, find.widgetWithText(ClayButton, _saveLabel));
      await tester.tap(find.widgetWithText(ClayButton, _saveLabel));
      await tester.pumpAndSettle();
      expect(
        find
            .text('لم تُحفظ الإعدادات. صحّح الخانة المكتوب تحتها بالأحمر.')
            .hitTestable(),
        findsOneWidget,
      );
      expect(find.text('تم حفظ الإعدادات'), findsNothing);
    });
  });
}
