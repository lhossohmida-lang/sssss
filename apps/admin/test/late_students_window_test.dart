import 'package:admin/admin_tabs.dart';
import 'package:admin/screens/late_students_window.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

const _owner = TestAccount(
  id: 'u-owner',
  email: 'owner@school.local',
  password: 'owner-pass-1',
  role: UserRole.owner,
  displayName: 'المدير',
);

/// يرى الرسائل ولا يرسلها.
const _viewer = TestAccount(
  id: 'u-viewer',
  email: 'viewer@school.local',
  password: 'viewer-pass-1',
  role: UserRole.worker,
  entityId: 'w1',
  displayName: 'عامل',
  permissions: '{"sms":["view"],"scanner":["use"]}',
);

const _names = {'s1': 'سمير', 's2': 'نور', 's3': 'أمين'};

Future<AppRuntime> _open(
  WidgetTester tester, {
  TestAccount account = _owner,
  Size size = const Size(420, 900),
  double textScale = 1,
}) async {
  final runtime = await bootApp(
    tester,
    adminTabs,
    app: AppIdentity.admin,
    accounts: const [_owner, _viewer],
    pages: adminPages,
    appOverlay: const LateStudentsWindow(),
  );
  await loginWith(tester, account.email, account.password);
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpAndSettle();
  return runtime;
}

/// تلميذ دخل متأخراً: رسالته تنتظر اختيار المدير.
Future<void> _late(WidgetTester tester, AppRuntime runtime, String id) async {
  await runDb(tester, () async {
    await runtime.db
        .into(runtime.db.students)
        .insert(
          StudentsCompanion.insert(
            id: id,
            createdAt: 1,
            updatedAt: 1,
            firstName: _names[id]!,
            lastName: 'بن علي',
            qrCode: 'S-$id',
            parentPhone: '0550123456',
          ),
        );
    final stamp = runtime.writer.now();
    await runtime.writer.save(
      runtime.db.smsQueue,
      SmsQueueCompanion.insert(
        id: 'late-$id',
        createdAt: stamp,
        updatedAt: stamp,
        phone: '+213550123456',
        message:
            'مدرسة النجاح: تأخر ${_names[id]} عن حصة الرياضيات بـ 12 دقيقة.',
        status: Value(SmsStatus.review.code),
        kind: const Value(SmsTemplateKeys.attendanceLate),
        eventKey: Value('student_late:se1:$id'),
      ),
      key: {'id': 'late-$id'},
    );
  });
  await tester.pumpAndSettle();
}

Future<Map<String, String>> _statuses(
  WidgetTester tester,
  AppRuntime runtime,
) async => {
  for (final row in await runDb(
    tester,
    () => runtime.db.select(runtime.db.smsQueue).get(),
  ))
    row.eventKey!.split(':').last: row.status,
};

void main() {
  appTest('لا نافذة بلا متأخرين، ثم «إرسال للكل» بضغطة واحدة', (tester) async {
    final runtime = await _open(tester);
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
    await _late(tester, runtime, 's1');
    await _late(tester, runtime, 's2');
    expect(find.text('التلاميذ المتأخرون: 2'), findsOneWidget);
    expect(find.textContaining('سمير بن علي'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'إرسال للكل'));
    await tester.pumpAndSettle();
    expect(await _statuses(tester, runtime), {
      's1': 'pending',
      's2': 'pending',
    });
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
    expect(find.text('رسائل التأخر الخارجة إلى الأولياء: 2'), findsOneWidget);
  });

  appTest('يختار من تُرسل له، ومن رفع عنه العلامة لا تُرسل', (tester) async {
    final runtime = await _open(tester);
    for (final id in _names.keys) {
      await _late(tester, runtime, id);
    }
    await tester.tap(find.widgetWithText(ClayButton, 'اختر'));
    await tester.pumpAndSettle();
    expect(find.byType(ClayCheckbox), findsNWidgets(3));
    expect(find.textContaining('12 دقيقة'), findsNWidgets(3));
    await tester.tap(find.byType(ClayCheckbox).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'إرسال للمحدّدين (2)'));
    await tester.pumpAndSettle();
    final statuses = await _statuses(tester, runtime);
    expect(statuses.values.where((s) => s == 'pending'), hasLength(2));
    expect(statuses.values.where((s) => s == 'cancelled'), hasLength(1));
  });

  appTest('«لا ترسل لأحد» يتركهم كلهم', (tester) async {
    final runtime = await _open(tester);
    await _late(tester, runtime, 's1');
    await tester.tap(find.widgetWithText(ClayButton, 'اختر'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'لا ترسل لأحد'));
    await tester.pumpAndSettle();
    expect(await _statuses(tester, runtime), {'s1': 'cancelled'});
  });

  appTest('«لاحقاً» يخفيها حتى يتأخر غيرهم', (tester) async {
    final runtime = await _open(tester);
    await _late(tester, runtime, 's1');
    await tester.tap(find.byKey(const Key('late-later')));
    await tester.pumpAndSettle();
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
    expect(await _statuses(tester, runtime), {'s1': 'review'});
    await _late(tester, runtime, 's2');
    expect(find.text('التلاميذ المتأخرون: 2'), findsOneWidget);
  });

  appTest('لا تغطي الماسح، ولا تنسى «لاحقاً» بعده', (tester) async {
    final runtime = await _open(tester);
    await _late(tester, runtime, 's1');
    void go(String path) =>
        GoRouter.of(tester.element(find.byType(LateStudentsWindow))).go(path);
    go('/scanner');
    await tester.pumpAndSettle();
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
    go('/');
    await tester.pumpAndSettle();
    expect(find.text('التلاميذ المتأخرون: 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('late-later')));
    await tester.pumpAndSettle();
    go('/scanner');
    await tester.pumpAndSettle();
    go('/');
    await tester.pumpAndSettle();
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
  });

  appTest('من لا يملك الإرسال لا تظهر له', (tester) async {
    final runtime = await _open(tester, account: _viewer);
    await _late(tester, runtime, 's1');
    expect(find.textContaining('التلاميذ المتأخرون'), findsNothing);
  });

  appTest('هاتف ضيق بخط كبير: لا فيض، وكل الأزرار تُضغط', (tester) async {
    final runtime = await _open(
      tester,
      size: const Size(320, 640),
      textScale: 1.6,
    );
    for (final id in _names.keys) {
      await _late(tester, runtime, id);
    }
    await tester.tap(find.widgetWithText(ClayButton, 'اختر'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final none = find.widgetWithText(ClayButton, 'لا ترسل لأحد');
    await tester.ensureVisible(none);
    await tester.pumpAndSettle();
    await tester.tap(none);
    await tester.pumpAndSettle();
    expect((await _statuses(tester, runtime)).values.toSet(), {'cancelled'});
  });
}
