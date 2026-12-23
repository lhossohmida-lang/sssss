import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_assistant/school_assistant.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

AuthSession _owner() => AuthSession(
  const AccountRecord(
    id: 'owner-1',
    email: 'owner@school.local',
    role: UserRole.owner,
  ),
);

AuthSession _worker(Set<PermissionModule> views) {
  var permissions = WorkerPermissions.none;
  for (final module in views) {
    permissions = permissions.withAction(
      module,
      PermissionAction.view,
      allowed: true,
    );
  }
  return AuthSession(
    AccountRecord(
      id: 'worker-1',
      email: 'worker@school.local',
      role: UserRole.worker,
      permissions: permissions,
    ),
  );
}

void main() {
  group('فهم السؤال', () {
    String? describe(String question) {
      final asked = QuickQuestion.parse(question);
      if (asked == null) return null;
      return [
        asked.topic.name,
        if (asked.period != null) asked.period!.name,
        if (asked.names) 'names',
      ].join(' ');
    }

    test('العربية والدارجة وكلام الميكروفون', () {
      const cases = {
        'كم تلميذاً عندنا؟': 'students',
        'شحال من تلميذ عندي': 'students',
        'اسمع قداه أنت تلاميذ كاين لهنا عندي': 'students',
        'قداش عندنا من تلاميذ في المدرسة': 'students',
        'عدد التلاميذ': 'students',
        'عدد التلاميذ المسجلين الآن': 'students',
        'كم أستاذاً لدينا؟': 'teachers',
        'شحال من عامل عندنا': 'workers',
        'كم فوجاً عندنا؟': 'groups',
        'كم حصة اليوم؟': 'sessions today',
        'شحال قبضنا اليوم؟': 'received today',
        'شحال قبضنا ليوم من الدراهم': 'received today',
        'شحال دخلنا البارح': 'received yesterday',
        'المقبوضات هذا الشهر': 'received month',
        'شحال قبضنا': 'received',
        'من غاب اليوم؟': 'absent today names',
        'شكون غايب اليوم': 'absent today names',
        'شحال من تلميذ غايب اليوم': 'absent today',
        'الغيابات اليوم': 'absent today',
        'شحال حضرو اليوم': 'present today',
        'كم الديون؟': 'dues',
        'مجموع المستحقات': 'dues',
        "Combien d'élèves ?": 'students',
        "Qui est absent aujourd'hui ?": 'absent today names',
      };
      for (final MapEntry(key: question, value: expected) in cases.entries) {
        expect(describe(question), expected, reason: question);
      }
    });

    test('ما فيه كلمة لا تُعرف يذهب إلى النموذج: لا جواب عن سؤال آخر', () {
      for (final question in [
        'كم تلميذاً في الرياضيات؟', // مادة
        'شحال من تلميذ في الفوج 3', // فوج بعينه
        'كم تلميذاً في السنة ٣؟', // رقم مشرقي
        'كم تلميذاً جديداً هذا الشهر؟', // عدد في فترة
        'كم تلميذاً لم يدفع؟', // نفي
        'شحال من تلميذ ما خلصش', // نفي بالدارجة
        'هل غاب أمين اليوم؟', // اسم
        'من غاب البارح؟', // يوم آخر
        'كم أستاذ هنا الآن؟', // من هو حاضر لا كم في السجل
        'شحال من تلميذ راه لهنا دوك',
        'شحال من خدامين راهم لهنا دروك',
        'شحال قبضت أنا اليوم', // ما قبضه السائل وحده
        'كم غياباً هذا الشهر؟',
        'شحال قبضنا من التلاميذ اليوم', // موضوعان
        'شحال قبضنا اليوم والبارح', // فترتان
        'كم قبضنا في نوفمبر؟',
        'شحال خلصو الأساتذة',
        'ديون العمال', // سلف العمال لا مستحقات التلاميذ
        'شكون هم التلاميذ', // قائمة
        'التلاميذ', // ليس سؤالاً
        'اسمع قدها انت الميت كاين لهنا عندي', // سمعه الميكروفون خطأً
        'كيف أضيف تلميذاً؟',
        'اليوم',
        '؟',
        '',
      ]) {
        expect(describe(question), isNull, reason: question);
      }
    });
  });

  group('الجواب من قاعدة الجهاز', () {
    late AppDatabase db;
    late SyncWriter writer;
    final now = DateTime(2026, 11, 14, 10);
    final today = DateKey.of(now);

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      writer = SyncWriter(
        db,
        actor: () => const Actor(userId: 'owner-1', userName: 'المدير'),
      );
      await PerfDataGenerator(
        db,
        spec: const PerfDataSpec(
          students: 60,
          groups: 4,
          weeks: 4,
          smsMessages: 1,
          teachers: 3,
          rooms: 2,
          subjects: 2,
          enrolmentsPerStudent: 1,
        ),
      ).generate();
    });

    tearDown(() => db.close());

    Future<String?> ask(String question, {AuthSession? as}) =>
        const QuickAnswers().answer(
          AssistantContext(
            db: db,
            writer: writer,
            session: as ?? _owner(),
            now: now,
          ),
          question,
        );

    /// يجعل حصة مولَّدة لها حضور حصةَ اليوم، ويعيد معرّفها.
    Future<String> sessionToday() async {
      final id =
          (await db
                  .customSelect(
                    'SELECT session_id AS id FROM attendance '
                    "WHERE status = 'absent' LIMIT 1",
                  )
                  .getSingle())
              .read<String>('id');
      await db.customStatement('DELETE FROM sessions WHERE date = ?', [today]);
      await db.customStatement('UPDATE sessions SET date = ? WHERE id = ?', [
        today,
        id,
      ]);
      return id;
    }

    test('الأعداد كما في لوحة التحكم', () async {
      final stats = await DashboardQueries(db, writer).load(now: now);
      expect(
        await ask('شحال من تلميذ عندنا'),
        'عدد التلاميذ المسجَّلين: ${stats.students}.',
      );
      expect(stats.students, 60);
      expect(await ask('كم أستاذاً عندنا؟'), 'عدد الأساتذة المسجَّلين: 3.');
      expect(
        await ask('كم فوجاً عندنا؟'),
        'عدد الأفواج النشطة: ${stats.activeGroups}.',
      );
      expect(
        await ask('كم الديون؟'),
        stats.duesStudents == 0
            ? 'لا مستحقات على التلاميذ الآن.'
            : 'المستحقات على التلاميذ الآن: ${Money.format(stats.duesTotal)}، '
                  'على ${stats.duesStudents} تلميذ.',
      );
    });

    test('ضيف الحصة الواحدة لا يُعدّ من التلاميذ', () async {
      await db.customStatement(
        'UPDATE students SET single_use = 1 '
        'WHERE id IN (SELECT id FROM students LIMIT 7)',
      );
      final stats = await DashboardQueries(db, writer).load(now: now);
      expect(stats.students, 53);
      expect(await ask('كم تلميذاً عندنا؟'), 'عدد التلاميذ المسجَّلين: 53.');
    });

    test('الغائب برخصة يُذكر وحده ولا يُحسب مع الغائبين', () async {
      final id = await sessionToday();
      final names = [
        for (final row
            in await db
                .customSelect(
                  "SELECT s.first_name || ' ' || s.last_name AS name, a.id "
                  'FROM attendance a JOIN students s ON s.id = a.student_id '
                  "WHERE a.session_id = ? AND a.status = 'absent' "
                  'AND a.deleted_at IS NULL ORDER BY a.id',
                  variables: [Variable(id)],
                )
                .get())
          (row.read<String>('id'), row.read<String>('name')),
      ];
      await db.customStatement(
        "UPDATE attendance SET status = 'excused' WHERE id = ?",
        [names.first.$1],
      );
      if (names.length > 1) {
        final reply = (await ask('من غاب اليوم؟'))!.split('\n');
        expect(reply[0], startsWith('الغائبون اليوم: ${names.length - 1} '));
        expect(reply[1], 'وغائب برخصة: 1.');
        expect(reply.last, '• ${names.first.$2} (برخصة)');
      }
      await db.customStatement(
        "UPDATE attendance SET status = 'excused' "
        "WHERE session_id = ? AND status = 'absent'",
        [id],
      );
      expect(
        await ask('شحال غايب اليوم'),
        'لا غائب بلا رخصة اليوم حتى الآن.\nوغائب برخصة: ${names.length}.',
      );
    });

    test('المقبوضات: اليوم والشهر كما في لوحة التحكم، وأمس وحده', () async {
      final stamps = await db
          .customSelect('SELECT id FROM payments ORDER BY id LIMIT 3')
          .get();
      Future<void> pay(int index, DateTime at, int amount) =>
          db.customStatement(
            'UPDATE payments SET created_at = ?, amount = ? WHERE id = ?',
            [
              at.toUtc().millisecondsSinceEpoch,
              amount,
              stamps[index].read<String>('id'),
            ],
          );
      await db.customStatement('UPDATE payments SET created_at = 1');
      await pay(0, now, 2500);
      await pay(1, now.subtract(const Duration(days: 1)), 1000);
      await pay(2, DateTime(2026, 10, 30), 700);

      final stats = await DashboardQueries(db, writer).load(now: now);
      expect((stats.receivedToday, stats.receivedMonth), (2500, 3500));
      expect(
        await ask('شحال قبضنا اليوم'),
        'مقبوضات الأفواج اليوم: ${Money.format(2500)}.',
      );
      expect(
        await ask('شحال قبضنا البارح'),
        'مقبوضات الأفواج أمس: ${Money.format(1000)}.',
      );
      expect(
        await ask('شحال قبضنا'),
        'مقبوضات الأفواج اليوم: ${Money.format(2500)}.\n'
        'مقبوضات الأفواج هذا الشهر: ${Money.format(3500)}.',
      );
    });

    test('من غاب اليوم: الأسماء والعدد، ومن له غيابان تلميذ واحد', () async {
      expect(await ask('من غاب اليوم؟'), 'لا غياب مسجَّل اليوم حتى الآن.');
      final id = await sessionToday();
      final absent = await db
          .customSelect(
            "SELECT s.first_name || ' ' || s.last_name AS name "
            'FROM attendance a JOIN students s ON s.id = a.student_id '
            "WHERE a.session_id = ? AND a.status = 'absent' "
            'AND a.deleted_at IS NULL',
            variables: [Variable(id)],
          )
          .get();
      final reply = await ask('شكون غايب اليوم');
      final lines = reply!.split('\n');
      expect(
        lines.first,
        'الغائبون اليوم: ${absent.length} تلميذ، '
        'في ${absent.length} تسجيل غياب.',
      );
      expect(lines.skip(1).toSet(), {
        for (final row in absent) '• ${row.read<String>('name')}',
      });
      // العدد وحده لا يذكر أسماء.
      expect(await ask('شحال من تلميذ غايب اليوم'), lines.first);
    });

    test('كل رقم بصلاحيته، والأستاذ والوليّ إلى النموذج', () async {
      final students = _worker({PermissionModule.students});
      expect(await ask('كم تلميذاً عندنا؟', as: students), isNotNull);
      expect(await ask('شحال قبضنا اليوم', as: students), isNull);
      expect(await ask('من غاب اليوم؟', as: students), isNull);
      expect(await ask('كم الديون؟', as: students), isNull);

      // يرى الحضور ولا يرى التلاميذ: العدد دون الأسماء.
      final attendance = _worker({PermissionModule.attendance});
      await sessionToday();
      expect(await ask('شحال غايب اليوم', as: attendance), isNotNull);
      expect(await ask('من غاب اليوم؟', as: attendance), isNull);

      for (final role in [UserRole.teacher, UserRole.parent]) {
        final session = AuthSession(
          AccountRecord(id: 'x', email: 'x@school.local', role: role),
        );
        expect(await ask('كم تلميذاً عندنا؟', as: session), isNull);
        expect(QuickAnswers.suggestionsFor(session), isEmpty);
      }
      expect(QuickAnswers.suggestionsFor(students), ['كم تلميذاً عندنا؟']);
      expect(QuickAnswers.suggestionsFor(_owner()), hasLength(3));
    });

    test('كل سؤال معروض يجيب عنه التطبيق وحده', () async {
      for (final question in QuickAnswers.suggestionsFor(_owner())) {
        expect(await ask(question), isNotNull, reason: question);
      }
    });

    test('رقم ناقص لا يُعطى: رسوم الأقسام والفعاليات', () async {
      Future<void> insert(String table, Map<String, Object?> values) =>
          db.customStatement(
            'INSERT INTO $table (${values.keys.join(', ')}) '
            'VALUES (${List.filled(values.length, '?').join(', ')})',
            values.values.toList(),
          );
      await db.customStatement('PRAGMA foreign_keys = OFF');
      final student =
          (await db.customSelect('SELECT id FROM students LIMIT 1').getSingle())
              .read<String>('id');
      await insert('class_fee_periods', {
        'id': 'fee-1',
        'created_at': 1,
        'updated_at': 1,
        'class_id': 'class-1',
        'student_id': student,
        'from_date': '2026-11-01',
        'to_date': '2026-11-30',
        'amount': 9000,
        'due_amount': 9000,
      });
      await insert('class_fee_payments', {
        'id': 'pay-1',
        'created_at': 1,
        'updated_at': 1,
        'fee_id': 'fee-1',
        'student_id': student,
        'amount': 4000,
        'receipt_number': 'A-C1',
        'paid_at': now.toUtc().millisecondsSinceEpoch,
        'paid_by': 'owner-1',
      });
      await db.customStatement('UPDATE payments SET created_at = 1');

      expect(
        await ask('شحال قبضنا اليوم'),
        'المقبوضات اليوم: ${Money.format(4000)}.\n'
        '• الأفواج: ${Money.format(0)}\n'
        '• الأقسام: ${Money.format(4000)}',
      );
      // من لا يرى الأقسام لا يُعطى مجموعاً ناقصاً، والمستحقات صار لها حساب آخر.
      final cashier = _worker({PermissionModule.payments});
      expect(await ask('شحال قبضنا اليوم', as: cashier), isNull);
      expect(await ask('كم الديون؟'), isNull);
    });
  });
}
