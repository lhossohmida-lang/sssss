import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_navigation.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'qr_scanning.dart';

/// مسح متواصل لبطاقات التلاميذ من ورقة حضور: كل بطاقة تُسجَّل حاضرة ويظهر اسم صاحبها كبيراً، مع العدد
/// وآخر الأسماء وصوت واهتزاز. لا تُغلق الكاميرا حتى يغلقها المستخدم.
class AttendanceScanScreen extends ConsumerStatefulWidget {
  const AttendanceScanScreen({
    required this.source,
    required this.onScan,
    required this.counts,
    this.isDuring,
    super.key,
  });

  final QrCodeSource source;

  /// يسجّل صاحب الرمز ويقول ما حدث.
  final Future<CardScanResult> Function(String code) onScan;

  /// الحاضرون وعدد التلاميذ الآن (يُراقَب).
  final ({int present, int total})? Function(WidgetRef ref) counts;

  /// هل يُكتب مع المسح وقت دخول الآن؟ دونه لا وقت أصلاً (حصص الأقسام).
  final bool Function(DateTime now)? isDuring;

  /// بطاقة ما زالت أمام الكاميرا (أو رُفعت لحظة) لا تُقرأ من جديد: تُنسى بعد هذه المدة من آخر رؤية.
  static const Duration forgetAfter = Duration(seconds: 4);

  @override
  ConsumerState<AttendanceScanScreen> createState() =>
      _AttendanceScanScreenState();
}

class _Scan {
  const _Scan(this.view, this.time);

  final ScanPresentation view;
  final DateTime time;
}

class _AttendanceScanScreenState extends ConsumerState<AttendanceScanScreen> {
  static const int _historyLimit = 20;

  late final ScanFeedback _feedback = ref.read(scanFeedbackProvider);
  StreamSubscription<String>? _subscription;
  Future<void> _queue = Future<void>.value();
  final Map<String, Timer> _recent = {};
  final List<_Scan> _history = [];
  int _entered = 0;

  @override
  void initState() {
    super.initState();
    _subscription = widget.source.codes.listen(_onCode);
    // المعاينة نفسها تعرض سبب التعذّر (صلاحية مرفوضة أو كاميرا مشغولة).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.source.start().catchError((Object _) {}));
      }
    });
  }

  void _onCode(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return;
    final seen = _recent.remove(code);
    seen?.cancel();
    _recent[code] = Timer(
      AttendanceScanScreen.forgetAfter,
      () => _recent.remove(code),
    );
    // بالتتابع: لا يتداخل تسجيلان.
    if (seen == null) _queue = _queue.then((_) => _handle(code));
  }

  Future<void> _handle(String code) async {
    if (!mounted) return;
    ScanPresentation view;
    var entered = false;
    try {
      final result = await widget.onScan(code);
      entered = result.outcome == CardScanOutcome.present;
      view = _viewOf(result);
    } on ValidationException catch (e) {
      view = _failed(e.toString());
    } on Object {
      // تُقرأ من جديد فوراً إن أُعيدت أمام الكاميرا.
      _recent.remove(code)?.cancel();
      view = _failed(tr('أعد البطاقة أمام الكاميرا'));
    }
    if (!mounted) return;
    unawaited(view.play(_feedback));
    setState(() {
      if (entered) _entered++;
      _history.insert(0, _Scan(view, DateTime.now()));
      if (_history.length > _historyLimit) _history.removeLast();
    });
  }

  static ScanPresentation _failed(String detail) => ScanPresentation(
    headline: tr('لم يُسجَّل'),
    detail: detail,
    tone: ClayTone.danger,
    icon: ClayIcons.close,
  );

  ScanPresentation _viewOf(CardScanResult result) {
    final entered = result.enteredAt;
    final time = entered == null
        ? null
        : DateKey.formatMinutes(
            DateKey.minutesOf(DateTime.fromMillisecondsSinceEpoch(entered)),
          );
    final name = result.name ?? '';
    return switch (result.outcome) {
      CardScanOutcome.present => ScanPresentation(
        headline: name,
        detail: time != null
            ? tr('دخل {0}', [time])
            : widget.isDuring == null
            ? tr('حاضر')
            : tr('حاضر بلا وقت دخول: خارج وقت الحصة'),
        tone: ClayTone.success,
        icon: ClayIcons.check,
      ),
      CardScanOutcome.alreadyPresent => ScanPresentation(
        headline: name,
        detail: time == null
            ? tr('مسجَّل حاضراً من قبل')
            : result.timeAdded
            ? tr('كان مسجَّلاً حاضراً، وكُتب وقت دخوله الآن {0}', [time])
            : tr('مسجَّل من قبل: دخل {0}', [time]),
        tone: ClayTone.info,
        icon: ClayIcons.check,
      ),
      CardScanOutcome.excused => ScanPresentation(
        headline: name,
        detail: tr('غائب برخصة من الإدارة، وهي وحدها تغيّرها'),
        tone: ClayTone.warning,
        icon: ClayIcons.close,
      ),
      CardScanOutcome.notInSession => ScanPresentation(
        headline: name.isEmpty ? tr('ليس من هذه الحصة') : name,
        detail: tr('ليس من تلاميذ هذه الحصة، ولم يُسجَّل'),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
      CardScanOutcome.notStudent => ScanPresentation(
        headline: tr('ليست بطاقة تلميذ'),
        detail: tr('لم يُسجَّل شيء'),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
      CardScanOutcome.unknown => ScanPresentation(
        headline: tr('بطاقة غير معروفة'),
        detail: tr('ليست لتلميذ من هذه الحصة، ولم يُسجَّل شيء'),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
    };
  }

  @override
  void dispose() {
    for (final timer in _recent.values) {
      timer.cancel();
    }
    unawaited(_subscription?.cancel());
    unawaited(widget.source.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final counts = widget.counts(ref);
    final untimed = !(widget.isDuring?.call(DateTime.now()) ?? true);
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('مسح البطاقات'),
        leading: IconButton(
          key: const Key('scan-close'),
          tooltip: tr('إغلاق الكاميرا'),
          icon: ClayIcon(ClayIcons.close, color: p.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              flex: 5,
              child: ClipRect(child: widget.source.buildPreview(context)),
            ),
            _ResultPanel(view: _history.firstOrNull?.view),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.screenPadding,
                vertical: ClaySpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    counts == null
                        ? tr('دخل بالمسح: {0}', [_entered])
                        : tr('دخل بالمسح: {0} · الحاضرون {1} من {2}', [
                            _entered,
                            counts.present,
                            counts.total,
                          ]),
                    key: const Key('scan-count'),
                    style: text.titleSmall,
                  ),
                  if (untimed)
                    Text(
                      tr('خارج وقت الحصة: يُسجَّل الحضور بلا وقت دخول'),
                      style: text.bodySmall!.copyWith(color: p.status.warning),
                    ),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                ),
                // الأخير في اللوحة الكبيرة، وتحتها من سبقوه.
                itemCount: _history.isEmpty ? 0 : _history.length - 1,
                itemBuilder: (context, i) => _HistoryRow(scan: _history[i + 1]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// آخر بطاقة: الاسم كبيراً على لون الحالة.
class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.view});

  final ScanPresentation? view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final v = view;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('scan-result'),
        width: double.infinity,
        color: v == null ? p.surfacePressed : ClayBadge.colorOf(p, v.tone),
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.lg,
          vertical: ClaySpacing.md,
        ),
        child: v == null
            ? Text(
                tr('وجّه الكاميرا نحو بطاقة التلميذ'),
                textAlign: TextAlign.center,
                style: text.titleMedium,
              )
            : Row(
                children: [
                  ClayIcon(v.icon, color: p.onAccent, size: 40),
                  const SizedBox(width: ClaySpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.headline,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.displaySmall!.copyWith(color: p.onAccent),
                        ),
                        Text(
                          v.detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall!.copyWith(color: p.onAccent),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.scan});

  final _Scan scan;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Row(
        children: [
          ClayIcon(
            scan.view.icon,
            size: 20,
            color: ClayBadge.colorOf(p, scan.view.tone),
          ),
          const SizedBox(width: ClaySpacing.sm),
          Expanded(
            child: Text(
              scan.view.headline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyLarge,
            ),
          ),
          Text(
            DateKey.formatMinutes(DateKey.minutesOf(scan.time)),
            style: text.labelMedium!.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );
  }
}
