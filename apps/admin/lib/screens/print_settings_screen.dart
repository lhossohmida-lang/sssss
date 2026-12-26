import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// «إعدادات الطباعة»: لكل نوع ورقة طابعته على هذا الجهاز، والطباعة المباشرة، وتصميم الورقة.
class PrintSettingsScreen extends ConsumerWidget {
  const PrintSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final info = ref.watch(printCapabilitiesProvider).value;
    final printers = ref.watch(installedPrintersProvider);
    return Scaffold(
      appBar: ClayAppBar(title: tr('إعدادات الطباعة'), showBack: true),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              ClayCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClayIcon(Icons.info_outlined, color: p.accent),
                    const SizedBox(width: ClaySpacing.md),
                    Expanded(
                      child: Text(_platformNote(info), style: text.bodyMedium),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.lg),
              for (final kind in PrintDocKind.values) ...[
                _KindCard(
                  kind: kind,
                  info: info,
                  printers: printers.value ?? const [],
                  loadingPrinters: printers.isLoading,
                  onRefresh: () => ref.invalidate(installedPrintersProvider),
                ),
                const SizedBox(height: ClaySpacing.md),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _platformNote(PrintCapabilities? info) {
    if (kIsWeb) {
      return tr(
        'في المتصفح لا يرى التطبيق الطابعات: عند الطباعة تُفتح نافذة طباعة المتصفح وتختار منها الطابعة. مقاس الورقة وتصميمها يُطبَّقان كما تحددهما هنا.',
      );
    }
    if (info != null && info.canList && info.direct) {
      return tr(
        'هذه طابعات الجهاز المثبتة في نظامه (بتعريفاتها). اختر لكل ورقة طابعتها، وفعّل «طباعة مباشرة» لتُرسل إليها دون معاينة. الطابعة تُحفظ لهذا الجهاز وحده، والتصميم للمدرسة كلها.',
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return tr(
        'أندرويد لا يسمح للتطبيق باختيار الطابعة بنفسه: عند الطباعة تُفتح نافذة الطباعة في النظام وتختار منها الطابعة من خدمات الطباعة المثبتة (HP وEpson وCanon وMopria...)، ويتذكر الهاتف آخر طابعة. مقاس الورقة وتصميمها يُطبَّقان كما تحددهما هنا.',
      );
    }
    return tr(
      'هذا الجهاز لا يعرض طابعاته للتطبيق: تُفتح نافذة الطباعة في النظام وتختار منها الطابعة. مقاس الورقة وتصميمها يُطبَّقان كما تحددهما هنا.',
    );
  }
}

class _KindCard extends ConsumerStatefulWidget {
  const _KindCard({
    required this.kind,
    required this.info,
    required this.printers,
    required this.loadingPrinters,
    required this.onRefresh,
  });

  final PrintDocKind kind;
  final PrintCapabilities? info;
  final List<InstalledPrinter> printers;
  final bool loadingPrinters;
  final VoidCallback onRefresh;

  @override
  ConsumerState<_KindCard> createState() => _KindCardState();
}

class _KindCardState extends ConsumerState<_KindCard> {
  PrinterChoice? _printer;
  PrintLayout? _layout;
  bool _loaded = false;

  /// قيمة «نافذة الطباعة في النظام» في قائمة الطابعات.
  static const String _system = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final store = ref.read(printSettingsStoreProvider);
    final printer = await store.printer(widget.kind);
    final layout = await store.layout(widget.kind);
    if (!mounted) return;
    setState(() {
      _printer = printer;
      _layout = layout;
      _loaded = true;
    });
  }

  Future<void> _savePrinter(PrinterChoice? choice) async {
    await ref.read(printSettingsStoreProvider).savePrinter(widget.kind, choice);
    if (mounted) setState(() => _printer = choice);
  }

  Future<void> _testPrint() async {
    final bytes = await samplePrintPdf(ref, widget.kind);
    if (!mounted) return;
    await presentPrintable(
      context,
      kind: widget.kind,
      bytes: bytes,
      fileName: 'test-${widget.kind.code}.pdf',
      title: tr('طباعة تجريبية: {0}', [tr(widget.kind.label)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final canList = widget.info?.canList ?? false;
    final canDirect = !kIsWeb && (widget.info?.direct ?? false);
    final printer = _printer;
    final options = <ClayOption<String>>[
      ClayOption(value: _system, label: tr('نافذة الطباعة في النظام')),
      for (final printer in widget.printers)
        ClayOption(
          value: printer.url,
          label: printer.name,
          subtitle: printer.isDefault ? tr('الطابعة الافتراضية') : null,
        ),
      // طابعة محفوظة غير موجودة الآن (مطفأة أو أُزيلت): تبقى ظاهرة.
      if (printer != null && !widget.printers.any((x) => x.url == printer.url))
        ClayOption(
          value: printer.url,
          label: printer.name,
          subtitle: tr('غير متصلة الآن'),
        ),
    ];
    final layout = _layout;
    return ClayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr(widget.kind.label), style: text.titleMedium),
          const SizedBox(height: ClaySpacing.xs),
          Text(
            layout == null
                ? tr('بالشكل الأصلي')
                : tr('تصميم المدرسة · {0} ({1}×{2} مم)', [
                    tr(layout.paper.label),
                    layout.paper.widthMm.round(),
                    layout.paper.heightMm.round(),
                  ]),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
          const SizedBox(height: ClaySpacing.md),
          if (!_loaded)
            const LinearProgressIndicator()
          else if (canList) ...[
            Row(
              children: [
                Expanded(
                  child: ClayDropdown<String>(
                    label: tr('الطابعة على هذا الجهاز'),
                    value: printer?.url ?? _system,
                    searchable: widget.printers.length > 6,
                    options: options,
                    onChanged: (url) {
                      if (url == null || url == _system) {
                        unawaited(_savePrinter(null));
                        return;
                      }
                      final picked = widget.printers
                          .where((x) => x.url == url)
                          .firstOrNull;
                      unawaited(
                        _savePrinter(
                          PrinterChoice(
                            url: url,
                            name: picked?.name ?? printer?.name ?? url,
                            direct: printer?.direct ?? canDirect,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                IconButton(
                  tooltip: tr('تحديث قائمة الطابعات'),
                  onPressed: widget.loadingPrinters ? null : widget.onRefresh,
                  icon: const ClayIcon(Icons.refresh_outlined),
                ),
              ],
            ),
            if (printer != null && canDirect) ...[
              const SizedBox(height: ClaySpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('طباعة مباشرة دون معاينة'),
                      style: text.bodyMedium,
                    ),
                  ),
                  ClayToggle(
                    value: printer.direct,
                    semanticLabel: tr('طباعة مباشرة دون معاينة'),
                    onChanged: (value) => unawaited(
                      _savePrinter(
                        PrinterChoice(
                          url: printer.url,
                          name: printer.name,
                          direct: value,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ] else
            Text(
              tr('الطابعة تُختار من نافذة الطباعة عند كل طباعة.'),
              style: text.bodyMedium!.copyWith(color: p.textMuted),
            ),
          const SizedBox(height: ClaySpacing.md),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              ClayButton(
                label: tr('تصميم الورقة'),
                icon: Icons.dashboard_customize_outlined,
                kind: ClayButtonKind.secondary,
                onPressed: () async {
                  await context.push('/settings/printing/${widget.kind.code}');
                  if (mounted) await _load();
                },
              ),
              ClayButton(
                label: tr('طباعة تجريبية'),
                icon: Icons.print_outlined,
                kind: ClayButtonKind.secondary,
                onPressed: _testPrint,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// خط Cairo للأوراق العربية.
Future<Uint8List> cairoFont() async {
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  return font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes);
}

/// ورقة مثال لنوع [kind] بتصميم [layout] (أو تصميم المدرسة المحفوظ)، للمعاينة والطباعة التجريبية.
Future<Uint8List> samplePrintPdf(
  WidgetRef ref,
  PrintDocKind kind, {
  PrintLayout? layout,
}) async {
  final settings = await ref.read(settingsServiceProvider).load();
  final logoFile = await ref.read(logoServiceProvider).resolve();
  final logo = logoFile == null ? null : await logoFile.readAsBytes();
  final school = settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName;
  final chosen =
      layout ?? await ref.read(printSettingsStoreProvider).layout(kind);
  final font = await cairoFont();
  final now = DateTime.now();
  final date =
      '${DateKey.of(now)} ${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}';
  switch (kind) {
    case PrintDocKind.studentReceipt:
      return ReceiptPdf.build(
        ReceiptData(
          schoolName: school,
          schoolAddress: settings.schoolAddress,
          schoolPhone: settings.schoolPhone,
          receiptNumber: 'TEST-000001',
          dateText: date,
          studentName: 'تلميذ للتجربة',
          description: 'شهر — رياضيات · الفوج 1 · الدورة 1',
          amount: 2000,
          remaining: 0,
          receivedByName: 'المدير',
          startDate: DateKey.of(now),
          note: 'طباعة تجريبية',
          logo: logo,
        ),
        fontData: font,
        layout: chosen,
      );
    case PrintDocKind.teacherPay:
      return ReceiptPdf.build(
        ReceiptData.teacher(
          schoolName: school,
          schoolAddress: settings.schoolAddress,
          schoolPhone: settings.schoolPhone,
          receiptNumber: 'TEST-T00001',
          dateText: date,
          teacherName: 'أستاذ للتجربة',
          description: 'رياضيات · الفوج 1',
          amount: 6000,
          remainingAfter: 0,
          paidByName: 'المدير',
          note: 'طباعة تجريبية',
          logo: logo,
          statement: const TeacherStatement(
            cycles: [1],
            students: [
              (name: 'تلميذ أول', amount: 3000),
              (name: 'تلميذ ثان', amount: 3000),
            ],
            teacher: 6000,
          ),
        ),
        fontData: font,
        layout: chosen,
      );
    case PrintDocKind.attendance:
      final random = math.Random(3);
      const marks = ['ح', 'غ', 'ر', 'ح', 'ح', 'ح', '', ''];
      return GroupSheetPdf.build(
        GroupSheetData(
          schoolName: school,
          title: 'رياضيات · الفوج 1',
          subtitle: 'أستاذ للتجربة · السبت 10:00–11:30',
          cycleNumber: 1,
          sessionLabels: [
            for (var i = 1; i <= 8; i++)
              '$i\n${(i + 3).toString().padLeft(2, '0')}/12',
          ],
          rows: [
            for (var i = 1; i <= 12; i++)
              GroupSheetRow(
                name: 'تلميذ $i',
                marks: [
                  for (var s = 0; s < 8; s++)
                    marks[(s + random.nextInt(3)) % 8],
                ],
                paidSessions: const {0, 1, 2, 3},
                present: 4,
                paid: 2000,
                teacherAmount: 500,
                note: '',
              ),
          ],
          paidTotal: 24000,
          teacherTotal: 6000,
          teacherPending: 0,
          dateText: date,
        ),
        fontData: font,
        layout: chosen,
      );
  }
}
