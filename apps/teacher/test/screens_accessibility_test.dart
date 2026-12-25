import 'package:flutter_test/flutter_test.dart';
import 'package:school_ui/testing.dart';

import 'home_screens_test.dart' hide main;

void main() {
  setUpAll(loadUiFont);

  appTest('كل شاشة: لا فيض، وكل زر بحجم الإصبع وله اسم', (tester) async {
    await openTeacher(tester);
    await checkScreens(
      tester,
      tabs: const ['/home', '/groups', '/requests', '/payout', '/account'],
      paths: const [
        '/groups/g1',
        '/groups/g1/files',
        '/groups/g1/files/new',
        '/groups/g1/grades',
        '/groups/g1/grades/edit',
        '/requests/new',
        '/my-qr',
        '/my-attendance',
        '/chat',
        '/chat/new',
        '/notifications',
        '/assistant',
        '/help',
      ],
    );
  });
}
