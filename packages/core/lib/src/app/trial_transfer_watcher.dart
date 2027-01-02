import 'dart:async';

import '../auth/auth_service.dart';
import '../auth/auth_session.dart';
import '../data/remote/sync_coordinator.dart';
import '../domain/enums.dart';
import 'local_state.dart';
import 'school_license.dart';
import 'trial_transfer.dart';

/// ينتظر أول مزامنة ناجحة لصاحب المدرسة، ثم يحاول نقل بيانات «تجريب البرنامج» إليها.
///
/// الانتظار ضروري: قبل أول مزامنة لا يُعرف إن كانت المدرسة على الخادم فارغة؛ ومن نُقلت إليه بيانات مدرسة فيها بياناتها من
/// جهاز آخر تتكرر عنده وتختلط. [attempt] يعيد `true` متى انتهى الأمر (نُقل أو لا شيء يُنقل) فلا تُعاد المحاولة، و`false` أو
/// يرمي ليُعاد بعد المزامنة الناجحة التالية.
class TrialTransferWatcher {
  TrialTransferWatcher({
    required this.auth,
    required this.coordinator,
    required this.attempt,
  }) {
    _subscription = auth.changes.listen(_onSession);
    _onSession(auth.current);
  }

  final AuthService auth;

  /// المنسّق الحالي (يتغير مع الجلسة)؛ `null` دون جلسة أو دون خادم.
  final SyncCoordinator? Function() coordinator;

  final Future<bool> Function() attempt;

  late final StreamSubscription<AuthSession?> _subscription;
  StreamSubscription<SyncStatus>? _syncWatch;
  String? _watchedFor;
  int? _lastSuccess;
  bool _busy = false;
  bool _finished = false;
  bool _disposed = false;

  void _onSession(AuthSession? session) {
    if (_finished || session == null || session.role != UserRole.owner) return;
    if (_watchedFor == session.accountId) return;
    _watchedFor = session.accountId;
    final sync = coordinator();
    if (sync == null) return;
    _lastSuccess = sync.status.lastSuccessAt;
    if (_lastSuccess != null) unawaited(_run());
    unawaited(_syncWatch?.cancel());
    _syncWatch = sync.statusStream.listen((status) {
      final at = status.lastSuccessAt;
      if (at == null || at == _lastSuccess) return;
      _lastSuccess = at;
      unawaited(_run());
    });
  }

  Future<void> _run() async {
    if (_busy || _finished || _disposed) return;
    _busy = true;
    try {
      if (await attempt()) {
        _finished = true;
        await _syncWatch?.cancel();
        _syncWatch = null;
        // ما نُقل يُرسل الآن لا بعد المهلة الدورية.
        coordinator()?.requestSync();
      }
    } on Object {
      // تُعاد بعد المزامنة الناجحة التالية.
    } finally {
      _busy = false;
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _syncWatch?.cancel();
    await _subscription.cancel();
  }
}

/// يقرّر وينفّذ نقل بيانات التجربة إلى مدرسة الجهاز الحقيقية الجديدة، مرة واحدة لكل جهاز. يعيد `true` متى انتهى الأمر
/// (نُقل، أو لا شيء يُنقل، أو ليست مدرسة جديدة من التجربة)، ويرمي عند تعذّر سؤال الدليل ليُعاد لاحقاً.
///
/// لا ينقل إلا لمدرسة ترخيصها عربون (جديدة): المدرسة المدفوعة كاملة القديمة أو غير المسجَّلة في الدليل ليست من التجربة.
/// وبعد النقل تُنهى التجربة نهائياً ويُسجَّل أنه تمّ.
Future<bool> transferTrialToSchool({
  required JsonBox box,
  required TrialStore store,
  required LicenseService? licenses,
  required String schoolUrl,
  required Future<TrialTransferResult> Function() importTrial,
}) async {
  if ((await box.read())?['done'] == true) return true;
  if ((await store.status()).phase == TrialPhase.none) return true;
  if (licenses == null) return true;
  final info = await licenses.fetch(schoolUrl);
  if (info == null || info.kind != LicenseKind.deposit) return true;
  final result = await importTrial();
  // مدرسة فيها بيانات لم يُنقل إليها شيء: تجربة جارية تبقى لصاحبها حتى نهاية أيامها.
  if (result.outcome != TrialTransferOutcome.schoolHasData) {
    await store.consume();
  }
  await box.write({
    'v': 1,
    'done': true,
    'outcome': result.outcome.name,
    'rows': result.rows,
  });
  return true;
}
