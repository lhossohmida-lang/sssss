import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

Widget _host(Widget child) => ClayApp(
  app: AppIdentity.admin,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('معاينة متأخرة: بعد ثوانٍ يظهر «فتح الملف» ويفتحه', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      _host(PdfLoadingFallback(onOpen: () async => opened++)),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('فتح الملف'), findsNothing);

    await tester.pump(const Duration(seconds: 6));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('المعاينة تتأخر'), findsOneWidget);
    await tester.tap(find.text('فتح الملف'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('خطأ المعاينة يعرض «فتح الملف» فوراً', (tester) async {
    await tester.pumpWidget(
      _host(
        PdfLoadingFallback(
          onOpen: () async {},
          delay: Duration.zero,
          message: 'تعذّر عرض المعاينة هنا.',
        ),
      ),
    );
    expect(find.text('تعذّر عرض المعاينة هنا.'), findsOneWidget);
    expect(find.text('فتح الملف'), findsOneWidget);
  });
}
