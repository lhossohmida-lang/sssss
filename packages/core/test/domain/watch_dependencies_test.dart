import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

/// كثير من شاشات التطبيق تراقب `SELECT 1` مع قائمة `readsFrom` مكتوبة باليد، ثم
/// تعيد بناء النتيجة كاملة. إن نسيت القائمة جدولاً تقرأه دالة البناء، بقيت الشاشة
/// على قيمة قديمة حتى يتغير جدول آخر (مثال حقيقي: لون خانة الضيف في شبكة الفوج).
///
/// هذا الاختبار يسجّل كل جدول تقرؤه أول نتيجة لكل مراقبة، ثم يعلن تغييراً في كل
/// جدول منها على حدة، ويتأكد أن المراقبة تعيد الحساب. أي جدول لا يوقظها يُعد
/// خطأً، إلا ما في [_ignored] مع سببه.
void main() {
  late _Recorder recorder;
  late AppDatabase db;
  late SyncWriter writer;

  setUpAll(() async {
    recorder = _Recorder();
    db = AppDatabase(NativeDatabase.memory().interceptWith(recorder));
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'perf-owner', userName: 'المدير'),
    );
    await PerfDataGenerator(
      db,
      spec: const PerfDataSpec(
        students: 60,
        groups: 5,
        teachers: 2,
        rooms: 4,
        smsMessages: 0,
      ),
    ).generate();
  });

  tearDownAll(() => db.close());

  final cases = <String, Stream<Object?> Function()>{
    'لوحة الإدارة': () => DashboardQueries(db, writer).watch(),
    'شبكة حضور الفوج': () => GroupGridQueries(
      db,
      cycles: CycleService(db, writer),
      dues: DuesService(db, writer),
    ).watch('perf-group-0'),
    'تقرير المستحقات': () => DuesReports(db, DuesService(db, writer)).watch(),
    'حصص اليوم': () =>
        _attendance(db, writer).watchDay(PerfDataGenerator.firstSaturday),
    'قائمة حضور الحصة': () =>
        _attendance(db, writer).watchRoster('perf-session-0-0'),
    'مقبوضات اليوم': () =>
        _payments(db, writer).watchReceivedOn(DateTime.utc(2025, 9, 6)),
    'صفحة المدفوعات': () => _payments(db, writer).watchPayments(),
    'ملخص خلاص الأساتذة': () => PayoutQueries(
      db,
      PayoutService(db, writer, DuesService(db, writer)),
    ).watchSummary(),
    'قائمة الخلاص': () => PayoutQueries(
      db,
      PayoutService(db, writer, DuesService(db, writer)),
    ).watch(status: PayoutStatus.unpaid),
    'الإحصائيات': () => StatisticsService(db).watch(
      2025,
      const StatisticsScope(
        payments: true,
        expenses: true,
        payouts: true,
        attendance: true,
        students: true,
        groups: true,
      ),
    ),
    'الجدول الأسبوعي': () => WeeklyScheduleQueries(db).watch(),
    'حضور الأساتذة': () =>
        TeacherAttendanceQueries(db, writer).watchSheet('2025-09'),
    'الحصص الفائتة': () =>
        TeacherAttendanceQueries(db, writer).watchMissed(since: '2025-09-01'),
    'ملف التلميذ': () => StudentService(
      db,
      writer,
      DuesService(db, writer),
    ).watch('perf-student-0', month: '2025-09'),
    'قائمة التلاميذ': () => StudentQueries(db).watchPage(),
    'حضور الطفل': () =>
        ChildAttendanceService(db)
            .watchMonth('perf-student-0', 'perf-group-0', '2025-09'),
    'حصص الطفل القادمة': () => ChildScheduleQueries(
      db,
      now: () => DateTime.utc(2025, 9, 1),
    ).watchUpcoming('perf-student-0'),
    'التقرير المالي الشهري': () => MonthlyFinanceReports(db).watch('2025-09'),
    'الأولياء': () => GuardianService(
      db,
      writer,
      AccountService(db, writer, FakeAccountProvisioner()),
    ).watch(),
    'الضيوف': () => GuestService(
      db,
      writer,
      _payments(db, writer),
    ).watch('perf-session-0-0'),
    'آخر المسوحات': () =>
        RecentScanFeed(db, DuesService(db, writer)).watch(since: 0),
    'قوائم الانتظار': () => WaitingService(db, writer).watchLists(),
    'أفواج الانتظار': () => WaitingGroupService(db, writer).watch(),
    'كشف العمال': () => WageService(db, writer).watchSheet('2025-09'),
    'الطلبات': () => _requests(db, writer).watchAll(),
    'عدد الطلبات المعلقة': () => _requests(db, writer).watchPendingCount(),
    'تقييمات الفوج': () =>
        GradeService(db, writer).watchAssessments('perf-group-0'),
    'سجل العمليات': () => AuditLogService(db).watch(),
    'أفواج المدرسة': () => GroupService(
      db,
      writer,
      ScheduleService(db),
      CycleService(db, writer),
    ).watchAll(),
    'هواتف التلاميذ': () => ContactService(db, writer).watchStudentPhones(),
    'دليل التلاميذ': () => PeopleDirectory(db).watch(PersonKind.student),
    'دليل الأساتذة': () => PeopleDirectory(db).watch(PersonKind.teacher),
    'خطوط النقل': () => TransportService(db, writer).watchLines(),
    'مصاريف الشهر': () =>
        ExpenseService(db, writer).watchMonth(year: 2025, month: 9),
    'مجاميع المصاريف': () =>
        ExpenseService(db, writer).watchTotals(year: 2025, month: 9),
    'ديون الموظفين': () => StaffDebtService(db, writer).watchOutstanding(),
    'طلبات الانضمام': () => JoinRequestService(db, writer).watch(),
    'الأساتذة': () => TeacherService(
      db,
      writer,
      AccountService(db, writer, FakeAccountProvisioner()),
    ).watchAll(),
    'العمال': () => WorkerService(
      db,
      writer,
      AccountService(db, writer, FakeAccountProvisioner()),
    ).watchAll(),
    'المواد': () => SubjectService(db, writer).watchAll(),
    'القاعات': () => RoomService(db, writer).watchAll(),
    'المستويات': () => LevelService(db, writer).watchAll(),
    'النشاطات': () => ActivityService(db, writer).watch(),
    'الفعاليات': () => EventService(db, writer).watchAll(),
    'فعاليات الوليّ': () =>
        EventService(db, writer).watchForParent(['perf-student-0']),
    'مشاركو الفعالية': () =>
        EventParticipantService(db, writer).watchParticipants('perf-event'),
    'ملخص الفعالية': () =>
        EventParticipantService(db, writer).watchSummary('perf-event'),
    'دفعات الفعالية': () =>
        EventParticipantService(db, writer).watchPayments('perf-event'),
    'مصاريف الفعالية': () =>
        EventExpenseService(db, writer).watch('perf-event'),
    'نقاط التلميذ': () => GradeService(
      db,
      writer,
    ).watchForStudent('perf-student-0', 'perf-group-0'),
    'تقرير حقوق التسجيل': () =>
        RegistrationFeeReports(db).watch(periodKey: '2025'),
  };

  for (final entry in cases.entries) {
    test('${entry.key}: تتحدث مع كل جدول تقرؤه', () async {
      final missing = await _missingTables(db, recorder, entry.value);
      expect(
        missing,
        isEmpty,
        reason:
            '«${entry.key}» تقرأ هذه الجداول ولا تعيد الحساب عند تغيرها، '
            'فتبقى الشاشة على قيمة قديمة',
      );
    });
  }

  // drift يتشارك البث بين مراقبتين بالنص نفسه، فلا يُعتدّ حينها إلا بجداول أولهما. هذه لها نص خاص بها.
  for (final name in [
    'شبكة حضور الفوج',
    'قائمة الخلاص',
    'ملخص خلاص الأساتذة',
  ]) {
    test('$name: مراقبة أخرى فُتحت قبلها لا تحجب تحديثها', () async {
      final other = db
          .customSelect('SELECT 1', readsFrom: {db.smsQueue})
          .watch()
          .listen((_) {});
      addTearDown(other.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await _missingTables(db, recorder, cases[name]!), isEmpty);
    });
  }
}

/// جداول لا يغيّر تحديثها ما تعرضه الشاشات (أو يكتب إليها كل حفظ فتوقظ كل شيء).
const _ignored = <String>{
  'outbox', // طابور المزامنة: داخلي ولا يُعرض.
  'audit_log', // يكتب إليه كل حفظ؛ لا تعرضه إلا شاشة السجل نفسها.
  'undo_entries',
  'device_info',
  'device_preferences',
  'sync_state',
};

AttendanceService _attendance(AppDatabase db, SyncWriter writer) {
  final dues = DuesService(db, writer);
  return AttendanceService(db, writer, CycleService(db, writer), dues);
}

PaymentService _payments(AppDatabase db, SyncWriter writer) =>
    PaymentService(db, writer, DuesService(db, writer), DeviceInfoStore(db));

RequestService _requests(AppDatabase db, SyncWriter writer) =>
    RequestService(db, writer, ScheduleService(db), CycleService(db, writer));

Future<Set<String>> _missingTables(
  AppDatabase db,
  _Recorder recorder,
  Stream<Object?> Function() open,
) async {
  final names = {for (final t in db.allTables) t.actualTableName};
  var events = 0;
  Completer<void>? waiting;
  recorder.start();
  final first = Completer<void>();
  final sub = open().listen(
    (_) {
      events++;
      if (!first.isCompleted) first.complete();
      waiting?.complete();
      waiting = null;
    },
    onError: (Object e, StackTrace s) {
      if (!first.isCompleted) first.completeError(e, s);
    },
  );
  try {
    await first.future.timeout(const Duration(seconds: 10));
    // ما قد يصل بعد الأولى مباشرة (دفعات متتالية) ليس استجابة لتغييرنا.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final read = recorder.stop().intersection(names).difference(_ignored);
    final missing = <String>{};
    for (final table in read) {
      final before = events;
      final next = Completer<void>();
      waiting = next;
      db.notifyUpdates({TableUpdate(table)});
      await next.future
          .timeout(const Duration(seconds: 2), onTimeout: () {})
          .then((_) => Future<void>.delayed(const Duration(milliseconds: 20)));
      waiting = null;
      if (events == before) missing.add(table);
    }
    return missing;
  } finally {
    recorder.stop();
    await sub.cancel();
  }
}

/// يسجّل أسماء الجداول في كل SELECT يمر بالقاعدة بين `start` و`stop`.
class _Recorder extends QueryInterceptor {
  static final _table = RegExp(
    r'''\b(?:FROM|JOIN)\s+["`]?([A-Za-z_][A-Za-z0-9_]*)''',
    caseSensitive: false,
  );

  Set<String>? _tables;

  void start() => _tables = <String>{};

  Set<String> stop() {
    final tables = _tables ?? <String>{};
    _tables = null;
    return tables;
  }

  void _note(String sql) {
    final tables = _tables;
    if (tables == null) return;
    for (final match in _table.allMatches(sql)) {
      tables.add(match.group(1)!);
    }
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _note(statement);
    return super.runSelect(executor, statement, args);
  }
}
