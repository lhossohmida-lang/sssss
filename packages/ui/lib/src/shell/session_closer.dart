import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:school_core/school_core.dart';

/// يغلق الحصص المنتهية دورياً: من لم يُسجَّل حضوره يصير غائباً (مهمة 2.12)، ثم تُنسخ سجلاتها PDF
/// إن ضُبط مجلد الأرشيف.
///
/// يعمل عند فتح التطبيق ثم كل [period]؛ فإن كان التطبيق مغلقاً وقت نهاية
/// الحصة فُرّغ ما فات عند أول فتح. لا يتداخل تشغيلان، ولا يوقفه خطأ طارئ.
///
/// ما فات قد يكون سُجّل على جهاز آخر أو من تطبيق الأستاذ، فأول تشغيل، وكل تشغيل بعد توقف أطول من
/// [longPause] (جهاز نام أو تطبيق بقي في الخلفية)، ينتظر [beforeClosing] قبل أن يكتب شيئاً.
class SessionCloser {
  SessionCloser(
    this.service, {
    this.period = const Duration(minutes: 1),
    this.classes,
    this.classFeeReminders,
    this.teacherNotes,
    this.studentEntries,
    this.beforeClosing,
    this.afterClosing,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AttendanceService service;
  final Duration period;

  /// حصص أقسام المدرسة الخاصة تُغلق بجانب حصص الأفواج (§4.13).
  final ClassAttendanceService? classes;

  /// التذكير الأسبوعي الآلي برسوم الأقسام (يقرّر بنفسه هل حان وهل هو مفعّل).
  final Future<int> Function(DateTime now)? classFeeReminders;

  /// رسائل ملاحظات الأساتذة الجديدة لأولياء الأمور (§4.16): تصل بالمزامنة فتوضع في الطابور هنا.
  final Future<int> Function(DateTime now)? teacherNotes;

  /// رسائل دخول من مسح بطاقاتهم هاتف الأستاذ أو ورقة الحصة: توضع على هاتف الإرسال وحده.
  final Future<int> Function(DateTime now)? studentEntries;

  /// يجلب ما سجّلته بقية الأجهزة قبل الإغلاق (جولة مزامنة كاملة بمهلة)؛ `null` دون خادم. فشله لا يمنع
  /// الإغلاق: العمل دون إنترنت يبقى كما هو.
  final Future<Object?> Function()? beforeClosing;

  /// يُستدعى بعد كل جولة إغلاق (حتى إن لم تُغلق حصة): أرشفة سجلات الحضور. فشله لا يوقف الإغلاق.
  final Future<AttendanceArchiveReport> Function()? afterClosing;
  final DateTime Function() _clock;

  /// توقف أطول من هذا بين تشغيلين يعني أن بيانات الجهاز قد تكون قديمة.
  static const Duration longPause = Duration(minutes: 5);

  /// وقت انتهاء آخر تشغيل، أو `null` قبل الأول.
  DateTime? _lastRun;

  Timer? _timer;
  bool _running = false;
  bool _disposed = false;

  /// آخر خطأ طرأ أثناء الإغلاق (للتشخيص).
  Object? lastError;

  /// آخر خطأ في أرشفة PDF (للتشخيص وللعرض في الإعدادات).
  Object? lastArchiveError;

  /// يبدأ العمل: تشغيل فوري ثم دوري.
  void start() {
    if (_timer != null || _disposed) return;
    unawaited(runOnce());
    _timer = Timer.periodic(period, (_) => unawaited(runOnce()));
  }

  /// يغلق ما استحق الآن. يعيد عدد الحصص المغلقة.
  Future<int> runOnce() async {
    if (_running || _disposed) return 0;
    _running = true;
    try {
      await _catchUp();
      if (_disposed) return 0;
      final now = _clock();
      var closed = await service.closeDueSessions(now);
      final classes = this.classes;
      if (classes != null) {
        closed += (await classes.closeDueSessions(now)).length;
      }
      await classFeeReminders?.call(now);
      await teacherNotes?.call(now);
      await studentEntries?.call(now);
      lastError = null;
      await _archive();
      return closed;
    } on Object catch (error) {
      lastError = error;
      debugPrint('تعذّر إغلاق الحصص المنتهية: ${withoutPrivateData(error)}');
      return 0;
    } finally {
      _lastRun = _clock();
      _running = false;
    }
  }

  /// ينتظر [beforeClosing] في أول تشغيل وبعد كل توقف طويل.
  Future<void> _catchUp() async {
    final wait = beforeClosing;
    if (wait == null) return;
    final last = _lastRun;
    if (last != null && _clock().difference(last).abs() <= longPause) return;
    try {
      await wait();
    } on Object catch (error) {
      debugPrint('تعذّر انتظار المزامنة: ${withoutPrivateData(error)}');
    }
  }

  Future<void> _archive() async {
    final archive = afterClosing;
    if (archive == null) return;
    try {
      final report = await archive();
      lastArchiveError = report.error;
      if (report.error != null) {
        debugPrint(
          'تعذّرت أرشفة سجل الحضور: ${withoutPrivateData(report.error)}',
        );
      }
    } on Object catch (error) {
      lastArchiveError = error;
      debugPrint('تعذّرت أرشفة سجل الحضور: ${withoutPrivateData(error)}');
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
