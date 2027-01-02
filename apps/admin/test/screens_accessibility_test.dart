import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/testing.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'payments_screens_test.dart' hide main;

void main() {
  setUpAll(loadUiFont);

  appTest('كل شاشة: لا فيض، وكل زر بحجم الإصبع وله اسم', (tester) async {
    final runtime = await openPayments(
      tester,
      provisioner: FakeAccountProvisioner(),
    );
    final group = await runDb(
      tester,
      () => runtime.db.select(runtime.db.groups).getSingle(),
    );
    await checkScreens(
      tester,
      tabs: const ['/dashboard', '/students', '/groups', '/payments', '/more'],
      paths: [
        '/students/s1',
        '/students/new',
        '/groups/${group.id}',
        for (final path in _paths) path,
        AppRoutes.account,
      ],
    );
  });
}

const _paths = [
  '/groups/new',
  '/payments/new',
  '/dues',
  '/expenses',
  '/statistics',
  '/monthly-report',
  '/teachers',
  '/teachers/t1',
  '/workers',
  '/workers/new',
  '/schedule',
  '/attendance',
  '/contacts',
  '/sms',
  '/settings',
  '/settings/printing',
  '/fees',
  '/waiting',
  '/transport',
  '/guardians',
  '/audit',
  '/payouts',
  '/subjects',
  '/rooms',
  '/activities',
  '/events/new',
  '/requests',
  '/bulk/students',
  '/groups/review',
  '/scanner',
  '/notes',
  '/join-requests',
  '/drive',
  '/remote-help',
];
