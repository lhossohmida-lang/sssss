import 'dart:async';

import 'package:drift/drift.dart';

import '../../app/private_text.dart';
import '../local/app_database.dart';
import 'file_store.dart';
import 'sync_engine.dart';
import 'upload_worker.dart';

/// حالة المزامنة كما تُعرض للمستخدم.
enum SyncPhase {
  /// كل شيء متزامن أو ينتظر الجولة التالية.
  idle,

  /// جولة مزامنة جارية.
  syncing,

  /// آخر جولة تعذّرت (لا إنترنت أو عطل في الخادم)، وستُعاد تلقائياً.
  offline,
}

class SyncStatus {
  const SyncStatus({
    this.phase = SyncPhase.idle,
    this.pending = 0,
    this.rejected = 0,
    this.message,
    this.lastSuccessAt,
  });

  final SyncPhase phase;

  /// عمليات محلية لم تصل الخادم بعد.
  final int pending;

  /// عمليات رفضها الخادم نهائياً وتحتاج مراجعة.
  final int rejected;

  /// سبب آخر تعذّر، إن وُجد.
  final String? message;

  /// وقت آخر جولة ناجحة (ميلي ثانية).
  final int? lastSuccessAt;
}

/// ينسّق المزامنة في الخلفية دون أن تنتظرها أي شاشة:
///
/// - كل كتابة محلية تطلب جولة بعد مهلة قصيرة (لتجميع الكتابات المتتالية).
/// - جولة دورية تسحب ما فات البث اللحظي.
/// - البث اللحظي يطبّق تغييرات الأجهزة الأخرى فور وصولها.
/// - الملفات المنتظرة تُرفع بعد كل جولة ناجحة.
///
/// لا تتداخل جولتان: الطلب أثناء جولة جارية يُسجَّل وتُعاد جولة بعدها.
class SyncCoordinator {
  SyncCoordinator(
    this.db,
    this.engine, {
    this.realtime,
    this.uploads,
    this.afterSync = const [],
    this.debounce = const Duration(milliseconds: 400),
    this.interval = const Duration(minutes: 2),
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final AppDatabase db;
  final SyncEngine engine;
  final RealtimeSource? realtime;
  final UploadWorker? uploads;

  /// أعمال تحتاج الخادم وتُنفَّذ بعد كل جولة ناجحة (مثل إنشاء الحسابات التي أُضيفت دون إنترنت).
  /// خطأ أحدها لا يوقف المزامنة.
  final List<Future<void> Function()> afterSync;
  final Duration debounce;
  final Duration interval;
  final int Function() _clock;

  final StreamController<SyncStatus> _status =
      StreamController<SyncStatus>.broadcast();
  SyncStatus _current = const SyncStatus();

  StreamSubscription<Object?>? _writes;
  StreamSubscription<RemoteChange>? _remoteChanges;
  Timer? _debounceTimer;
  Timer? _periodic;
  Timer? _retry;
  int _failures = 0;
  Future<void>? _running;
  bool _again = false;
  bool _started = false;

  /// بداية الجولة الجارية (أو الأخيرة)، وبداية آخر جولة اكتمل دفعها وسحبها بلا خطأ (ميلي ثانية).
  int? _roundStartedAt;
  int? _fullRoundStartedAt;

  /// آخر حالة معروفة.
  SyncStatus get status => _current;

  /// تدفق حالة المزامنة لعرضها في الواجهة.
  Stream<SyncStatus> get statusStream => _status.stream;

  /// يبدأ المزامنة في الخلفية ويطلب جولة أولى.
  void start() {
    if (_started) return;
    _started = true;
    _writes = db
        .tableUpdates(
          TableUpdateQuery.onTable(
            db.outbox,
            limitUpdateKind: UpdateKind.insert,
          ),
        )
        .listen((_) => requestSync());
    _remoteChanges = realtime?.changes().listen(
      (change) => unawaited(_applyLive(change)),
      onError: (Object _) => requestSync(),
    );
    _periodic = Timer.periodic(interval, (_) => requestSync());
    unawaited(_firstRound());
  }

  /// ما رفضه الخادم في تشغيل سابق يُعاد مرة عند كل تشغيل: قد يكون سببه زال (صلاحية أُعطيت، أو سجل وصل بعده).
  /// الخادم يتجاهل ما صار قديماً، وما رُفض من جديد يُركن كما كان.
  Future<void> _firstRound() async {
    try {
      await engine.retryRejected();
    } on Object catch (_) {
      // يبقى مركوناً.
    }
    requestSync();
  }

  /// جولة تعذّرت: تُعاد بعد 5 ثوان ثم أبعد فأبعد حتى الجولة الدورية، فلا ينتظر ما سُجّل دقيقتين بعد انقطاع قصير.
  void _retryLater() {
    if (!_started) return;
    final wait = Duration(seconds: 5 * (1 << (_failures > 4 ? 4 : _failures)));
    _failures++;
    _retry?.cancel();
    if (wait < interval) _retry = Timer(wait, requestSync);
  }

  /// تغيير لحظي من الخادم. إن رفضته قاعدة الجهاز (صف يشير إلى ما لم يُسحب بعد) يُترك للسحب التالي
  /// الذي لا يفرض الروابط، فلا ينهار التطبيق.
  Future<void> _applyLive(RemoteChange change) async {
    try {
      await engine.applyRemoteChange(change.table, change.row);
    } on Object catch (_) {
      requestSync();
    }
  }

  /// يطلب جولة مزامنة قريبة (تُجمَّع الطلبات المتتالية في جولة واحدة).
  void requestSync() {
    if (!_started) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(syncNow()));
  }

  /// ينفّذ جولة الآن وينتظرها. إن كانت جولة جارية تُعاد جولة بعدها.
  Future<void> syncNow() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final run = _runLoop().whenComplete(() => _running = null);
    _running = run;
    return run;
  }

  /// ينتظر جولة كاملة (دفع ثم سحب) حديثة، فيكون ما سجّلته بقية الأجهزة قد وصل إلى هذا الجهاز. تكفي جولة
  /// بدأت خلال الدقيقة الأخيرة، وإلا بدأت واحدة. يعيد `true` إن اكتملت.
  ///
  /// لا ينتظر بلا نهاية: يعيد `false` إن سكت الخادم مدة [timeout]، أو تعذّرت الجولات المعادة كل
  /// [retryEvery] طوالها (لا إنترنت). أما خادم يجيب وعنده الكثير (جهاز غاب طويلاً) فيُنتظر حتى يتم السحب.
  Future<bool> waitForFullRound({
    Duration timeout = const Duration(seconds: 30),
    Duration retryEvery = const Duration(seconds: 5),
  }) async {
    if (!_started) return false;
    final since = _clock() - const Duration(minutes: 1).inMilliseconds;
    bool done() => (_fullRoundStartedAt ?? since - 1) >= since;
    if (done()) return true;
    // جولة جارية حديثة تكفي؛ وجولة قديمة (بدأت قبل أن ينام الجهاز) تُعاد بعدها أخرى.
    if (_running == null || (_roundStartedAt ?? 0) < since) {
      unawaited(syncNow());
    }
    const step = Duration(milliseconds: 50);
    var responses = engine.responses;
    var silence = Duration.zero;
    var stopped = Duration.zero;
    var failures = 0;
    // تُعدّ الخطوات لا الساعة: نوم الجهاز أثناء الانتظار لا يُحسب من المهلة.
    while (_started) {
      await Future<void>.delayed(step);
      if (done()) return true;
      silence += step;
      if (engine.responses != responses) {
        responses = engine.responses;
        silence = Duration.zero;
      }
      if (silence >= timeout) return false;
      if (_running != null) {
        stopped = Duration.zero;
        continue;
      }
      stopped += step;
      if (stopped < retryEvery) continue;
      stopped = Duration.zero;
      failures++;
      if (retryEvery * failures >= timeout) return false;
      unawaited(syncNow());
    }
    return false;
  }

  Future<void> _runLoop() async {
    do {
      _again = false;
      _emit(
        SyncStatus(
          phase: SyncPhase.syncing,
          pending: _current.pending,
          rejected: _current.rejected,
          lastSuccessAt: _current.lastSuccessAt,
        ),
      );
      final startedAt = _roundStartedAt = _clock();
      SyncReport report;
      try {
        report = await engine.syncOnce();
        if (report.error == null) _fullRoundStartedAt = startedAt;
      } on Object catch (e) {
        // لا تنهار الجولة بخطأ غير متوقَّع: تُعرض كتعذّر مؤقت وتُعاد.
        report = SyncReport(
          pending: _current.pending,
          error: withoutPrivateData(e),
        );
      }
      final rejected = await engine.rejectedCount();
      if (report.error != null) {
        _emit(
          SyncStatus(
            phase: SyncPhase.offline,
            pending: report.pending,
            rejected: rejected,
            message: report.error,
            lastSuccessAt: _current.lastSuccessAt,
          ),
        );
        _retryLater();
        return;
      }
      _failures = 0;
      _retry?.cancel();
      // هذا المنسّق يرفع مخازن Supabase فقط. طابور Drive له اعتماد OAuth
      // ومخزن مستقل، ويعالجه تطبيق الإدارة بعد التحقق من حساب المالك.
      await uploads?.processPending(buckets: const {'photos', 'files'});
      for (final job in afterSync) {
        try {
          await job();
        } on Object catch (_) {
          // يُعاد في الجولة التالية.
        }
      }
      _emit(
        SyncStatus(
          pending: report.pending,
          rejected: rejected,
          lastSuccessAt: _clock(),
        ),
      );
    } while (_again && _started);
  }

  void _emit(SyncStatus status) {
    _current = status;
    if (!_status.isClosed) _status.add(status);
  }

  /// يوقف المزامنة وينتظر انتهاء الجولة الجارية.
  Future<void> stop() async {
    _started = false;
    _debounceTimer?.cancel();
    _periodic?.cancel();
    _retry?.cancel();
    await _writes?.cancel();
    await _remoteChanges?.cancel();
    await _running;
    await _status.close();
  }
}
