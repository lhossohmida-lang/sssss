import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import '../support/fixtures.dart';

void main() {
  late TestEnv env;
  late GroupSetupService setup;
  late PaymentService payments;
  late SheetImportService service;

  // الفوج يدرس الثلاثاء (2) والسبت (6) من 10:00 إلى 11:30، ودورته 8 حصص بسعر 2000.
  // اليوم الأربعاء 2026-11-18.
  final now = DateTime(2026, 11, 18, 9);
  const settings = SchoolSettings(registrationFee: 500);
  const dates = ['2026-11-10', '2026-11-14', '2026-11-17', '2026-11-21'];
  const p = SheetMark.present;
  const a = SheetMark.absent;
  const n = SheetMark.none;

  setUp(() async {
    env = TestEnv();
    final dues = DuesService(env.db, env.writer);
    final cycles = CycleService(env.db, env.writer);
    payments = PaymentService(
      env.db,
      env.writer,
      dues,
      DeviceInfoStore(env.db, random: Random(3)),
    );
    final registration = RegistrationService(
      env.db,
      env.writer,
      accounts: AccountService(env.db, env.writer, FakeAccountProvisioner()),
      enrolments: EnrolmentService(env.db, env.writer, dues, cycles),
      dues: dues,
    );
    setup = GroupSetupService(
      env.db,
      () => registration,
      payments,
      dues,
      cycles,
      clock: () => now,
    );
    service = SheetImportService(
      groupSetup: setup,
      payments: payments,
      pastSessions: PastSessionsService(
        env.db,
        env.writer,
        cycles,
        AttendanceService(env.db, env.writer, cycles, dues),
      ),
    );
    await env.subject();
    await env.teacher();
    await env.group();
    await env.slot(id: 'sl-tue', weekday: 2);
    await env.slot(id: 'sl-sat', weekday: 6);
    await cycles.topUp('g1', fromDate: '2026-11-18');
  });
  tearDown(() => env.close());

  SheetReading sheet(List<SheetStudent> students) =>
      SheetReading(dates: dates, students: students);

  const ahmed = SheetStudent(
    firstName: 'أحمد',
    lastName: 'بلقاسم',
    phone: '0550123456',
    marks: [p, p, a, n],
    registrationPaid: true,
    paidSessions: 2,
  );
  const sara = SheetStudent(
    firstName: 'سارة',
    lastName: 'مراد',
    phone: '0661234567',
    marks: [n, p, p, n],
    transport: true,
    transportPrice: 1500,
  );

  group('أوراق فوج واحد في أكثر من صورة', () {
    test('تُجمع بتواريخها وخاناتها، والسطر المكرر مرة واحدة', () {
      const second = SheetReading(
        dates: ['2026-11-07', '2026-11-14', '2026-11-24'],
        students: [
          sara,
          SheetStudent(
            firstName: 'منى',
            lastName: 'حداد',
            phone: '',
            marks: [a, p, n],
          ),
        ],
        teacher: 'كمال',
      );
      final merged = sheet([ahmed, sara]).merge(second);
      expect(merged.teacher, 'كمال');
      expect(merged.dates, [
        '2026-11-07',
        '2026-11-10',
        '2026-11-14',
        '2026-11-17',
        '2026-11-21',
        '2026-11-24',
      ]);
      expect(merged.students.map((s) => s.firstName), ['أحمد', 'سارة', 'منى']);
      expect(merged.students.first.marks, [n, p, p, a, n, n]);
      expect(merged.students.last.marks, [a, n, p, n, n, n]);
      expect(merged.students.first.paidSessions, 2);
    });

    SheetReading photo(
      List<String> dates,
      List<SheetMark> marks, {
      String phone = '0550111222',
      int paid = 0,
      String first = 'أحمد',
    }) => SheetReading(
      dates: dates,
      students: [
        SheetStudent(
          firstName: first,
          lastName: 'بن علي',
          phone: phone,
          marks: marks,
          paidSessions: paid,
        ),
      ],
    );

    test('ورقة ثانية للتلاميذ أنفسهم بتواريخ لاحقة: تُجمع خاناتهم وحصصهم', () {
      for (final phone in ['0550111222', '']) {
        final all = photo(
          ['2026-11-07', '2026-11-10'],
          [p, a],
          paid: 2,
          phone: phone,
        ).merge(photo(['2026-11-14', '2026-11-17'], [p, p], paid: 1));
        expect(all.students, hasLength(1));
        expect(all.students.single.marks, [p, a, p, p]);
        expect(all.students.single.paidSessions, 3);
        expect(all.students.single.phone, '0550111222');
      }
    });

    test('الورقة نفسها مصوَّرة مرتين: لا تُضاعف الحصص المدفوعة', () {
      final all = photo(
        ['2026-11-07'],
        [n],
        paid: 4,
      ).merge(photo(['2026-11-07'], [p], paid: 4));
      expect(all.students.single.marks, [p]);
      expect(all.students.single.paidSessions, 4);
    });

    test('اسم متكرر بلا هاتف لا يُجمع مع غيره', () {
      final twice = SheetReading(
        dates: const ['2026-11-07'],
        students: [
          ...photo(['2026-11-07'], [p], phone: '').students,
          ...photo(['2026-11-07'], [a], phone: '').students,
        ],
      );
      final all = twice.merge(photo(['2026-11-14'], [p], phone: ''));
      expect(all.students, hasLength(3));
    });

    test('صفحات أكثر من حدّ الصورة الواحدة تُدخل كلها', () async {
      SheetReading page(int from) => SheetReading(
        dates: const ['2026-11-14'],
        students: [
          for (var i = from; i < from + SheetReading.photoLimit; i++)
            SheetStudent(
              firstName: 'تلميذ',
              lastName: 'رقم $i',
              phone: '',
              marks: [i.isEven ? p : a],
            ),
        ],
      );
      expect(page(0).mayBeCut, isTrue);
      expect(sheet([ahmed]).mayBeCut, isFalse);
      final all = page(0).merge(page(80)).merge(page(160)).merge(page(240));
      expect(all.students, hasLength(320));
      final result = await service.apply(
        'g1',
        all,
        settings: settings,
        now: now,
      );
      expect(result.failed, isEmpty);
      expect(result.added, hasLength(320));
      expect(result.sessions, 1);
      expect(await setup.students('g1'), hasLength(320));
    });
  });

  test(
    'فوج فارغ: التلاميذ ودفعاتهم وحقوق التسجيل والنقل والحصص الماضية بحضورها',
    () async {
      final result = await service.apply(
        'g1',
        sheet([ahmed, sara]),
        settings: settings,
        now: now,
      );

      expect(result.failed, isEmpty);
      expect(result.added, hasLength(2));
      expect(result.sessions, 3, reason: 'عمود 21 فارغ: لم ينعقد');
      expect(result.sessionsError, isNull);
      expect(
        result.payments.map((p) => (p.type, p.amount)),
        unorderedEquals([
          (PaymentType.month.code, 500),
          (PaymentType.registrationFee.code, 500),
        ]),
        reason: 'حصتان مدفوعتان من 8 بسعر 2000، وحقوق تسجيل أحمد وحده',
      );

      final students = await env.db.select(env.db.students).get();
      final saraRow = students.singleWhere((s) => s.firstName == 'سارة');
      expect(saraRow.usesTransport, isTrue);
      expect(saraRow.transportPrice, 1500);

      final sessions = await (env.db.select(
        env.db.sessions,
      )..where((s) => s.closedAt.isNotNull())).get();
      expect(sessions.map((s) => s.date).toList()..sort(), dates.take(3));
      final marks = await env.db.select(env.db.attendance).get();
      final ahmedId = result.added.first.student.id;
      final saraId = saraRow.id;
      expect(marks.where((m) => m.studentId == ahmedId), hasLength(3));
      expect(
        marks.where((m) => m.studentId == saraId),
        hasLength(2),
        reason: 'لم تكن منتسبة في الحصة الأولى',
      );
      expect(
        marks
            .where((m) => m.studentId == ahmedId)
            .where((m) => m.status == AttendanceStatus.absent.code),
        hasLength(1),
      );
    },
  );

  test('الفوج غير الفارغ يُرفض دون كتابة', () async {
    await service.apply('g1', sheet([ahmed]), settings: settings, now: now);
    final before = await env.db.select(env.db.students).get();
    await expectLater(
      service.apply('g1', sheet([sara]), settings: settings, now: now),
      throwsA(isA<ValidationException>()),
    );
    expect(
      await env.db.select(env.db.students).get(),
      hasLength(before.length),
    );
  });

  test('دون إذن استلام المال: يُضاف التلاميذ والحضور بلا دفعات', () async {
    final result = await service.apply(
      'g1',
      sheet([ahmed]),
      settings: settings,
      now: now,
      canPay: false,
    );
    expect(result.payments, isEmpty);
    expect(result.sessions, 3);
  });

  test('تلميذ مجاني: يُضاف معفىً على المدرسة دون دفعة حصص', () async {
    final free = sara.copyWith(
      transport: false,
      paidSessions: 3,
      freeSessions: 2,
      free: true,
    );
    final result = await service.apply(
      'g1',
      sheet([free]),
      settings: settings,
      now: now,
    );
    expect(result.failed, isEmpty);
    expect(result.payments, isEmpty, reason: 'لا حصص مدفوعة للمجاني');
    final link = await env.db.select(env.db.groupStudents).getSingle();
    expect(link.discountType, DiscountType.exempt.code);
  });

  test('المراجعة: اسم ولقب، وهاتف صالح، وسعر نقل مضاعف 10', () {
    final errors = SheetImportService.check(
      sheet([
        ahmed,
        ahmed.copyWith(lastName: ''),
        ahmed.copyWith(phone: '12345'),
        sara.copyWith(transportPrice: 1505),
        // دون هاتف: يُضاف بلا وليّ ولا حساب.
        ahmed.copyWith(firstName: 'كريم', phone: ''),
      ]),
    );
    expect(errors.keys, [1, 2, 3]);
  });

  test('تلميذ دون هاتف في الورقة: يُضاف بلا وليّ ولا حساب', () async {
    final result = await service.apply(
      'g1',
      sheet([ahmed.copyWith(phone: ''), sara]),
      settings: settings,
      now: now,
    );
    expect(result.failed, isEmpty);
    final students = await env.db.select(env.db.students).get();
    final noGuardian = students.singleWhere((s) => s.firstName == 'أحمد');
    expect(noGuardian.parentPhone, '');
    expect(noGuardian.parentAccountId, isNull);
    expect(await env.db.select(env.db.parents).get(), hasLength(1));
  });

  group('SheetReading', () {
    test(
      'من ردّ الدالة: الاسم الأول اسم والباقي لقب، وخانات بطول التواريخ',
      () {
        final reading = SheetReading.fromJson({
          'header': {'teacher': 'بن علي', 'price': 2000},
          'dates': ['2026-11-10', 'bad', '2026-11-14'],
          'students': [
            {
              'name': 'أحمد بن علي',
              'phone': '0550 12 34 56',
              'registration_paid': true,
              'transport_amount': 1500,
              'transport': true,
              'paid_sessions': 2,
              'attendance': ['present', 'absent'],
            },
          ],
        });
        expect(reading.dates, ['2026-11-10', '2026-11-14']);
        final s = reading.students.single;
        expect(
          (s.firstName, s.lastName, s.phone),
          ('أحمد', 'بن علي', '0550123456'),
        );
        expect(s.marks, [SheetMark.present, SheetMark.absent]);
        expect(
          (s.transport, s.transportPrice, s.paidSessions),
          (true, 1500, 2),
        );
        expect(reading.price, 2000);
        expect((s.freeSessions, s.paymentDate, s.free), (0, '', false));
      },
    );

    test('حصص مجانية وتاريخ الدفع، و«مجاني» تلقائياً دون حصص مدفوعة', () {
      final reading = SheetReading.fromJson({
        'dates': ['2026-11-10'],
        'students': [
          {
            'name': 'مجاني تماماً',
            'free_sessions': 2,
            'paid_sessions': 0,
            'payment_date': '10/11',
            'attendance': ['present'],
          },
          {
            'name': 'مختلط الألوان',
            'free_sessions': 1,
            'paid_sessions': 2,
            'payment_date': 'أمس',
            'attendance': ['present'],
          },
        ],
      });
      final [free, mixed] = reading.students;
      expect(
        (free.freeSessions, free.paymentDate, free.free),
        (2, '10/11', true),
      );
      expect(free.mixedShading, isFalse);
      expect(
        (mixed.free, mixed.paymentDate, mixed.mixedShading),
        (false, '', true),
      );
      expect(free.copyWith(free: false).free, isFalse);
    });

    test(
      'DirectorySheetReader يرسل الصورة برمز المدرسة ويترجم الأخطاء',
      () async {
        late http.Request sent;
        var status = 200;
        Object body = {
          'dates': ['2026-11-10'],
          'students': [
            {
              'name': 'أحمد بن علي',
              'phone': '0550123456',
              'attendance': ['present'],
            },
          ],
        };
        final reader = DirectorySheetReader(
          directory: const DirectoryConfig(
            url: 'https://directory.example.co',
            key: 'sb_publishable_dir',
          ),
          schoolUrl: 'https://abcdefghijklmnopqrst.supabase.co/',
          accessToken: () => 'school-jwt',
          client: MockClient((request) async {
            sent = request;
            return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
          }),
        );
        final image = Uint8List.fromList([1, 2, 3]);
        final reading = await reader.read(image, today: '2026-11-18');
        expect(reading.students.single.firstName, 'أحمد');
        expect(
          sent.url.toString(),
          'https://directory.example.co/functions/v1/read-attendance-sheet',
        );
        expect(sent.headers['Authorization'], 'Bearer school-jwt');
        final payload = jsonDecode(sent.body) as Map<String, Object?>;
        expect(
          payload['school_url'],
          'https://abcdefghijklmnopqrst.supabase.co',
        );
        expect(payload['image'], base64Encode(image));
        expect(
          payload.containsKey('sessions'),
          isFalse,
          reason: 'دون عدد حصص الدورة',
        );
        await reader.read(image, today: '2026-11-18', sessions: 8);
        expect(
          (jsonDecode(sent.body) as Map<String, Object?>)['sessions'],
          8,
          reason: 'عدد حصص الدورة يصل إلى القارئ',
        );

        Future<SheetReadFailure> failure() async {
          try {
            await reader.read(image, today: '2026-11-18');
          } on SheetReadException catch (e) {
            return e.failure;
          }
          fail('لم يُرمَ خطأ');
        }

        status = 429;
        body = {'error': 'model_rate_limited'};
        expect(await failure(), SheetReadFailure.busy);
        body = {'error': 'model_daily_quota'};
        expect(await failure(), SheetReadFailure.dailyLimit);
        expect(
          SheetReadFailure.dailyLimit.message,
          'بلغت قراءة الأوراق حدّها لهذا اليوم. أعد المحاولة غداً أو أدخل التلاميذ يدوياً.',
        );
        status = 502;
        body = {'error': 'model_bad_response'};
        expect(await failure(), SheetReadFailure.unreadable);
        status = 403;
        body = {'error': 'forbidden'};
        expect(await failure(), SheetReadFailure.denied);
        status = 200;
        body = {'dates': <String>[], 'students': <Object>[]};
        expect(await failure(), SheetReadFailure.unreadable);
      },
    );
  });
}
