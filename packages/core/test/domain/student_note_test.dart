import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// ملاحظات الأساتذة لأولياء الأمور (§4.16).
void main() {
  late TestEnv env;
  late StudentNoteService notes;
  late String classId;

  setUp(() async {
    env = TestEnv();
    env.time = DateTime(2026, 12, 12, 10).millisecondsSinceEpoch;
    notes = StudentNoteService(env.db, env.writer);
    await env.subject();
    await env.teacher(id: 't1');
    await env.teacher(id: 't2');
    await env.teacher(id: 't3');
    for (final id in ['s1', 's2', 's3']) {
      await env.student(id: id);
    }
    // t1 يدرّس s1 في فوج، وt2 يدرّس s2 في قسم، ولا أحد يدرّس s3.
    await env.group(teacherId: 't1');
    await env.enroll(id: 'gs1', studentId: 's1');
    await env.db
        .into(env.db.levels)
        .insert(
          LevelsCompanion.insert(
            id: 'l1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 1,
          ),
        );
    final classes = ClassService(env.db, env.writer, ScheduleService(env.db));
    classId = await classes.create(levelId: 'l1', name: 'أ');
    await classes.addPeriod(
      classId: classId,
      weekday: DateTime.sunday,
      startMinutes: 480,
      endMinutes: 540,
      subjectId: 'sub',
      teacherId: 't2',
    );
    await classes.addStudent(classId, 's2');
  });

  tearDown(() => env.close());

  test(
    'الأستاذ يكتب عن تلميذ يدرّسه (فوجاً أو قسماً) ولا يكتب عن غيره',
    () async {
      final first = await notes.add(
        teacherId: 't1',
        studentId: 's1',
        kind: StudentNoteKind.praise,
        body: '  مشاركة ممتازة  ',
        groupId: 'g1',
      );
      await notes.add(
        teacherId: 't2',
        studentId: 's2',
        kind: StudentNoteKind.homework,
        body: 'لم يُحضر الواجب',
        classId: classId,
      );
      await expectLater(
        notes.add(
          teacherId: 't1',
          studentId: 's3',
          kind: StudentNoteKind.other,
          body: 'ليس تلميذي',
        ),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        notes.add(
          teacherId: 't3',
          studentId: 's2',
          kind: StudentNoteKind.other,
          body: 'ليس تلميذي',
        ),
        throwsA(isA<ValidationException>()),
      );
      await expectLater(
        notes.add(
          teacherId: 't1',
          studentId: 's1',
          kind: StudentNoteKind.other,
          body: 'ا' * 501,
        ),
        throwsA(isA<ValidationException>()),
      );
      final mine = await notes.watchForStudent('s1').first;
      expect(mine.single.id, first);
      expect(mine.single.row.body, 'مشاركة ممتازة');
      expect(mine.single.teacherName, isNotEmpty);
      final inClass = await notes.watchForStudent('s2').first;
      expect(inClass.single.context, '1 متوسط - أ');
      expect((await notes.watchByTeacher('t1').first), hasLength(1));
    },
  );

  test('الحد اليومي 25 ملاحظة للأستاذ، ويعود في اليوم التالي', () async {
    for (var i = 0; i < StudentNoteService.dailyLimit; i++) {
      await notes.add(
        teacherId: 't1',
        studentId: 's1',
        kind: StudentNoteKind.study,
        body: 'ملاحظة $i',
      );
    }
    await expectLater(
      notes.add(
        teacherId: 't1',
        studentId: 's1',
        kind: StudentNoteKind.study,
        body: 'زائدة',
      ),
      throwsA(isA<ValidationException>()),
    );
    env.time = DateTime(2026, 12, 13, 9).millisecondsSinceEpoch;
    await notes.add(
      teacherId: 't1',
      studentId: 's1',
      kind: StudentNoteKind.study,
      body: 'يوم جديد',
    );
  });

  test('غير المقروء، والإخفاء يُخفيها عن الوليّ ويلغي رسالتها', () async {
    final id = await notes.add(
      teacherId: 't1',
      studentId: 's1',
      kind: StudentNoteKind.behavior,
      body: 'كثير الكلام في الحصة',
    );
    expect(await notes.watchUnread('s1').first, 1);
    final sms = SmsEventService(env.db, env.writer);
    final now = DateTime.fromMillisecondsSinceEpoch(env.time);
    expect(await sms.teacherNotesDue(now), 1);
    expect(await sms.teacherNotesDue(now), 0, reason: 'مرة واحدة');
    final queued = await env.db.select(env.db.smsQueue).getSingle();
    expect(queued.kind, SmsTemplateKeys.teacherNote);
    expect(queued.message, contains('كثير الكلام'));
    expect(queued.status, SmsStatus.pending.code);

    await notes.hide(id);
    expect(await notes.watchForStudent('s1').first, isEmpty);
    expect(await notes.watchUnread('s1').first, 0);
    expect((await notes.watchAll().first).single.hidden, isTrue);
    final cancelled = await env.db.select(env.db.smsQueue).getSingle();
    expect(cancelled.status, SmsStatus.cancelled.code);

    await notes.unhide(id);
    expect(await notes.markAllRead('s1'), 1);
    expect(await notes.watchUnread('s1').first, 0);
    expect((await notes.watchForStudent('s1').first).single.read, isTrue);

    await notes.remove(id);
    expect(await notes.watchAll().first, isEmpty);
    expect(await notes.watchForStudent('s1').first, isEmpty);
  });

  test('الملاحظة القديمة (أكثر من 48 ساعة) والمخفية لا تُرسل', () async {
    await notes.add(
      teacherId: 't1',
      studentId: 's1',
      kind: StudentNoteKind.study,
      body: 'قديمة',
    );
    final hidden = await notes.add(
      teacherId: 't1',
      studentId: 's1',
      kind: StudentNoteKind.study,
      body: 'مخفية',
    );
    await notes.hide(hidden);
    final later = DateTime.fromMillisecondsSinceEpoch(env.time)
        .add(const Duration(hours: 49));
    expect(await SmsEventService(env.db, env.writer).teacherNotesDue(later), 0);
  });
}
