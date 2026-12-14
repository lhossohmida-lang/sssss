import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'event_providers.dart';

/// كل كم يُكنس من فاتت مهلته وهو لم يدفع.
const Duration eventSweepInterval = Duration(minutes: 15);

/// يكنس التسجيلات المؤقتة التي فاتت مهلتها دون دفع (فتُحذف أسماؤهم من الفعالية ويصل الوليَّ إشعار)
/// عند بدء الجلسة، وعند العودة إلى التطبيق، وكل [eventSweepInterval]، لمن يملك تعديل الفعاليات فقط.
///
/// الواجهة لا تنتظره: كل ما يُعرض يمرّ بالحالة الفعلية، فيختفي الاسم في وقته ولو دون كانس أو إنترنت.
class EventExpirySweeperLifecycle extends ConsumerStatefulWidget {
  const EventExpirySweeperLifecycle({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<EventExpirySweeperLifecycle> createState() =>
      _EventExpirySweeperLifecycleState();
}

class _EventExpirySweeperLifecycleState
    extends ConsumerState<EventExpirySweeperLifecycle>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // يبدأ الكنس أو يتوقف كلما تغيّرت صلاحية تعديل الفعاليات (دخول، خروج، تبديل مستخدم).
    ref.listenManual<bool>(
      sessionProvider.select(
        (s) =>
            s.value?.can(PermissionModule.events, PermissionAction.edit) ??
            false,
      ),
      (_, allowed) => _schedule(allowed),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_sweep());
  }

  void _schedule(bool allowed) {
    _timer?.cancel();
    _timer = null;
    if (!allowed) return;
    _timer = Timer.periodic(eventSweepInterval, (_) => unawaited(_sweep()));
    unawaited(_sweep());
  }

  bool get _allowed =>
      ref
          .read(sessionProvider)
          .value
          ?.can(PermissionModule.events, PermissionAction.edit) ??
      false;

  Future<void> _sweep() async {
    if (_running || !mounted || !_allowed) return;
    _running = true;
    try {
      final now = ref.read(eventClockProvider)().millisecondsSinceEpoch;
      await ref.read(eventExpiryServiceProvider).sweep(now);
    } on Object {
      // الكنس يعاد في الدورة التالية؛ لا يعطّل التطبيق.
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
