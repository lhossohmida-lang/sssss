import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/src/shell/private_error_log.dart';

void main() {
  test('سجل الجهاز بلا هواتف ولا كلمات سر، ومكان الخطأ يبقى', () {
    final written = <String?>[];
    final originalPrint = debugPrint;
    final originalError = PlatformDispatcher.instance.onError;
    addTearDown(() {
      debugPrint = originalPrint;
      PlatformDispatcher.instance.onError = originalError;
    });
    debugPrint = (message, {wrapWidth}) => written.add(message);

    installPrivateErrorLog();
    debugPrint('تعذّر الإرسال إلى 0550123456');
    debugPrint(null);
    final handled = PlatformDispatcher.instance.onError!(
      StateError('password=Abc-12345 من 0661234567'),
      StackTrace.fromString('#0 main (package:school/main.dart:1:1)'),
    );

    expect(handled, isTrue);
    expect(written, hasLength(3));
    expect(written[0], 'تعذّر الإرسال إلى …');
    expect(written[1], isNull);
    expect(written[2], contains('school-uncaught: Bad state: password=…'));
    expect(written[2], contains('package:school/main.dart:1:1'));
    expect(written.join(), isNot(contains('Abc-12345')));
    expect(written.join(), isNot(contains('0661234567')));
  });
}
