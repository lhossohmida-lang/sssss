import 'dart:async';

import 'package:drift/drift.dart';
import 'package:school_core/school_core.dart';

/// يجهّز ورقة الحضور (PDF) لكل فوج نشط ويضعها في طابور Google Drive.
///
/// لكل فوج ملف باسم ثابت `أوراق الحضور/فوج {رقم} - {المادة}.pdf`: كل نسخة جديدة تستبدل ما قبلها على
/// Drive، فيحوي دائماً أحدث ورقة للدورة الجارية. لا يُبنى PDF إلا إذا تغيّرت بيانات الفوج منذ آخر مرة
/// (بصمة أقصى `updated_at` عبر جداوله)، ولا يُرفع إلا إن اختلفت بايتات الملف.
class DriveSheetsUploader {
  DriveSheetsUploader({
    required this.db,
    required this.writer,
    required this.queue,
    required this.preferences,
    required this.loadFont,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final DriveQueueService queue;
  final DevicePreferences preferences;

  /// خط PDF (Cairo)؛ يُحمَّل مرة لكل تشغيل.
  final Future<Uint8List> Function() loadFont;
  final DateTime Function() _clock;

  /// مفتاح جهاز: هل يُرفع PDF أوراق الحضور؟ (افتراضي: نعم).
  static const String enabledKey = 'drive_sheets_enabled';
  static const String _fingerprintPrefix = 'drive_sheet_fp_';

  Future<bool> isEnabled() async => (await preferences.read(enabledKey)) != '0';

  Future<void> setEnabled(bool value) =>
      preferences.write(enabledKey, value ? '1' : '0');

  /// يضيف إلى الطابور ورقة كل فوج تغيّر (أو الكل عند [force]). يعيد عدد الملفات المضافة.
  Future<int> run({bool force = false}) async {
    final dues = DuesService(db, writer);
    final cycles = CycleService(db, writer);
    final payouts = PayoutService(db, writer, dues);
    final settings = SettingsService(db, writer);
    final groups = GroupService(
      db,
      writer,
      ScheduleService(db),
      cycles,
    );
    final queries = GroupGridQueries(db, dues: dues, cycles: cycles);
    final items = await groups.watchAll().first;
    final font = await loadFont();
    var added = 0;
    for (final item in items) {
      final id = item.group.id;
      final fingerprint = await _fingerprint(id, item.group.currentCycleNumber);
      final key = '$_fingerprintPrefix$id';
      if (!force && await preferences.read(key) == fingerprint) continue;
      final grid = await queries.watch(id).first;
      if (grid == null || grid.sessions.isEmpty) {
        await preferences.write(key, fingerprint);
        continue;
      }
      final data = await collectGroupSheetData(
        grid: grid,
        item: item,
        settings: settings,
        payouts: payouts,
        dues: dues,
        now: _clock(),
      );
      // تاريخ اليوم فقط (لا الوقت) كي لا تتغير بايتات الورقة بتغير الدقيقة فتُرفع كل ساعة.
      final day = DateKey.of(_clock());
      final bytes = await GroupSheetPdf.build(
        data.withDateText(day),
        fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
        stableDate: day,
      );
      final subject = item.subjectName.trim();
      final name = subject.isEmpty
          ? 'فوج ${item.number}.pdf'
          : 'فوج ${item.number} - $subject.pdf';
      if (await queue.enqueueBytes(
        bytes: bytes,
        fileName: name,
        kind: DriveUploadKind.attendanceSheets,
      )) {
        added++;
      }
      await preferences.write(key, fingerprint);
      // لا تُجمَّد الواجهة بين فوج وآخر.
      await Future<void>.delayed(Duration.zero);
    }
    return added;
  }

  /// بصمة بيانات الفوج: أقصى وقت تعديل عبر ما تعتمد عليه الورقة، مع رقم الدورة والتاريخ (فتتجدد يومياً).
  Future<String> _fingerprint(String groupId, int cycle) async {
    final row = await db
        .customSelect(
          'SELECT MAX(m) AS m FROM ('
          'SELECT MAX(updated_at) AS m FROM groups WHERE id = ?1 UNION ALL '
          'SELECT MAX(updated_at) FROM sessions WHERE group_id = ?1 UNION ALL '
          'SELECT MAX(a.updated_at) FROM attendance a JOIN sessions s '
          'ON s.id = a.session_id WHERE s.group_id = ?1 UNION ALL '
          'SELECT MAX(updated_at) FROM group_students WHERE group_id = ?1 UNION ALL '
          'SELECT MAX(updated_at) FROM payments WHERE group_id = ?1 UNION ALL '
          'SELECT MAX(updated_at) FROM teacher_payments WHERE group_id = ?1)',
          variables: [Variable<String>(groupId)],
          readsFrom: {
            db.groups,
            db.sessions,
            db.attendance,
            db.groupStudents,
            db.payments,
            db.teacherPayments,
          },
        )
        .getSingle();
    return '${row.read<int?>('m') ?? 0}:$cycle:${DateKey.of(_clock())}';
  }
}
