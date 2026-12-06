import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:path/path.dart' as p;

import '../data/local/app_database.dart';
import 'attendance_archive_service.dart';
import 'date_key.dart';
import 'device_preferences.dart';
import 'enums.dart';
import 'group_grid.dart';

/// نتيجة جولة تحديث: عدد الملفات التي كُتبت، وخطأ إن توقفت.
class AttendanceWorkbookReport {
  const AttendanceWorkbookReport({this.written = 0, this.error});

  final int written;
  final String? error;
}

/// بيانات ورقة حضور فوج لشهر (دورة) كما تُكتب في ملف Excel. خريطة JSON بسيطة كي تنتقل إلى isolate وتُبصَم.
abstract final class AttendanceWorkbookData {
  /// يبني البيانات من شبكة الدورة.
  static Map<String, Object?> fromGrid(
    GroupGrid grid, {
    required String subjectName,
    required String teacherName,
  }) {
    final columns =
        [
          for (final s in grid.sessions) (s, false),
          for (final s in grid.reviewSessions) (s, true),
        ]..sort((a, b) {
          final byDate = a.$1.date.compareTo(b.$1.date);
          return byDate != 0
              ? byDate
              : a.$1.startMinutes.compareTo(b.$1.startMinutes);
        });
    return {
      'group': grid.group.number,
      'subject': subjectName,
      'teacher': teacherName,
      'cycle': grid.cycleNumber,
      'current': grid.isCurrent,
      'sessions': [
        for (final (s, review) in columns)
          {
            'id': s.id,
            'date': s.date,
            'start': s.startMinutes,
            'end': s.endMinutes,
            'cancelled': !SessionStatus.fromCode(s.status).countsInCycle,
            'review': review,
          },
      ],
      'students': [
        for (final student in grid.students)
          {
            'name': student.name,
            'left': student.leftGroup,
            'cells': [for (final (s, _) in columns) student.cells[s.id]?.code],
          },
      ],
    };
  }

  /// بصمة المحتوى: لا يُعاد كتابة ملف لم يتغير ما فيه.
  static String digest(Map<String, Object?> data) =>
      sha256.convert(utf8.encode(jsonEncode(data))).toString();
}

/// يبني ملف XLSX (من اليمين لليسار) لورقة حضور فوج في شهر: صف لكل تلميذ وعمود لكل حصة، وحالته فيها بلونها،
/// ثم مجاميعه، وفي الأسفل عدد الحاضرين في كل حصة.
abstract final class AttendanceWorkbookBuilder {
  static const String _present = 'ح';
  static const String _absent = 'غ';
  static const String _excused = 'ر';

  static Future<Uint8List> build(Map<String, Object?> data) =>
      Isolate.run(() => buildSync(data));

  static Uint8List buildSync(Map<String, Object?> data) {
    final sessions = (data['sessions']! as List).cast<Map<String, Object?>>();
    final students = (data['students']! as List).cast<Map<String, Object?>>();
    final workbook = Excel.createExcel();
    workbook.rename('Sheet1', 'الحضور');
    final sheet = workbook['الحضور']..isRTL = true;

    sheet.appendRow([
      TextCellValue(
        'ورقة حضور الفوج ${data['group']} · ${data['subject']} · '
        'الشهر ${data['cycle']}',
      ),
    ]);
    sheet.appendRow([TextCellValue('الأستاذ: ${data['teacher']}')]);
    sheet.appendRow([
      TextCellValue(
        'ح = حاضر · غ = غائب · ر = غائب برخصة · الحصة الملغاة باهتة',
      ),
    ]);
    const headerRow = 3;
    sheet.appendRow([
      TextCellValue('الرقم'),
      TextCellValue('اسم التلميذ'),
      for (final s in sessions)
        TextCellValue(
          '${s['date']}\n${DateKey.formatMinutes(s['start']! as int)}'
          '${s['review'] == true ? '\nمراجعة' : ''}'
          '${s['cancelled'] == true ? '\nملغاة' : ''}',
        ),
      TextCellValue('حاضر'),
      TextCellValue('غائب'),
      TextCellValue('برخصة'),
    ]);

    final headerStyle = CellStyle(
      bold: true,
      backgroundColorHex: ExcelColor.fromHexString('FFDDEBF7'),
      horizontalAlign: HorizontalAlign.Center,
      textWrapping: TextWrapping.WrapText,
    );
    final totalColumns = 2 + sessions.length + 3;
    for (var column = 0; column < totalColumns; column++) {
      sheet
              .cell(
                CellIndex.indexByColumnRow(
                  columnIndex: column,
                  rowIndex: headerRow,
                ),
              )
              .cellStyle =
          headerStyle;
    }

    final presentPerSession = List<int>.filled(sessions.length, 0);
    for (var i = 0; i < students.length; i++) {
      final student = students[i];
      final cells = (student['cells']! as List).cast<String?>();
      var present = 0;
      var absent = 0;
      var excused = 0;
      sheet.appendRow([
        IntCellValue(i + 1),
        TextCellValue(
          '${student['name']}${student['left'] == true ? ' (غادر)' : ''}',
        ),
        for (final code in cells) TextCellValue(_symbol(code)),
        const IntCellValue(0),
        const IntCellValue(0),
        const IntCellValue(0),
      ]);
      final rowIndex = headerRow + 1 + i;
      for (var c = 0; c < cells.length; c++) {
        final code = cells[c];
        final cancelled = sessions[c]['cancelled'] == true;
        if (code == 'present') {
          present++;
          presentPerSession[c]++;
        } else if (code == 'absent') {
          absent++;
        } else if (code == 'excused') {
          excused++;
        }
        final style = _cellStyle(code, cancelled);
        if (style != null) {
          sheet
                  .cell(
                    CellIndex.indexByColumnRow(
                      columnIndex: 2 + c,
                      rowIndex: rowIndex,
                    ),
                  )
                  .cellStyle =
              style;
        }
      }
      final base = 2 + cells.length;
      for (final (offset, value) in [(0, present), (1, absent), (2, excused)]) {
        sheet
            .cell(
              CellIndex.indexByColumnRow(
                columnIndex: base + offset,
                rowIndex: rowIndex,
              ),
            )
            .value = IntCellValue(
          value,
        );
      }
    }

    sheet.appendRow([
      TextCellValue(''),
      TextCellValue('عدد الحاضرين'),
      for (final count in presentPerSession) IntCellValue(count),
    ]);
    sheet.setColumnWidth(1, 30);
    for (var c = 0; c < sessions.length; c++) {
      sheet.setColumnWidth(2 + c, 12);
    }

    final bytes = workbook.encode();
    if (bytes == null || bytes.isEmpty) {
      throw StateError('تعذّر إنشاء ملف Excel');
    }
    return Uint8List.fromList(bytes);
  }

  static String _symbol(String? code) => switch (code) {
    'present' => _present,
    'absent' => _absent,
    'excused' => _excused,
    _ => '',
  };

  static CellStyle? _cellStyle(String? code, bool cancelled) {
    if (cancelled) {
      return CellStyle(
        backgroundColorHex: ExcelColor.fromHexString('FFD9D9D9'),
        horizontalAlign: HorizontalAlign.Center,
      );
    }
    final color = switch (code) {
      'present' => 'FFC6EFCE',
      'absent' => 'FFFFC7CE',
      'excused' => 'FFFFEB9C',
      _ => null,
    };
    if (color == null) return null;
    return CellStyle(
      backgroundColorHex: ExcelColor.fromHexString(color),
      horizontalAlign: HorizontalAlign.Center,
    );
  }
}

/// نسخة Excel لورقة حضور كل فوج وكل شهر (دورة) منه، تُحدَّث تلقائياً مع كل تغيير فيه.
///
/// - لكل فوج مجلد باسم مادته ورقمه، وفيه ملف لكل شهر: `الشهر-01.xlsx`... فيه صف لكل تلميذ وعمود لكل حصة.
/// - يتابع تغيّر الحصص والحضور والانتساب وأسماء التلاميذ والأفواج، وبعد مهلة قصيرة (لتجميع التغييرات المتتالية)
///   يعيد كتابة ما تغيّر محتواه فقط (بصمة المحتوى)، فتبقى الملفات مطابقة للتطبيق بلا إعادة كتابة بلا داعٍ.
/// - عند ضبط المجلد تُكتب كل الأفواج وكل أشهرها الموجودة.
/// - المجلد خاص بهذا الجهاز (مسار على قرصه) فلا يُزامَن؛ وملف مفتوح في Excel (مقفل على Windows) يُعاد
///   كتابته عند التغيير التالي أو الجولة التالية.
class AttendanceWorkbookService {
  AttendanceWorkbookService({
    required this.db,
    required this.grids,
    required this.preferences,
    this.debounce = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final GroupGridQueries grids;
  final DevicePreferences preferences;
  final Duration debounce;
  final DateTime Function() _clock;

  /// مفتاح المجلد في تفضيلات الجهاز.
  static const String folderKey = 'attendance_excel_folder';

  /// آخر وقت (مللي ثانية) رُوجعت فيه التغييرات؛ غيابه يعني إعادة كتابة كل شيء.
  static const String sinceKey = 'attendance_excel_since';

  /// بصمة آخر محتوى كُتب لشهر فوج: `attendance_xlsx:<groupId>:<cycle>`.
  static const String digestPrefix = 'attendance_xlsx:';

  /// مسار آخر ملف كُتب لشهر فوج (نسبة إلى المجلد)، فيُحذف القديم إن تغيّر الاسم (إعادة ترقيم الأفواج).
  static const String pathPrefix = 'attendance_xlsx_path:';

  /// هامش أمان عند مراجعة التغييرات: ما وصل من جهاز ساعته متأخرة قليلاً لا يفوت.
  static const Duration margin = Duration(hours: 6);

  bool _running = false;
  bool _again = false;
  StreamSubscription<void>? _watch;
  Timer? _timer;
  bool _disposed = false;

  /// المجلد المضبوط، أو `null` إن لم يُضبط (النسخ متوقف).
  Future<String?> folder() => preferences.read(folderKey);

  /// المجلد وتتحدث عند تغييره.
  Stream<String?> watchFolder() => preferences.watch(folderKey);

  /// يضبط المجلد (يُنشأ ويُجرَّب الكتابة فيه) ويكتب كل الأوراق، أو يوقف النسخ إن كان فارغاً.
  /// يرمي [FileSystemException] إن تعذّرت الكتابة فيه.
  Future<void> setFolder(String? path) async {
    final clean = path?.trim() ?? '';
    if (clean.isEmpty) {
      await preferences.write(folderKey, null);
      return;
    }
    final directory = Directory(clean);
    await directory.create(recursive: true);
    final probe = File(p.join(clean, '.write-test'));
    await probe.writeAsString('ok', flush: true);
    await probe.delete();
    await preferences.write(folderKey, clean);
    await preferences.write(sinceKey, null);
    requestSync();
  }

  /// يبدأ متابعة التغييرات (تطبيق الإدارة): كل تغيّر في البيانات يجدول تحديثاً بعد [debounce].
  void start() {
    if (_watch != null || _disposed) return;
    _watch = db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            db.groups,
            db.sessions,
            db.attendance,
            db.groupStudents,
            db.students,
          },
        )
        .watch()
        .listen((_) => requestSync());
    // جولة عند التشغيل تلحق ما تغيّر والتطبيق مغلق.
    requestSync();
  }

  /// يجدول جولة تحديث بعد المهلة (التغييرات المتتالية تُجمَع في جولة).
  void requestSync() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(sync()));
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _watch?.cancel();
    _watch = null;
  }

  /// يحدّث الملفات التي تغيّر محتواها. آمن عند التكرار ولا يتداخل تشغيلان (الطلب أثناء الجولة يعيدها).
  Future<AttendanceWorkbookReport> sync() async {
    if (_running) {
      _again = true;
      return const AttendanceWorkbookReport();
    }
    _running = true;
    var written = 0;
    String? error;
    try {
      do {
        _again = false;
        final target = await folder();
        if (target == null) return const AttendanceWorkbookReport();
        final started = _nowMillis();
        final sinceRaw = await preferences.read(sinceKey);
        final since = int.tryParse(sinceRaw ?? '');
        final dirty = await _dirty(
          since == null ? null : since - margin.inMilliseconds,
        );
        var failed = false;
        for (final entry in dirty.entries) {
          try {
            written += await _writeGroup(target, entry.key, entry.value);
          } on Object catch (e) {
            // يُعاد في الجولة التالية ولا يُتقدَّم المؤشر.
            error = '$e';
            failed = true;
          }
        }
        if (!failed) await preferences.write(sinceKey, '$started');
      } while (_again && !_disposed);
    } finally {
      _running = false;
    }
    return AttendanceWorkbookReport(written: written, error: error);
  }

  /// الأفواج التي تغيّرت وأشهرها: `null` يعني كل أشهر الفوج. [since] `null` = كل الأفواج وكل أشهرها.
  Future<Map<String, Set<int>?>> _dirty(int? since) async {
    final result = <String, Set<int>?>{};
    if (since == null) {
      final all = await db
          .customSelect(
            'SELECT id FROM groups WHERE deleted_at IS NULL',
            readsFrom: {db.groups},
          )
          .get();
      for (final row in all) {
        result[row.read<String>('id')] = null;
      }
      return result;
    }
    final variables = [Variable<int>(since)];
    final wide = await db
        .customSelect(
          'SELECT id AS g FROM groups WHERE deleted_at IS NULL '
          'AND updated_at >= ? '
          'UNION SELECT group_id FROM group_students WHERE updated_at >= ? '
          'UNION SELECT gs.group_id FROM students st '
          'JOIN group_students gs ON gs.student_id = st.id '
          'WHERE st.updated_at >= ?',
          variables: [...variables, ...variables, ...variables],
          readsFrom: {db.groups, db.groupStudents, db.students},
        )
        .get();
    for (final row in wide) {
      result[row.read<String>('g')] = null;
    }
    final narrow = await db
        .customSelect(
          'SELECT group_id AS g, cycle_number AS c FROM sessions '
          'WHERE updated_at >= ? '
          'UNION SELECT se.group_id, se.cycle_number FROM attendance a '
          'JOIN sessions se ON se.id = a.session_id WHERE a.updated_at >= ?',
          variables: [...variables, ...variables],
          readsFrom: {db.sessions, db.attendance},
        )
        .get();
    for (final row in narrow) {
      final group = row.read<String>('g');
      if (result.containsKey(group) && result[group] == null) continue;
      (result[group] ??= <int>{}).add(row.read<int>('c'));
    }
    return result;
  }

  /// يكتب أشهر فوج (أو أشهراً منها)؛ يعيد عدد الملفات المكتوبة.
  Future<int> _writeGroup(String target, String groupId, Set<int>? only) async {
    final head = await db
        .customSelect(
          'SELECT g.number AS n, s.name AS subject, t.name AS teacher '
          'FROM groups g '
          'LEFT JOIN subjects s ON s.id = g.subject_id '
          'LEFT JOIN teachers t ON t.id = g.teacher_id '
          'WHERE g.id = ? AND g.deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groups, db.subjects, db.teachers},
        )
        .getSingleOrNull();
    if (head == null) return 0;
    final subject = head.read<String?>('subject') ?? '';
    final teacher = head.read<String?>('teacher') ?? '';
    final number = head.read<int>('n');
    final cycles =
        only ??
        {
          for (final row
              in await db
                  .customSelect(
                    'SELECT DISTINCT cycle_number AS c FROM sessions '
                    'WHERE group_id = ? AND deleted_at IS NULL',
                    variables: [Variable<String>(groupId)],
                    readsFrom: {db.sessions},
                  )
                  .get())
            row.read<int>('c'),
        };
    var written = 0;
    for (final cycle in cycles.toList()..sort()) {
      final grid = await grids.load(groupId, cycleNumber: cycle);
      if (grid == null || grid.sessions.isEmpty) continue;
      final data = AttendanceWorkbookData.fromGrid(
        grid,
        subjectName: subject,
        teacherName: teacher,
      );
      final digest = AttendanceWorkbookData.digest(data);
      final digestKey = '$digestPrefix$groupId:$cycle';
      final pathKey = '$pathPrefix$groupId:$cycle';
      final relative = p.join(
        '${AttendanceArchiveService.safeName(subject)}-فوج$number',
        'الشهر-${cycle.toString().padLeft(2, '0')}.xlsx',
      );
      final file = File(p.join(target, relative));
      final previousPath = await preferences.read(pathKey);
      if (await preferences.read(digestKey) == digest &&
          previousPath == relative &&
          file.existsSync()) {
        continue;
      }
      final bytes = await AttendanceWorkbookBuilder.build(data);
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      try {
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(file.path);
      } on FileSystemException {
        if (temporary.existsSync()) await temporary.delete();
        rethrow;
      }
      if (previousPath != null && previousPath != relative) {
        final old = File(p.join(target, previousPath));
        try {
          if (old.existsSync()) await old.delete();
        } on FileSystemException {
          // ملف قديم مفتوح: يبقى.
        }
      }
      await preferences.write(digestKey, digest);
      await preferences.write(pathKey, relative);
      written++;
    }
    return written;
  }

  int _nowMillis() => _clock().toUtc().millisecondsSinceEpoch;
}
