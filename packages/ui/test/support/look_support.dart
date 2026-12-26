import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/school_ui.dart';

/// اختبار ما يخص الشكل الجديد وحده، أياً كان الشكل الذي تُشغَّل به بقية الاختبارات. الشكل المعروف تثبته لقطات
/// `goldens/classic` المأخوذة من الكود الذي سبق الشكلين.
void testModern(String description, WidgetTesterCallback body) =>
    testWidgets(description, (tester) async {
      final before = AppLook.current;
      AppLook.current = AppLook.modern;
      try {
        await body(tester);
      } finally {
        AppLook.current = before;
      }
    });
