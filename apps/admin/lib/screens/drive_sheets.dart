import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:school_core/school_core.dart';

import 'group_sheet_collector.dart';

/// يرفع ورقة حضور كل فوج نشط PDF إلى Google Drive (NEXT_PLAN §3، البند 2): مجلد «أوراق الحضور»
/// باسم ثابت لكل فوج، فيستبدل كل رفعٍ النسخةَ السابقة ويبقى على Drive أحدث نسخة.
///
/// يعمل على أي جهاز إدارة (يضع الأوراق في طابور Drive)، ويرفعها جهاز المالك. لا تُبنى الورقة إلا إذا
/// تغيّر محتواها منذ آخر مرة على هذا الجهاز (بصمة البيانات بلا تاريخ الطباعة، تُحفظ في
/// [DevicePreferences])، فلا يتكرر الرفع كل ساعة.
class DriveSheetsUploader {
  DriveSheetsUploader({
    required this.groups,
    required this.grids,
    required this.collector,
    required this.preferences,
    required this.queue,
    Future<Uint8List> Function()? fontData,
    DateTime Function()? clock,
  }) : _fontData = fontData ?? _cairo,
       _clock = clock ?? DateTime.now;

  /// الخدمات كما تبنيها المزوّدات في `school_ui`.
  factory DriveSheetsUploader.forRuntime(
    AppRuntime runtime,
    DriveQueueService queue, {
    Future<Uint8List> Function()? fontData,
    DateTime Function()? clock,
  }) {
    final db = runtime.db;
    final writer = runtime.writer;
    final dues = DuesService(db, writer);
    final cycles = CycleService(db, writer);
    return DriveSheetsUploader(
      groups: GroupService(db, writer, ScheduleService(db), cycles),
      grids: GroupGridQueries(db, cycles: cycles, dues: dues),
      collector: GroupSheetCollector(
        settings: SettingsService(db, writer),
        payouts: PayoutService(db, writer, dues),
        dues: dues,
      ),
      preferences: DevicePreferences(db),
      queue: queue,
      fontData: fontData,
      clock: clock,
    );
  }

  final GroupService groups;
  final GroupGridQueries grids;
  final GroupSheetCollector collector;
  final DevicePreferences preferences;
  final DriveQueueService queue;
  final Future<Uint8List> Function() _fontData;
  final DateTime Function() _clock;
  Uint8List? _font;
  Future<int>? _running;

  /// مفتاح الجهاز: رفع الأوراق مفعّل (الافتراضي) أو موقوف.
  static const String enabledKey = 'drive_sheet_pdf_enabled';

  /// آخر بصمة رُفعت لكل فوج.
  static String fingerprintKey(String groupId) => 'drive_sheet_fp_$groupId';

  Future<bool> isEnabled() async =>
      await preferences.read(enabledKey) != 'false';

  Future<void> setEnabled(bool enabled) =>
      preferences.write(enabledKey, enabled ? null : 'false');

  /// يضع في الطابور أوراق الأفواج التي تغيّرت ويعيد عددها. [force] يعيد بناء الكل. نداءان متزامنان
  /// يشتركان في تشغيل واحد.
  Future<int> run({bool force = false}) {
    final running = _running;
    if (running != null) return running;
    final next = _run(force).whenComplete(() => _running = null);
    _running = next;
    return next;
  }

  Future<int> _run(bool force) async {
    var added = 0;
    final active = await groups.watchAll().first;
    for (final item in active) {
      // لا تُجمَّد الواجهة بين فوج وآخر.
      await Future<void>.delayed(Duration.zero);
      final grid = await grids.watch(item.group.id).first;
      if (grid == null || grid.sessions.isEmpty) continue;
      final data = await collector.collect(
        grid,
        item: item,
        printedAt: _clock(),
      );
      final key = fingerprintKey(item.group.id);
      final mark = fingerprint(data);
      if (!force && await preferences.read(key) == mark) continue;
      final bytes = await GroupSheetPdf.build(
        data,
        fontData: _font ??= await _fontData(),
      );
      final queued = await queue.enqueueBytes(
        bytes: bytes,
        fileName: fileNameFor(item),
        kind: DriveUploadKind.attendanceSheets,
      );
      await preferences.write(key, mark);
      if (queued) added++;
    }
    return added;
  }

  /// «فوج 2 - رياضيات (3 ثانوي).pdf»، أو «فوج 2.pdf» لفوج بلا مادة.
  static String fileNameFor(GroupItem item) {
    final subject = item.subjectName.trim();
    final name = subject.isEmpty
        ? tr('فوج {0}', [item.group.number])
        : tr('فوج {0} - {1}', [item.group.number, subject]);
    return '${name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.pdf';
  }

  /// بصمة ما يظهر في الورقة، بلا تاريخ الطباعة.
  static String fingerprint(GroupSheetData data) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            data.schoolName,
            data.title,
            data.subtitle,
            data.cycleNumber,
            data.sessionLabels,
            data.paidTotal,
            data.teacherTotal,
            data.teacherPending,
            [
              for (final r in data.rows)
                [
                  r.name,
                  r.marks,
                  r.times,
                  (r.paidSessions.toList()..sort()),
                  r.present,
                  r.paid,
                  r.teacherAmount,
                  r.note,
                ],
            ],
          ]),
        ),
      )
      .toString();

  static Future<Uint8List> _cairo() async {
    final font = await rootBundle.load(
      'packages/school_ui/assets/fonts/Cairo.ttf',
    );
    return font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes);
  }
}
