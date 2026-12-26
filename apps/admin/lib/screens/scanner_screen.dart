import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'system_scanner.dart';

/// سجل مسح في قائمة الجلسة.
class ScanEntry {
  const ScanEntry({
    required this.time,
    required this.name,
    required this.presentation,
  });

  final DateTime time;
  final String name;
  final ScanPresentation presentation;
}

/// صورة صاحب الرمز من ملفه المحلي إن وُجد.
ImageProvider? scanPhoto(QrEntry? owner) {
  final path = owner?.photoLocalPath;
  if (path == null || path.isEmpty) return null;
  return FileImage(File(path));
}

/// لون خلفية الحالة (الأخضر والبرتقالي والأحمر) مع نص يبقى مقروءاً.
Color scanToneColor(ClayPalette p, ClayTone tone) => switch (tone) {
  ClayTone.success => p.status.success,
  ClayTone.warning => p.status.warning,
  ClayTone.danger => p.status.danger,
  ClayTone.info => p.status.info,
  ClayTone.excused => p.status.excused,
  ClayTone.neutral => p.accent,
};

/// ماسح الهاتف: الكاميرا تبقى شغّالة، وكل رمز يُعالج فوراً
/// ويُعرض أخضر (حاضر) أو برتقالياً (عليه مستحقات) أو أحمر (لا حصة له) مع
/// صوت واهتزاز، ويسجَّل في قائمة أسفل الشاشة.
class ScannerScreen extends ConsumerStatefulWidget {
  const ScannerScreen({
    this.indexRefreshAfter = const Duration(seconds: 10),
    this.openPhoneScanner = false,
    this.embedded = false,
    super.key,
  });

  /// تبويب «الماسح» في شريط الهاتف: الشريط العلوي للهيكل، فلا شريط ولا زر رجوع هنا.
  final bool embedded;

  /// أقل مدة بين تحديثين لفهرس الرموز عند ظهور رمز مجهول.
  final Duration indexRefreshAfter;

  /// يُفتح ماسح الهاتف الأصلي فور فتح الشاشة (زر «ماسح الهاتف» في اللوحة) حيث يوجد.
  final bool openPhoneScanner;

  @override
  ConsumerState<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<ScannerScreen> {
  static const int _historyLimit = 30;

  late final ScanService _service = ref.read(scanServiceProvider);
  late final ScanFeedback _feedback = ref.read(scanFeedbackProvider);
  late final SystemBarcodeScanner _system = ref.read(
    systemBarcodeScannerProvider,
  );
  QrCodeSource? _source;
  StreamSubscription<String>? _subscription;
  Future<void> _queue = Future<void>.value();
  DateTime _indexLoadedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _ready = false;
  bool _disposed = false;
  bool _systemOpen = false;

  ScanEntry? _last;
  QrEntry? _lastOwner;
  final List<ScanEntry> _history = [];

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    await _loadIndex();
    if (widget.openPhoneScanner && _system.available) {
      if (mounted) setState(() => _ready = true);
      await _useSystemScanner();
      return;
    }
    await _startCamera();
  }

  Future<void> _startCamera() async {
    final factory = ref.read(qrCameraFactoryProvider);
    if (_disposed) return;
    if (factory == null) {
      if (mounted) setState(() => _ready = true);
      return;
    }
    final source = factory();
    _source = source;
    _subscription = source.codes.listen(_enqueue);
    // المعاينة تُبنى قبل التشغيل: الكاميرا (mobile_scanner) ترفض البدء ما لم تكن معاينتها على
    // الشاشة، فكانت الشاشة تبقى في «جارٍ التحميل» ولا تعمل الكاميرا (R32).
    if (mounted) setState(() => _ready = true);
    try {
      await source.start();
    } on Object {
      // المعاينة نفسها تعرض سبب التعذّر (صلاحية مرفوضة أو كاميرا مشغولة)، وتبقى بقية الشاشة تعمل.
    }
  }

  /// يحرّر الكاميرا (ماسح الهاتف الأصلي يحتاجها).
  Future<void> _stopCamera() async {
    final source = _source;
    final subscription = _subscription;
    _source = null;
    _subscription = null;
    if (mounted) setState(() {});
    unawaited(subscription?.cancel());
    await source?.dispose();
  }

  Future<void> _loadIndex() async {
    await _service.loadIndex();
    _indexLoadedAt = DateTime.now();
  }

  /// الرموز تُعالج بالتتابع فلا يتداخل مسحان.
  void _enqueue(String raw) {
    _queue = _queue.then((_) => _handle(raw));
  }

  Future<void> _handle(String raw) async {
    if (_disposed) return;
    final now = DateTime.now();
    var result = await _service.scan(raw, now: now);
    // رمز مجهول قد يكون لتلميذ سُجّل بعد فتح الشاشة: يُحدَّث الفهرس مرة
    // (بحد أدنى بين تحديثين) ثم يُعاد المسح.
    if (result.outcome == ScanOutcome.unknown &&
        now.difference(_indexLoadedAt) >= widget.indexRefreshAfter) {
      await _loadIndex();
      result = await _service.scan(raw, now: now);
    }
    final presentation = ScanPresentation.of(result);
    if (presentation == null || _disposed) return;
    unawaited(presentation.play(_feedback));
    final entry = ScanEntry(
      time: now,
      name: result.owner?.name ?? tr('غير معروف'),
      presentation: presentation,
    );
    if (!mounted) return;
    setState(() {
      _last = entry;
      _lastOwner = result.owner;
      _history.insert(0, entry);
      if (_history.length > _historyLimit) _history.removeLast();
    });
  }

  /// ماسح الهاتف الأصلي: يُفتح مرة بعد مرة (رمز بعد رمز) حتى يغلقه المستخدم.
  Future<void> _useSystemScanner() async {
    if (_systemOpen) return;
    setState(() => _systemOpen = true);
    await _stopCamera();
    try {
      while (mounted && !_disposed) {
        final code = await _system.scan();
        if (code == null || code.trim().isEmpty) break;
        _enqueue(code);
        await _queue;
        // تظهر النتيجة ويُسمع صوتها قبل فتح الماسح للرمز التالي.
        await Future<void>.delayed(const Duration(milliseconds: 900));
      }
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('تعذّر فتح ماسح الهاتف ({0}). استعمل الكاميرا هنا.', [
                error.message ?? error.code,
              ]),
            ),
          ),
        );
      }
    } finally {
      if (!_disposed) {
        await _startCamera();
        if (mounted) setState(() => _systemOpen = false);
      }
    }
  }

  /// بطاقة تالفة أو منسية: البحث بالاسم أو كتابة الرمز.
  Future<void> _manualEntry() async {
    await _loadIndex();
    if (!mounted) return;
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ManualScanSheet(service: _service),
    );
    if (code != null && code.trim().isNotEmpty) _enqueue(code);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    unawaited(_source?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final actions = <Widget>[
      if (_system.available)
        IconButton(
          tooltip: tr('ماسح الهاتف'),
          icon: const ClayIcon(Icons.qr_code_scanner_outlined),
          onPressed: _systemOpen ? null : () => unawaited(_useSystemScanner()),
        ),
      IconButton(
        tooltip: tr('بحث بالاسم أو كتابة الرمز'),
        icon: const ClayIcon(ClayIcons.search),
        onPressed: () => unawaited(_manualEntry()),
      ),
    ];
    return Scaffold(
      appBar: widget.embedded
          ? null
          : ClayAppBar(title: tr('الماسح'), showBack: true, actions: actions),
      body: !_ready
          ? const ClayLoadingView()
          : Column(
              children: [
                if (widget.embedded)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                if (_system.available)
                  _SystemScannerBanner(
                    busy: _systemOpen,
                    onUse: () => unawaited(_useSystemScanner()),
                  ),
                Expanded(
                  flex: 5,
                  child: source == null
                      ? ClayEmptyView(
                          title: _systemOpen
                              ? tr('ماسح الهاتف مفتوح')
                              : tr('الكاميرا غير متاحة على هذا الجهاز'),
                          message: _systemOpen
                              ? tr('أغلقه للعودة إلى كاميرا التطبيق')
                              : tr(
                                  'استعمل ماسح الهاتف، أو قارئ الباركود الموصول بالحاسوب: يعمل في كل الشاشات',
                                ),
                          icon: ClayIcons.scan,
                        )
                      : ClipRect(child: source.buildPreview(context)),
                ),
                _ResultPanel(entry: _last, owner: _lastOwner),
                Expanded(
                  flex: 4,
                  child: _history.isEmpty
                      ? ClayEmptyView(
                          title: tr('وجّه الكاميرا نحو الرمز'),
                          message: tr(
                            'بطاقة تالفة أو منسية؟ ابحث بالاسم من زر البحث في الأعلى',
                          ),
                          icon: ClayIcons.scan,
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(
                            horizontal: ClaySpacing.screenPadding,
                          ),
                          itemCount: _history.length,
                          itemExtent: ClayRows.scaled(context, 64),
                          itemBuilder: (context, i) =>
                              _HistoryTile(entry: _history[i]),
                        ),
                ),
              ],
            ),
    );
  }
}

/// رسالة الهاتف: ماسح الهاتف الأصلي يقرأ الرموز الصغيرة والمقلوبة ويقرّب وحده.
class _SystemScannerBanner extends StatelessWidget {
  const _SystemScannerBanner({required this.busy, required this.onUse});

  final bool busy;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Material(
      color: p.surfacePressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.md,
          vertical: ClaySpacing.sm,
        ),
        child: Row(
          children: [
            ClayIcon(ClayIcons.scan, color: p.accent),
            const SizedBox(width: ClaySpacing.sm),
            Expanded(
              child: Text(
                tr(
                  'جرّب ماسح الباركود الأصلي في هاتفك: يقرّب وحده ويقرأ الرموز الصغيرة والمقلوبة بسرعة.',
                ),
                style: text.bodySmall,
              ),
            ),
            const SizedBox(width: ClaySpacing.sm),
            ClayButton(
              label: busy ? tr('مفتوح') : tr('ماسح الهاتف'),
              icon: ClayIcons.scan,
              onPressed: busy ? null : onUse,
            ),
          ],
        ),
      ),
    );
  }
}

/// البحث عن صاحب بطاقة بالاسم، أو كتابة رمزه.
class _ManualScanSheet extends StatefulWidget {
  const _ManualScanSheet({required this.service});

  final ScanService service;

  @override
  State<_ManualScanSheet> createState() => _ManualScanSheetState();
}

class _ManualScanSheetState extends State<_ManualScanSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final results = widget.service.search(_query);
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.only(
        left: ClaySpacing.screenPadding,
        right: ClaySpacing.screenPadding,
        bottom: insets.bottom + ClaySpacing.md,
      ),
      child: SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('بحث بالاسم أو كتابة الرمز'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: ClaySpacing.sm),
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                hintText: tr(
                  'اسم التلميذ أو الأستاذ أو العامل، أو رمز البطاقة',
                ),
                prefixIcon: const ClayIcon(ClayIcons.search),
              ),
              textInputAction: TextInputAction.done,
              onChanged: (value) => setState(() => _query = value),
              onSubmitted: (value) {
                final exact = results.length == 1 ? results.single.code : value;
                Navigator.of(context).pop(exact.trim());
              },
            ),
            const SizedBox(height: ClaySpacing.sm),
            Expanded(
              child: _query.trim().isEmpty
                  ? ClayEmptyView(
                      title: tr('اكتب بداية الاسم'),
                      icon: ClayIcons.search,
                    )
                  : results.isEmpty
                  ? ClayEmptyView(
                      title: tr('لا أحد بهذا الاسم'),
                      message: tr('اضغط «تم» لتجربة النص رمزاً'),
                      icon: ClayIcons.search,
                    )
                  : ListView(
                      children: [
                        for (final r in results)
                          ClayListTile(
                            title: r.owner.name,
                            subtitle: switch (r.owner.kind) {
                              QrOwnerKind.student => tr('تلميذ'),
                              QrOwnerKind.teacher => tr('أستاذ'),
                              QrOwnerKind.worker => tr('عامل'),
                              QrOwnerKind.guest => tr('ضيف'),
                            },
                            leading: ClayAvatar(
                              name: r.owner.name,
                              image: scanPhoto(r.owner),
                              size: 40,
                            ),
                            onTap: () => Navigator.of(context).pop(r.code),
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

/// لوحة آخر نتيجة بلون الحالة.
class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.entry, required this.owner});

  final ScanEntry? entry;
  final QrEntry? owner;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final e = entry;
    if (e == null) return const SizedBox(height: ClaySpacing.sm);
    final color = scanToneColor(p, e.presentation.tone);
    return Semantics(
      liveRegion: true,
      label: tr('{0}، {1}', [e.name, e.presentation.headline]),
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          color: color,
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: Row(
            children: [
              ClayAvatar(name: e.name, image: scanPhoto(owner), size: 56),
              const SizedBox(width: ClaySpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium!.copyWith(color: p.onAccent),
                    ),
                    Text(
                      e.presentation.headline,
                      style: text.titleSmall!.copyWith(color: p.onAccent),
                    ),
                    if (e.presentation.detail.isNotEmpty)
                      Text(
                        e.presentation.detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall!.copyWith(color: p.onAccent),
                      ),
                  ],
                ),
              ),
              ClayIcon(e.presentation.icon, color: p.onAccent, size: 32),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.entry});

  final ScanEntry entry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final hh = entry.time.hour.toString().padLeft(2, '0');
    final mm = entry.time.minute.toString().padLeft(2, '0');
    return ClayListTile(
      title: entry.name,
      subtitle: entry.presentation.headline,
      leading: ClayIcon(
        entry.presentation.icon,
        color: scanToneColor(p, entry.presentation.tone),
      ),
      trailing: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text('$hh:$mm', style: text.labelMedium),
        ),
      ],
    );
  }
}
