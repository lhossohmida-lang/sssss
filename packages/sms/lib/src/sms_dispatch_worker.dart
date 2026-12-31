import 'dart:async';

import 'sms_platform.dart';
import 'sms_queue_service.dart';
import 'sms_settings.dart';

class SmsDispatchReport {
  const SmsDispatchReport({
    this.sent = 0,
    this.failed = 0,
    this.retried = 0,
    this.deferredUntil,
    this.stopped = false,
    this.alreadyRunning = false,
  });

  final int sent;
  final int failed;
  final int retried;
  final DateTime? deferredUntil;
  final bool stopped;
  final bool alreadyRunning;
}

/// يفرغ الطابور على Android مع إبقاء خدمة مرئية ما دامت رسالة جاهزة. الفاصل بين رسالتين يفرضه الطابور
/// ([SmsQueueService.sendGap])، والعامل ينتظره والخدمة تعمل، فلا ينام الهاتف بينهما.
class SmsDispatchWorker {
  SmsDispatchWorker({
    required this.queue,
    required this.settings,
    required this.platform,
    this.isSender,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
    this.maxScheduledWait = const Duration(hours: 10),
  }) : _now = now ?? DateTime.now,
       _delay = delay ?? Future<void>.delayed;

  final SmsQueueService queue;
  final SmsSettingsService settings;
  final SmsDispatchPlatform platform;

  /// هل ما زال هذا الهاتف هو المرسل؟ تُسأل قبل كل رسالة: الجولة تدوم ساعات، وقد يُوقف الإرسال أو يُنقل أثناءها.
  final Future<bool> Function()? isSender;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  final Duration maxScheduledWait;

  /// بعد هذا العدد من الرسائل المرفوضة على التوالي يتوقف الإرسال ويُخبَر المدير: الإلحاح على شريحة أوقفها
  /// المتعامل يزيد الشبهة فيها.
  static const int maxRefusals = 3;
  static const String refusedMessage =
      'لم تخرج آخر 3 رسائل من هذه الشريحة. قد يكون المتعامل أوقفها أو نفد رصيدها: جرّب إرسال رسالة منها بيدك.';

  Future<SmsDispatchReport>? _activeRun;
  Completer<void>? _stopSignal;

  /// Starts one drain. A concurrent call joins the existing run.
  Future<SmsDispatchReport> start() {
    final active = _activeRun;
    if (active != null) {
      return active.then(
        (report) => SmsDispatchReport(
          sent: report.sent,
          failed: report.failed,
          retried: report.retried,
          deferredUntil: report.deferredUntil,
          stopped: report.stopped,
          alreadyRunning: true,
        ),
      );
    }
    _stopSignal = Completer<void>();
    final run = _drain();
    _activeRun = run;
    return run.whenComplete(() {
      _activeRun = null;
      _stopSignal = null;
    });
  }

  /// يوقف الدفعة بعد الرسالة الحالية أو أثناء الانتظار المبرمج.
  Future<void> stop() async {
    final signal = _stopSignal;
    if (signal != null && !signal.isCompleted) signal.complete();
    final active = _activeRun;
    if (active != null) await active;
  }

  Future<SmsDispatchReport> _drain() async {
    var serviceStarted = false;
    var sent = 0;
    var failed = 0;
    var retried = 0;
    DateTime? deferredUntil;
    var stopped = false;
    try {
      await queue.recoverInterruptedSends();
      if (!await queue.hasSendable()) return const SmsDispatchReport();
      // فحص بلا نافذة: طلب الإذن هنا يوقف الشاشة ويعيدها فيُطلب من جديد بلا نهاية.
      if (!await platform.hasPermissions()) {
        throw const SmsTransportException(
          'يلزم السماح بإرسال الرسائل وقراءة شرائح SIM',
          retryable: false,
          needsPermission: true,
        );
      }
      await _simSlot();
      await platform.startForegroundService();
      serviceStarted = true;

      var refusals = 0;
      while (true) {
        if (_stopSignal?.isCompleted ?? true) {
          stopped = true;
          break;
        }
        if (isSender != null && !await isSender!()) {
          stopped = true;
          break;
        }
        final slot = await _simSlot();
        final result = await queue.processNext((message) async {
          try {
            await platform.send(message, simSlotIndex: slot);
            refusals = 0;
          } catch (error) {
            // رقم غير صالح أو إذن ناقص ليس رفضاً من المتعامل.
            if (error is! SmsTransportException || error.retryable) refusals++;
            rethrow;
          }
        });
        if (refusals >= maxRefusals) {
          throw const SmsTransportException(refusedMessage);
        }
        switch (result.kind) {
          case SmsProcessKind.spaced:
            await _waitOrStop(result.scheduledAt!.difference(_now()));
            continue;
          case SmsProcessKind.empty:
            break;
          case SmsProcessKind.busy:
            stopped = true;
            break;
          case SmsProcessKind.sent:
            sent++;
            break;
          case SmsProcessKind.failed:
            failed++;
            break;
          case SmsProcessKind.retryScheduled:
            retried++;
            break;
          case SmsProcessKind.deferred:
            final at = result.scheduledAt;
            if (at == null) {
              stopped = true;
              break;
            }
            final wait = at.difference(_now());
            if (wait.isNegative || wait == Duration.zero) continue;
            if (wait > maxScheduledWait) {
              deferredUntil = at;
              break;
            }
            await _waitOrStop(wait);
            if (_stopSignal?.isCompleted ?? true) {
              stopped = true;
              break;
            }
            continue;
        }
        if (result.kind == SmsProcessKind.empty ||
            result.kind == SmsProcessKind.busy ||
            deferredUntil != null ||
            stopped) {
          break;
        }
      }
      return SmsDispatchReport(
        sent: sent,
        failed: failed,
        retried: retried,
        deferredUntil: deferredUntil,
        stopped: stopped,
      );
    } finally {
      if (serviceStarted) await platform.stopForegroundService();
    }
  }

  /// خانة شريحة الإرسال الآن، أو خطأ يشرح للمدير ما ينقص.
  Future<int> _simSlot() async {
    final sims = await platform.availableSimCards();
    if (sims.isEmpty) {
      throw const SmsTransportException(
        'لا توجد شريحة SIM نشطة تدعم إرسال الرسائل',
        retryable: false,
      );
    }
    final sim = _selectSim(sims, await settings.simSlotIndex());
    await queue.useSim(sim.subscriptionId);
    return sim.slotIndex;
  }

  SmsSimCard _selectSim(List<SmsSimCard> sims, int? configuredSlot) {
    if (configuredSlot != null) {
      for (final sim in sims) {
        if (sim.slotIndex == configuredSlot) return sim;
      }
      // خانة محفوظة من هاتف آخر أو شريحة نُزعت: في هاتف بشريحة واحدة لا داعي للسؤال.
      if (sims.length == 1) return sims.single;
      throw const SmsTransportException(
        'الشريحة المختارة غير متاحة؛ اختر شريحة نشطة من الإعدادات',
        retryable: false,
      );
    }
    if (sims.length == 1) return sims.single;
    throw const SmsTransportException(
      'في الهاتف أكثر من شريحة: اختر شريحة الإرسال من بطاقة الإرسال التلقائي',
      retryable: false,
    );
  }

  Future<void> _waitOrStop(Duration duration) async {
    final signal = _stopSignal;
    if (signal == null || signal.isCompleted) return;
    await Future.any([_delay(duration), signal.future]);
  }
}
