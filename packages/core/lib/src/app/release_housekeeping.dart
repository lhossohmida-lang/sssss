import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_update.dart';

/// ما وجده التطبيق عند فتحه عن نسخته: هل تغيّرت منذ آخر تشغيل، وهل فشل تحديث بدأه سابقاً.
@immutable
class ReleaseStartReport {
  const ReleaseStartReport({
    required this.currentTag,
    this.previousTag,
    this.versionChanged = false,
    this.notAppliedTag,
    this.installLog,
    this.removedFiles = 0,
  });

  /// النسخة التي تعمل الآن.
  final String currentTag;

  /// النسخة التي عملت في آخر تشغيل، أو `null` في أول تشغيل يُسجَّل.
  final String? previousTag;

  /// تغيّرت النسخة منذ آخر تشغيل (تحديث أو تثبيت نسخة أخرى): مُسحت بيانات النسخة السابقة.
  final bool versionChanged;

  /// تحديث بدأ تثبيته ولم يُطبَّق: ما زالت النسخة الأقدم تعمل بعده. `null` إن لم يحدث ذلك.
  final String? notAppliedTag;

  /// سجلّ المثبّت لذلك التحديث (Windows)، إن وُجد.
  final File? installLog;

  /// عدد الملفات التي حُذفت من بيانات النسخة السابقة.
  final int removedFiles;
}

/// يحفظ على الجهاز آخر نسخة عملت والتحديث الذي بدأ تثبيته، ويمسح عند تغيّر النسخة ما يخص النسخة السابقة.
///
/// «بيانات النسخة السابقة» هي ما يُنشأ للتحديث نفسه ولا يبقى له معنى بعده: ملفات المثبّت المنزَّلة وسجلّاته
/// (مجلدات [versionBound]). ملفات البرنامج القديمة يحذفها المثبّت نفسه على Windows (`[InstallDelete]` في
/// `tool/installer/admin.iss`). أما بيانات المدرسة (القاعدة والصور والربط) فليست من النسخة: تبقى، ولا تُمسح إلا
/// بزر «مسح بيانات هذا الجهاز».
class ReleaseHousekeeping {
  ReleaseHousekeeping({
    required this.ledger,
    this.versionBound = const [],
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// ملف JSON صغير خارج المجلدات الممسوحة.
  final File ledger;

  /// مجلدات تخص نسخة بعينها تُفرَّغ عند تغيّر النسخة.
  final List<Directory> versionBound;
  final DateTime Function() _clock;

  static const String _lastRunKey = 'last_run';
  static const String _pendingKey = 'pending_tag';
  static const String _pendingLogKey = 'pending_log';
  static const String _pendingAtKey = 'pending_at';

  /// يُستدعى مرة عند فتح التطبيق بوسم النسخة المثبّتة ([currentTag]، مثل `preview-36`).
  Future<ReleaseStartReport> onStart(String currentTag) async {
    final state = await _read();
    final previous = state[_lastRunKey] as String?;
    final pending = state[_pendingKey] as String?;
    final pendingLog = state[_pendingLogKey] as String?;

    String? notApplied;
    File? log;
    if (pending != null) {
      final expected = ReleaseVersion.tryParse(pending);
      final current = ReleaseVersion.tryParse(currentTag);
      // ما زالت تعمل نسخة أقدم من التي بدأ تثبيتها: لم يُطبَّق التحديث (أُلغي أو فشل أو ثُبِّت في مجلد آخر).
      if (expected != null && current != null && expected > current) {
        notApplied = pending;
        if (pendingLog != null) log = File(pendingLog);
      }
    }

    final changed = previous != currentTag;
    var removed = 0;
    if (changed) removed = await _clearVersionBound();

    await _write({_lastRunKey: currentTag});
    return ReleaseStartReport(
      currentTag: currentTag,
      previousTag: previous,
      versionChanged: changed && previous != null,
      notAppliedTag: notApplied,
      installLog: log != null && log.existsSync() ? log : null,
      removedFiles: removed,
    );
  }

  /// يُستدعى قبل بدء تثبيت [release] مباشرة: يتحقق التشغيل التالي من أن التحديث طُبِّق فعلاً.
  Future<void> markInstalling(UpdateRelease release, {File? log}) async {
    final state = await _read();
    await _write({
      ...state,
      _pendingKey: release.tag,
      _pendingLogKey: ?log?.path,
      _pendingAtKey: _clock().toUtc().toIso8601String(),
    });
  }

  Future<int> _clearVersionBound() async {
    var removed = 0;
    for (final directory in versionBound) {
      if (!await directory.exists()) continue;
      await for (final entity in directory.list(followLinks: false)) {
        try {
          if (entity is File) {
            await entity.delete();
            removed++;
          } else if (entity is Directory) {
            await entity.delete(recursive: true);
            removed++;
          }
        } on FileSystemException {
          // ملف مقفل الآن: يُحذف في التشغيل التالي بعد تحديث آخر.
        }
      }
    }
    return removed;
  }

  Future<Map<String, Object?>> _read() async {
    try {
      if (!await ledger.exists()) return {};
      final decoded = jsonDecode(await ledger.readAsString());
      if (decoded is Map<String, Object?>) return decoded;
    } on Object {
      // ملف تالف: يُعامل كأول تشغيل.
    }
    return {};
  }

  Future<void> _write(Map<String, Object?> state) async {
    try {
      await ledger.parent.create(recursive: true);
      await ledger.writeAsString(jsonEncode(state), flush: true);
    } on FileSystemException {
      // لا يمنع فتح التطبيق: أسوأ الأمر ألا يُكتشف تحديث لم يُطبَّق.
    }
  }
}
