import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'home_test.dart' show openParent;

class _FakeCatalog implements PublicCatalogSource {
  final List<(String, String, String)> sent = [];

  @override
  Future<PublicCatalog> fetch() async => const PublicCatalog(
    schoolName: 'مدرسة النجاح',
    subjects: [
      CatalogSubject(
        id: 'phys',
        name: 'فيزياء',
        level: '',
        priceMin: 2000,
        priceMax: 2000,
      ),
    ],
    groups: [
      CatalogGroup(
        subjectId: 'phys',
        number: 2,
        slots: [(weekday: 6, start: 600, end: 690)],
      ),
    ],
    activities: [
      CatalogActivity(
        id: 'a1',
        title: 'دورة صيفية',
        body: 'في جويلية',
        date: null,
        image: null,
      ),
    ],
  );

  @override
  Future<VisitRequestResult> sendVisitRequest({
    required String subjectId,
    required String phone,
    String name = '',
    String note = '',
  }) async {
    sent.add((subjectId, phone, name));
    return VisitRequestResult.sent;
  }
}

/// يجعل حساب الاختبار وليّاً مستقلاً.
Future<void> _makeGuardian(WidgetTester tester, AppRuntime runtime) async {
  await runDb(
    tester,
    () => runtime.writer.patch(
      runtime.db.parents,
      key: {'id': 'p1'},
      values: {'is_guardian': 1},
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  appTest('حساب الوليّ: كل أبنائه في صفحة واحدة، ثم تفاصيل من يختاره', (
    tester,
  ) async {
    final runtime = await openParent(tester);
    await _makeGuardian(tester, runtime);
    expect(find.widgetWithText(ClayChip, 'الكل'), findsOneWidget);
    expect(find.text('سمير بن علي'), findsOneWidget);
    expect(find.text('نور بن علي'), findsOneWidget);
    expect(find.text('ليلى بن علي'), findsNothing);

    await tester.tap(find.text('نور بن علي'));
    await tester.pumpAndSettle();
    expect(find.text('رمز الدخول QR'), findsOneWidget);
    expect(find.text('سمير بن علي'), findsNothing);
  });

  appTest('الزائر يرى النشاطات والمواد ويرسل طلباً بهاتفه فقط', (tester) async {
    final catalog = _FakeCatalog();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [publicCatalogSourceProvider.overrideWithValue(catalog)],
        child: MaterialApp(
          theme: ClayThemeData.light(AppIdentity.student),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: VisitorScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('مدرسة النجاح'), findsOneWidget);
    expect(find.text('دورة صيفية'), findsOneWidget);
    expect(find.text('فيزياء'), findsOneWidget);
    expect(find.textContaining('السبت'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('طلب تسجيل'), 200);
    await tester.tap(find.text('طلب تسجيل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال الطلب'));
    await tester.pumpAndSettle();
    expect(find.textContaining('اكتب رقم هاتف'), findsOneWidget);
    expect(catalog.sent, isEmpty);

    await tester.enterText(find.byType(TextField).first, '0550 12 34 56');
    await tester.tap(find.text('إرسال الطلب'));
    await tester.pumpAndSettle();
    expect(catalog.sent, [('phys', '0550123456', '')]);
    expect(find.text('وصل طلبك'), findsOneWidget);
  });
}
