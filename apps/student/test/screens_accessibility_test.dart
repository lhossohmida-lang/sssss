import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/testing.dart';

import 'home_test.dart' hide main;

void main() {
  setUpAll(loadUiFont);

  appTest('كل شاشة: لا فيض، وكل زر بحجم الإصبع وله اسم', (tester) async {
    await openParent(tester);
    await checkScreens(
      tester,
      tabs: const [
        '/home',
        '/attendance',
        '/schedule',
        '/payments',
        '/account',
      ],
      paths: const [
        '/qr',
        '/explore',
        '/events',
        '/notes',
        '/subjects/g1',
        '/chat',
        '/notifications',
        '/assistant',
        '/help',
      ],
    );
  });
}
