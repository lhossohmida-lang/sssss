import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

/// قياس الأداء بأحجام مدرسة متزايدة (100 إلى 20 ألف تلميذ) لمقارنة ما قبل
/// الإصلاح وما بعده (docs/engineering/performance-baseline.md).
///
/// ثقيل (دقائق وعدة غيغابايت من الذاكرة عند 20 ألفاً)، فلا يعمل في `flutter test`
/// العادي ولا في CI إلا بطلب صريح:
///
/// ```
/// SCALE_BENCH=1 SCALE_SIZES=100,1000,5000 SCALE_OUT=/tmp/scale.json \
///   flutter test test/benchmarks/scale_benchmark_test.dart
/// ```
///
/// كل قاعدة في الذاكرة (لا قاعدة إنتاج)، ببذرة ثابتة فتتطابق البيانات بين
/// التشغيلات. كل عملية تُقاس ثلاث مرات ويُعتمد أسرعها، والنتائج تُتحقَّق من صحتها
/// (عدد الصفوف) لا من زمنها فقط.
void main() {
  final enabled = Platform.environment['SCALE_BENCH'] == '1';
  final sizes =
      (Platform.environment['SCALE_SIZES'] ?? '100,1000,5000,10000,20000')
          .split(',')
          .map((s) => int.parse(s.trim()))
          .toList();
  final results = <String, Map<String, Object>>{};

  tearDownAll(() async {
    if (!enabled) return;
    final out = Platform.environment['SCALE_OUT'];
    final text = const JsonEncoder.withIndent('  ').convert(results);
    if (out != null) await File(out).writeAsString(text);
    // ignore: avoid_print
    print(text);
  });

  for (final students in sizes) {
    test(
      'الأداء مع $students تلميذ',
      () async {
        final timings = <String, Object>{};
        results['$students'] = timings;
        final groups = students ~/ 20 < 5 ? 5 : students ~/ 20;
        final teachers = groups ~/ 5 < 2 ? 2 : groups ~/ 5;
        final rooms = groups ~/ 8 < 4 ? 4 : groups ~/ 8;
        final db = AppDatabase(NativeDatabase.memory());
        var ids = 0;
        final writer = SyncWriter(
          db,
          actor: () => const Actor(userId: 'perf-owner', userName: 'المدير'),
          idGenerator: () => 'bench-${++ids}',
        );
        final rssBefore = ProcessInfo.currentRss;
        final genWatch = Stopwatch()..start();
        final summary = await PerfDataGenerator(
          db,
          spec: PerfDataSpec(
            students: students,
            groups: groups,
            teachers: teachers,
            rooms: rooms,
            smsMessages: 0,
          ),
        ).generate();
        genWatch.stop();
        timings['generate_ms'] = genWatch.elapsedMilliseconds;
        timings['rows_attendance'] = summary.attendance;
        timings['rows_payments'] = summary.payments;
        timings['rows_sessions'] = summary.sessions;
        timings['groups'] = groups;
        expect(summary.students, students);

        Future<int> measure(
          String name,
          Future<Object?> Function() action,
        ) async {
          var best = 1 << 30;
          for (var i = 0; i < 3; i++) {
            final watch = Stopwatch()..start();
            await action();
            watch.stop();
            if (watch.elapsedMilliseconds < best) {
              best = watch.elapsedMilliseconds;
            }
          }
          timings[name] = best;
          return best;
        }

        final dues = DuesService(db, writer);
        final queries = StudentQueries(db);
        await measure('students_page', () => queries.watchPage().first);
        await measure(
          'students_search_name',
          () => queries.watchPage(query: 'تلميذ 19').first,
        );
        await measure(
          'student_profile',
          () => StudentService(
            db,
            writer,
            dues,
          ).load('perf-student-17', month: '2026-05'),
        );
        final cycles = CycleService(db, writer);
        await measure(
          'groups_list',
          () => GroupService(
            db,
            writer,
            ScheduleService(db),
            cycles,
          ).watchAll().first,
        );
        await measure(
          'group_grid',
          () => GroupGridQueries(db).load('perf-group-7', cycleNumber: 5),
        );
        await measure(
          'day_sessions',
          () => AttendanceService(
            db,
            writer,
            cycles,
            dues,
          ).day(PerfDataGenerator.firstSaturday),
        );
        final payments = PaymentService(db, writer, dues, DeviceInfoStore(db));
        await measure('payments_page', () => payments.payments());
        await measure(
          'payments_search_receipt',
          () => payments.payments(query: 'PRF-0123'),
        );
        final report = await DuesReports(db, dues).load();
        timings['dues_report_rows'] = report.students.length;
        await measure('dues_report', () => DuesReports(db, dues).load());
        final dashboardMs = await measure(
          'dashboard',
          () => DashboardQueries(db, writer).load(now: DateTime(2026, 5, 20)),
        );
        await measure(
          'statistics_year',
          () => StatisticsService(db).load(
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
        );
        final payoutQueries = PayoutQueries(
          db,
          PayoutService(db, writer, DuesService(db, writer)),
        );
        await measure('payouts_summary', payoutQueries.summary);
        await measure(
          'scanner_index',
          () => ScanService(db, writer, cycles, dues).loadIndex(),
        );
        timings['rss_mb_after_load'] =
            (ProcessInfo.currentRss - rssBefore) ~/ (1024 * 1024);

        // مسح عشرين تلميذاً عند الباب ولوحة المدير مفتوحة (تستمع لتغيّراتها).
        final scanner = ScanService(db, writer, cycles, dues);
        await scanner.loadIndex();
        final session = await (db.select(
          db.sessions,
        )..where((s) => s.id.equals('perf-session-0-80'))).getSingle();
        final date = DateKey.parse(session.date);
        final at = DateTime(
          date.year,
          date.month,
          date.day,
          session.startMinutes ~/ 60,
          session.startMinutes % 60 + 5,
        );
        final qrs = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT s.qr_code FROM students s JOIN group_students gs '
                    'ON gs.student_id = s.id WHERE gs.group_id = ? '
                    'ORDER BY s.id LIMIT 20',
                    variables: [Variable.withString('perf-group-0')],
                    readsFrom: {db.students, db.groupStudents},
                  )
                  .get())
            r.read<String>('qr_code'),
        ];
        var emissions = 0;
        var lastEmission = DateTime.now();
        final dashboardSub = DashboardQueries(db, writer).watch().listen((_) {
          emissions++;
          lastEmission = DateTime.now();
        });
        while (emissions == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        emissions = 0;
        final burst = Stopwatch()..start();
        final scanTimes = <int>[];
        var recorded = 0;
        for (final qr in qrs) {
          final w = Stopwatch()..start();
          final result = await scanner.scan(qr, now: at);
          w.stop();
          scanTimes.add(w.elapsedMilliseconds);
          if (result.outcome == ScanOutcome.studentOk ||
              result.outcome == ScanOutcome.studentDues) {
            recorded++;
          }
        }
        final scansDone = burst.elapsedMilliseconds;
        final quiet = Duration(
          milliseconds: dashboardMs * 2 < 300 ? 300 : dashboardMs * 2,
        );
        while (DateTime.now().difference(lastEmission) < quiet) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final settled =
            lastEmission.difference(DateTime.now()).inMilliseconds +
            burst.elapsedMilliseconds;
        await dashboardSub.cancel();
        scanTimes.sort();
        expect(recorded, qrs.length, reason: 'كل مسحة سجّلت حضوراً');
        timings['burst_scans'] = qrs.length;
        timings['burst_scans_total_ms'] = scansDone;
        timings['burst_scan_max_ms'] = scanTimes.reduce(
          (a, b) => a > b ? a : b,
        );
        timings['burst_dashboard_reloads'] = emissions;
        timings['burst_dashboard_settled_ms'] = settled;

        // زر التراجع في شريط كل شاشة يستمع لآخر عملية. بعد أشهر من الاستعمال
        // يتراكم سجل التراجع المحلي (سطر لكل كتابة بنسختيه قبل وبعد).
        final undoRows = students * 4;
        await db.transaction(() async {
          final payload = jsonEncode({
            'id': 'x',
            'first_name': 'تلميذ',
            'last_name': 'تجريبي',
            'parent_phone': '0550000000',
            'notes': 'ملاحظة طويلة نسبياً لتمثيل حجم السجل الحقيقي',
          });
          for (var i = 0; i < undoRows; i++) {
            await db.customInsert(
              'INSERT INTO undo_entries (operation_id, user_id, user_name, '
              'label, entity, entity_id, key_json, action, before_json, '
              'after_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              variables: [
                Variable.withString('old-op-$i'),
                Variable.withString('perf-owner'),
                Variable.withString('المدير'),
                Variable.withString('تعديل students'),
                Variable.withString('students'),
                Variable.withString('perf-student-${i % students}'),
                Variable.withString('{"id":"perf-student-${i % students}"}'),
                Variable.withString('update'),
                Variable.withString(payload),
                Variable.withString(payload),
                Variable.withInt(1000 + i),
              ],
            );
          }
        });
        timings['undo_rows'] = undoRows;
        final undo = UndoService(db, writer);
        await measure('undo_latest_first', () => undo.watchLatest().first);
        var undoEmissions = 0;
        var undoLast = DateTime.now();
        final undoSub = undo.watchLatest().listen((_) {
          undoEmissions++;
          undoLast = DateTime.now();
        });
        while (undoEmissions == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final edits = Stopwatch()..start();
        for (var i = 0; i < 20; i++) {
          await writer.patch(
            db.students,
            key: {'id': 'perf-student-$i'},
            values: {'photo_url': 'edit-$i'},
          );
        }
        timings['edits_20_total_ms'] = edits.elapsedMilliseconds;
        while (DateTime.now().difference(undoLast) <
            const Duration(milliseconds: 300)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final latest = await undo.watchLatest().first;
        expect(latest?.label, isNotNull);
        await undoSub.cancel();
        await db.close();
      },
      skip: enabled ? false : 'SCALE_BENCH=1 لتشغيله',
      timeout: const Timeout(Duration(minutes: 30)),
    );
  }
}
