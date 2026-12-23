import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/local/app_database.dart';
import 'attendance_archive_service.dart';
import 'attendance_workbook.dart';
import 'device_preferences.dart';
import 'sms_templates.dart';

/// نسخة احتياطية يومية لكل بيانات المدرسة في ملف Excel واحد: ورقة لكل جدول (التلاميذ، الأساتذة،
/// الأفواج، المدفوعات، المصاريف...). مع أوراق الحضور PDF هي النسخ الاحتياطية الوحيدة للتطبيق
/// (طلب صاحب المشروع 2026-12-13: «النسخ الاحتياطي PDF وإكسل فقط، تلقائي تماماً»).
///
/// يُكتب ملف واحد في اليوم `بيانات-YYYY-MM-DD.xlsx` في المجلد المعطى، ويُحتفظ بآخر [keep] ملفاً.
class SchoolDataWorkbook {
  SchoolDataWorkbook({
    required this.db,
    required this.preferences,
    DateTime Function()? clock,
    this.keep = 30,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DevicePreferences preferences;
  final DateTime Function() _clock;

  /// عدد الأيام المحفوظة في المجلد.
  final int keep;

  /// تاريخ آخر نسخة كُتبت على هذا الجهاز.
  static const String lastDateKey = 'school_data_xlsx_date';

  /// المجلد الفرعي للنسخ داخل مجلد Excel.
  static const String subfolder = 'بيانات المدرسة';

  /// جداول داخلية للتطبيق (المزامنة، الجلسة، كلمات السر المحلية، الطوابير) لا تُصدَّر.
  static const Set<String> _skipped = {
    'outbox',
    'sync_state',
    'device_session',
    'local_credentials',
    'device_info',
    'upload_queue',
    'pending_accounts',
    'undo_entries',
    'deleted_records',
  };

  /// أسماء الأوراق بالعربية لما يعرفه المدير؛ وغيرها باسم الجدول.
  static const Map<String, String> sheetNames = {
    'settings': 'الإعدادات',
    'levels': 'السنوات الدراسية',
    'transport_lines': 'خطوط النقل',
    'parents': 'الأولياء',
    'students': 'التلاميذ',
    'guardian_students': 'الأولياء والتلاميذ',
    'activities': 'النشاطات',
    'join_requests': 'طلبات التسجيل',
    'contacts': 'دليل الهواتف',
    'subjects': 'المواد',
    'rooms': 'القاعات',
    'teachers': 'الأساتذة',
    'teacher_subjects': 'مواد الأساتذة',
    'workers': 'العمال',
    'groups': 'الأفواج',
    'group_slots': 'مواعيد الأفواج',
    'group_students': 'تلاميذ الأفواج',
    'waiting_lists': 'قوائم الانتظار',
    'waiting_entries': 'المنتظرون',
    'sessions': 'الحصص',
    'session_guests': 'ضيوف الحصص',
    'attendance': 'الحضور',
    'teacher_attendance': 'حضور الأساتذة',
    'worker_attendance': 'حضور العمال',
    'session_requests': 'طلبات الحصص',
    'payments': 'المدفوعات',
    'student_credits': 'أرصدة التلاميذ',
    'registration_fees': 'حقوق التسجيل',
    'teacher_payouts': 'مستحقات الأساتذة',
    'teacher_payments': 'دفع الأساتذة',
    'staff_debts': 'ديون العمال',
    'expense_categories': 'أنواع المصاريف',
    'expenses': 'المصاريف',
    'sms_queue': 'الرسائل',
    'sms_templates': 'نماذج الرسائل',
    'chat_rooms': 'المحادثات',
    'chat_members': 'أعضاء المحادثات',
    'chat_messages': 'رسائل المحادثات',
    'grades': 'النقاط',
    'group_files': 'ملفات الأفواج',
    'notifications': 'الإشعارات',
    'user_accounts': 'الحسابات',
    'audit_log': 'سجل العمليات',
    'school_classes': 'الأقسام',
    'class_periods': 'برنامج الأقسام',
    'class_students': 'تلاميذ الأقسام',
    'class_sessions': 'حصص الأقسام',
    'class_attendance': 'حضور الأقسام',
    'class_fee_periods': 'فترات رسوم الأقسام',
    'class_fee_payments': 'دفع رسوم الأقسام',
    'teacher_pay_rules': 'قواعد أجر الأساتذة',
    'class_teacher_payments': 'أجر أساتذة الأقسام',
    'student_notes': 'ملاحظات التلاميذ',
    'school_events': 'الفعاليات',
    'event_participants': 'المشاركون في الفعاليات',
    'event_payments': 'دفعات الفعاليات',
    'event_expenses': 'مصاريف الفعاليات',
  };

  /// أعمدة لا تُصدَّر (معرّفات حسابات الدخول ورموز الدخول).
  static const Set<String> _skippedColumns = {'auth_user_id', 'password_hash'};

  /// رسائل بيانات الدخول: يبقى سطر الرسالة وحالتها، ولا يُكتب نصها (فيه كلمة السر) في ملف على القرص.
  static const Set<String> _credentialKinds = {
    SmsTemplateKeys.accountCreated,
    SmsTemplateKeys.passwordReset,
  };

  static Object? _exported(String table, String column, QueryRow row) =>
      table == 'sms_queue' &&
          column == 'message' &&
          _credentialKinds.contains(row.data['kind'])
      ? '(بيانات دخول)'
      : row.data[column];

  /// اسم ملف يوم [date].
  static String fileNameFor(DateTime date) =>
      'بيانات-${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}.xlsx';

  /// يكتب نسخة اليوم في `[folder]/بيانات المدرسة/` إن لم تُكتب بعد ويعيد الملف، وإلا `null`.
  /// [force] يعيد كتابتها ولو كُتبت اليوم.
  Future<File?> runDaily(String folder, {bool force = false}) async {
    final now = _clock();
    final today = fileNameFor(now);
    if (!force && await preferences.read(lastDateKey) == today) return null;
    final directory = Directory(p.join(folder, subfolder));
    await directory.create(recursive: true);
    final bytes = await build();
    final file = File(p.join(directory.path, today));
    await file.writeAsBytes(bytes, flush: true);
    await preferences.write(lastDateKey, today);
    await _prune(directory);
    return file;
  }

  /// ملف نسخة اليوم في [folder] (قد لا يكون موجوداً بعد).
  File todayFile(String folder) =>
      File(p.join(folder, subfolder, fileNameFor(_clock())));

  Future<void> _prune(Directory directory) async {
    final files = <File>[
      await for (final entity in directory.list())
        if (entity is File &&
            RegExp(r'^بيانات-\d{4}-\d{2}-\d{2}\.xlsx$')
                .hasMatch(p.basename(entity.path)))
          entity,
    ]..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    for (final old in files.skip(keep)) {
      try {
        await old.delete();
      } on FileSystemException {
        // ملف مفتوح في Excel على Windows: يُحذف في جولة قادمة.
      }
    }
  }

  /// يقرأ الجداول ويبني الملف (البناء نفسه في isolate كي لا يتوقف التطبيق).
  Future<Uint8List> build() async {
    final tables = <Map<String, Object?>>[];
    for (final table in db.allTables) {
      final name = table.actualTableName;
      if (_skipped.contains(name)) continue;
      final columns = [
        for (final column in table.$columns)
          if (!_skippedColumns.contains(column.name)) column.name,
      ];
      final hasDeleted = columns.contains('deleted_at');
      final rows = await db
          .customSelect(
            'SELECT ${columns.map((c) => '"$c"').join(', ')} FROM "$name"'
            '${hasDeleted ? ' WHERE deleted_at IS NULL' : ''}',
            readsFrom: {table},
          )
          .get();
      tables.add({
        'name': name,
        'sheet': sheetNames[name] ?? name,
        'columns': columns,
        'rows': [
          for (final row in rows)
            [for (final c in columns) _exported(name, c, row)],
        ],
      });
    }
    return Isolate.run(() => buildSync(tables));
  }

  /// يبني الملف من جداول جاهزة: ورقة فهرس بعدد الصفوف ثم ورقة لكل جدول.
  static Uint8List buildSync(List<Map<String, Object?>> tables) {
    final workbook = Excel.createExcel();
    workbook.rename('Sheet1', 'الفهرس');
    final index = workbook['الفهرس']..isRTL = true;
    index.appendRow([TextCellValue('الورقة'), TextCellValue('عدد الصفوف')]);
    final used = <String>{'الفهرس'};
    for (final table in tables) {
      var sheetName = _sheetName(table['sheet']! as String);
      for (var n = 2; used.contains(sheetName); n++) {
        sheetName = _sheetName('${table['sheet']} $n');
      }
      used.add(sheetName);
      final columns = (table['columns']! as List).cast<String>();
      final rows = (table['rows']! as List).cast<List<Object?>>();
      index.appendRow([TextCellValue(sheetName), IntCellValue(rows.length)]);
      final sheet = workbook[sheetName]..isRTL = true;
      // تفصيل فوج كبير (راتب أستاذ بمئات التلاميذ) أطول مما تقبله خلية: تتمته في أعمدة بجانبه.
      final parts = [
        for (var c = 0; c < columns.length; c++)
          rows.fold<int>(1, (most, row) => math.max(most, _parts(row[c]))),
      ];
      sheet.appendRow([
        for (var c = 0; c < columns.length; c++)
          for (var part = 1; part <= parts[c]; part++)
            TextCellValue(part == 1 ? columns[c] : '${columns[c]} ($part)'),
      ]);
      for (final row in rows) {
        sheet.appendRow([
          for (var c = 0; c < columns.length; c++)
            if (parts[c] == 1)
              _cell(row[c])
            else
              for (var part = 0; part < parts[c]; part++)
                _cell(_part(row[c], part)),
        ]);
      }
    }
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('تعذّر إنشاء ملف Excel');
    return Uint8List.fromList(bytes);
  }

  /// أقصى ما تقبله خلية Excel الواحدة من الحروف: ما زاد يُفسد الملف عند فتحه في Excel.
  static const int maxCellLength = 32767;

  /// موضع بداية الجزء [part]: لا يُقطع رمز من وحدتين (إيموجي) في نصفه.
  static int _partStart(String value, int part) {
    final at = part * _partLength;
    if (at >= value.length) return value.length;
    return at > 0 && value.codeUnitAt(at) & 0xFC00 == 0xDC00 ? at - 1 : at;
  }

  static const int _partLength = maxCellLength - 1;

  /// عدد الخلايا التي يحتاجها [value].
  static int _parts(Object? value) =>
      value is String && value.length > maxCellLength
      ? (value.length / _partLength).ceil()
      : 1;

  /// الجزء [part] (من صفر) من [value] كما هو إن كان قصيراً.
  static Object? _part(Object? value, int part) {
    if (value is! String || value.length <= maxCellLength) {
      return part == 0 ? value : null;
    }
    final start = _partStart(value, part);
    if (start >= value.length) return null;
    return value.substring(start, _partStart(value, part + 1));
  }

  static CellValue? _cell(Object? value) => switch (value) {
    null => null,
    final int v => IntCellValue(v),
    final double v => DoubleCellValue(v),
    final bool v => BoolCellValue(v),
    _ => TextCellValue('$value'),
  };

  /// اسم ورقة صالح في Excel: 31 حرفاً على الأكثر وبلا الرموز الممنوعة.
  static String _sheetName(String raw) {
    final clean = raw.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
    return clean.length <= 31 ? clean : clean.substring(0, 31);
  }
}

/// مجلدا النسخ الاحتياطي التلقائي على هذا الجهاز: `PDF` لأرشيف سجل الحضور و`Excel` لأوراق
/// الحضور ونسخة بيانات المدرسة اليومية، داخل مجلد «نسخ المدرسة الاحتياطية» في مستندات الجهاز.
/// يُضبطان وحدهما عند أول تشغيل دون أن يختار المدير شيئاً، ويبقى له تغيير مكانهما من الإعدادات.
abstract final class AutoBackupFolders {
  static const String rootName = 'نسخ المدرسة الاحتياطية';

  /// يضبط ما لم يُضبط من المجلدين (يُنشأ ويُجرَّب الكتابة فيه). [documents] مجلد المستندات.
  static Future<void> ensure(
    DevicePreferences preferences, {
    Future<String> Function()? documents,
    DateTime Function()? clock,
  }) async {
    final pdf = await preferences.read(AttendanceArchiveService.folderKey);
    final excel = await preferences.read(AttendanceWorkbookService.folderKey);
    if (pdf != null && excel != null) return;
    final root = p.join(
      await (documents ??
          () async => (await getApplicationDocumentsDirectory()).path)(),
      rootName,
    );
    if (pdf == null) {
      final folder = await _prepare(p.join(root, 'PDF'));
      await preferences.write(AttendanceArchiveService.folderKey, folder);
      if (await preferences.read(AttendanceArchiveService.sinceKey) == null) {
        await preferences.write(
          AttendanceArchiveService.sinceKey,
          '${(clock ?? DateTime.now)().millisecondsSinceEpoch}',
        );
      }
    }
    if (excel == null) {
      final folder = await _prepare(p.join(root, 'Excel'));
      await preferences.write(AttendanceWorkbookService.folderKey, folder);
      await preferences.write(AttendanceWorkbookService.sinceKey, null);
    }
  }

  static Future<String> _prepare(String path) async {
    await Directory(path).create(recursive: true);
    final probe = File(p.join(path, '.write-test'));
    await probe.writeAsString('ok', flush: true);
    await probe.delete();
    return path;
  }
}
