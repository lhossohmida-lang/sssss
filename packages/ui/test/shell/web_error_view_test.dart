import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/src/shell/web_error_view.dart';

void main() {
  testWidgets('a failure shows its message and the failing provider', (
    tester,
  ) async {
    WebFailureLog.record('provider: exampleProvider\nUnsupported operation');
    await tester.pumpWidget(
      WebErrorView(
        details: FlutterErrorDetails(
          exception: UnsupportedError('Platform._operatingSystem'),
          stack: StackTrace.current,
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final report = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(report.data, contains('Platform._operatingSystem'));
    expect(report.data, contains('exampleProvider'));
  });

  testWidgets('لقطة شاشة الخطأ لا تحمل هواتف الناس ولا قيم الصف', (
    tester,
  ) async {
    const failure =
        'SqliteException(1299): NOT NULL constraint failed: students.first_name\n'
        '  Causing statement: INSERT INTO "students" VALUES (?, ?), '
        'parameters: s1, 0550123456';
    WebFailureLog.record('provider: exampleProvider\n$failure');
    await tester.pumpWidget(
      WebErrorView(
        details: FlutterErrorDetails(
          exception: StateError('تعذّر الاتصال بـ0661234567'),
          stack: StackTrace.current,
        ),
      ),
    );
    final report = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(report, contains('students.first_name'));
    expect(report, contains('تعذّر الاتصال'));
    expect(report, isNot(contains('0550123456')));
    expect(report, isNot(contains('0661234567')));
  });
}
