import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import 'groups_screens_test.dart' hide main;

/// طلب وليّ لابنه في الرياضيات (له فوج)، وطلب زائر، ثم يفتح «طلبات التسجيل».
Future<AppRuntime> openJoinRequests(WidgetTester tester) async {
  final runtime = await openGroups(tester);
  final db = runtime.db;
  await runDb(tester, () async {
    final cycles = CycleService(db, runtime.writer);
    final inTwoDays = DateKey.of(DateTime.now().add(const Duration(days: 2)));
    await GroupService(db, runtime.writer, ScheduleService(db), cycles).create(
      subjectId: 'math',
      teacherId: 't1',
      roomId: 'r1',
      slots: [
        GroupSlotInput(
          weekday: DateKey.weekday(inTwoDays),
          startMinutes: 600,
          endMinutes: 690,
        ),
      ],
      startDate: inTwoDays,
    );
    await db.customStatement(
      'INSERT INTO students (id, created_at, updated_at, first_name, last_name, '
      "parent_phone, qr_code) VALUES ('s1', 1, 1, 'نور', 'بن علي', "
      "'0550000001', 'S-s1')",
    );
    await db.customStatement(
      'INSERT INTO parents (id, created_at, updated_at, phone, email, name, '
      "is_guardian) VALUES ('dad', 1, 1, '0550000001', 'dad@x.y', 'أبو نور', 1)",
    );
    await JoinRequestService(
      db,
      runtime.writer,
    ).requestForChild(parentId: 'dad', studentId: 's1', subjectId: 'math');
    await db.customStatement(
      'INSERT INTO join_requests (id, created_at, updated_at, source, '
      'subject_id, contact_name, phone, note, status) VALUES '
      "('v1', 1, 1, 'visitor', 'math', 'زائر كريم', '0661000000', '', 'pending')",
    );
  });
  await tester.pumpAndSettle();
  await openMoreEntry(tester, 'طلبات التسجيل');
  return runtime;
}

void main() {
  appTest('المدير يضع ابن الطلب في فوج، ويغلق طلب الزائر', (tester) async {
    final runtime = await openJoinRequests(tester);
    expect(find.text('نور بن علي'), findsOneWidget);
    expect(find.text('زائر كريم'), findsOneWidget);
    expect(find.text('0661000000'), findsOneWidget);

    await tester.tap(find.text('وضعه في فوج'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('فوج نشط'));
    await tester.pumpAndSettle();
    final enrolments = await tester.runAsync(
      () => runtime.db.select(runtime.db.groupStudents).get(),
    );
    expect(enrolments!.single.studentId, 's1');

    await tester.scrollUntilVisible(
      find.text('تم الاتصال'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تم الاتصال').last);
    await tester.pumpAndSettle();
    final statuses = await tester.runAsync(
      () => runtime.db.select(runtime.db.joinRequests).get(),
    );
    expect(statuses!.map((r) => r.status), everyElement(JoinStatus.accepted));

    // ما بُتّ فيه يُحذف من القائمة.
    await tester.scrollUntilVisible(
      find.text('حذف').first,
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('حذف').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ClayButton, 'حذف'));
    await tester.pumpAndSettle();
    final left = await tester.runAsync(
      () => runtime.db.select(runtime.db.joinRequests).get(),
    );
    expect(left!.where((r) => r.deletedAt != null), hasLength(1));
  });
}
