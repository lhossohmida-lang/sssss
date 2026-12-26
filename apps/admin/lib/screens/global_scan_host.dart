import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'scanner_screen.dart';

/// بطاقة مسح ظاهرة فوق الشاشة: صاحب الرمز ونتيجة مسحه.
class ScanToastCard {
  ScanToastCard({
    required this.owner,
    required this.presentation,
    required this.at,
  });

  final QrEntry owner;
  final ScanPresentation presentation;
  final DateTime at;
}

/// المسح من أي مكان في تطبيق الإدارة: قارئ الباركود (USB أو Bluetooth) يعمل في كل الشاشات
/// والنوافذ، أياً كان العنصر الذي فيه المؤشر، دون أن تبقى أرقام الرمز في الحقل. كل مسح يسجّل ما
/// كانت تسجّله شاشة المدخل (حضور التلميذ، دخول الأستاذ أو العامل وخروجه، تذكرة الضيف) مع الصوت،
/// وتظهر صورة صاحب الرمز واسمه وحالته في بطاقة فوق الشاشة الحالية تزول وحدها بعد [cardLifetime]،
/// ولا تمنع اللمس ولا تغيّر الشاشة.
///
/// تعمل بعد الدخول لمن يملك صلاحية «الماسح».
class GlobalScanHost extends ConsumerWidget {
  const GlobalScanHost({
    this.cardLifetime = const Duration(seconds: 6),
    this.maxCards = 3,
    this.indexRefreshAfter = const Duration(seconds: 2),
    super.key,
  });

  final Duration cardLifetime;
  final int maxCards;
  final Duration indexRefreshAfter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider.select((s) => s.value));
    if (session == null ||
        session.mustChangePassword ||
        !session.policy.can(PermissionModule.scanner, PermissionAction.use)) {
      return const SizedBox.shrink();
    }
    return _ActiveScanHost(
      key: ValueKey(session.accountId),
      cardLifetime: cardLifetime,
      maxCards: maxCards,
      indexRefreshAfter: indexRefreshAfter,
    );
  }
}

class _ActiveScanHost extends ConsumerStatefulWidget {
  const _ActiveScanHost({
    required this.cardLifetime,
    required this.maxCards,
    required this.indexRefreshAfter,
    super.key,
  });

  final Duration cardLifetime;
  final int maxCards;
  final Duration indexRefreshAfter;

  @override
  ConsumerState<_ActiveScanHost> createState() => _ActiveScanHostState();
}

class _ActiveScanHostState extends ConsumerState<_ActiveScanHost> {
  late final ScanService _service = ref.read(scanServiceProvider);
  late final ScanFeedback _feedback = ref.read(scanFeedbackProvider);

  QrCodeSource? _reader;
  StreamSubscription<String>? _codes;
  Future<void> _queue = Future<void>.value();
  DateTime _indexLoadedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  final List<ScanToastCard> _cards = [];
  final Map<ScanToastCard, Timer> _timers = {};

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final reader = ref.read(usbReaderFactoryProvider)();
    _reader = reader;
    _codes = reader.codes.listen(_enqueue);
    await reader.start();
    await _loadIndex();
  }

  Future<void> _loadIndex() async {
    await _service.loadIndex();
    _indexLoadedAt = DateTime.now();
  }

  /// الرموز تُعالج بالتتابع فلا يتداخل مسحان.
  void _enqueue(String raw) {
    _queue = _queue.then((_) => _handle(raw)).catchError((Object _) {});
  }

  Future<void> _handle(String raw) async {
    if (_disposed) return;
    final now = DateTime.now();
    var result = await _service.scan(raw, now: now);
    // رمز مجهول قد يكون لشخص سُجّل بعد آخر تحميل للفهرس.
    if (result.outcome == ScanOutcome.unknown &&
        now.difference(_indexLoadedAt) >= widget.indexRefreshAfter) {
      await _loadIndex();
      result = await _service.scan(raw, now: now);
    }
    _show(result, now);
  }

  void _show(ScanResult result, DateTime at) {
    final presentation = ScanPresentation.of(result);
    if (presentation == null || _disposed) return;
    unawaited(presentation.play(_feedback));
    if (!mounted) return;
    final owner =
        result.owner ??
        QrEntry(kind: QrOwnerKind.student, id: '', name: tr('غير معروف'));
    final card = ScanToastCard(
      owner: owner,
      presentation: presentation,
      at: at,
    );
    setState(() {
      // مسح جديد لنفس الشخص يحل محل بطاقته السابقة.
      for (final old in _cards.where(
        (c) => owner.id.isNotEmpty && c.owner.id == owner.id,
      )) {
        _timers.remove(old)?.cancel();
      }
      _cards.removeWhere((c) => owner.id.isNotEmpty && c.owner.id == owner.id);
      _cards.insert(0, card);
      while (_cards.length > widget.maxCards) {
        _timers.remove(_cards.removeLast())?.cancel();
      }
    });
    _timers[card] = Timer(widget.cardLifetime, () => _expire(card));
  }

  void _expire(ScanToastCard card) {
    _timers.remove(card);
    if (!mounted) return;
    setState(() => _cards.remove(card));
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    unawaited(_codes?.cancel());
    unawaited(_reader?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_cards.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: AlignmentDirectional.topEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              top: kToolbarHeight + ClaySpacing.sm,
              end: ClaySpacing.md,
              start: ClaySpacing.md,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final card in _cards)
                    Padding(
                      key: ObjectKey(card),
                      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                      child: _ScanToast(card: card),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// بطاقة نتيجة المسح: الصورة كبيرة، والاسم، والحالة بلونها.
class _ScanToast extends StatelessWidget {
  const _ScanToast({required this.card});

  final ScanToastCard card;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final tone = scanToneColor(p, card.presentation.tone);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 180),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * -12),
          child: child,
        ),
      ),
      child: Semantics(
        liveRegion: true,
        label: tr('{0}، {1}', [card.owner.name, card.presentation.headline]),
        child: ExcludeSemantics(
          child: Material(
            color: tone,
            elevation: 8,
            borderRadius: BorderRadius.circular(ClayRadius.lg),
            child: Padding(
              padding: const EdgeInsets.all(ClaySpacing.md),
              child: Row(
                children: [
                  ClayAvatar(
                    name: card.owner.name,
                    image: scanPhoto(card.owner),
                    size: 72,
                  ),
                  const SizedBox(width: ClaySpacing.md),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          card.owner.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium!.copyWith(color: p.onAccent),
                        ),
                        Text(
                          card.presentation.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall!.copyWith(color: p.onAccent),
                        ),
                        if (card.presentation.detail.isNotEmpty)
                          Text(
                            card.presentation.detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall!.copyWith(color: p.onAccent),
                          ),
                      ],
                    ),
                  ),
                  ClayIcon(card.presentation.icon, color: p.onAccent, size: 28),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
