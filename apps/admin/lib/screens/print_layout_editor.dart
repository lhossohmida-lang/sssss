import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'print_settings_screen.dart';

/// من النقطة الطباعية إلى المليمتر (حجم الخط محفوظ بالنقطة).
const double _ptToMm = 25.4 / 72;

/// محرر تصميم ورقة: الورقة بمقاسها، وكل عنصر يُسحب بالإصبع أو الفأرة إلى مكانه ويُكبَّر من زاويته،
/// ويُضاف ويُحذف، ويُضبط خطه ومحاذاته. يُحفظ للمدرسة كلها.
class PrintLayoutEditorScreen extends ConsumerStatefulWidget {
  const PrintLayoutEditorScreen({required this.kind, super.key});

  final PrintDocKind kind;

  @override
  ConsumerState<PrintLayoutEditorScreen> createState() =>
      _PrintLayoutEditorScreenState();
}

class _PrintLayoutEditorScreenState
    extends ConsumerState<PrintLayoutEditorScreen> {
  PrintLayout? _layout;
  String? _selected;
  bool _dirty = false;
  bool _saving = false;
  final _width = TextEditingController();
  final _height = TextEditingController();
  final _rows = TextEditingController();
  final _text = TextEditingController();

  PrintDocKind get kind => widget.kind;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    _rows.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final layout = await ref
        .read(printSettingsStoreProvider)
        .layoutOrDefault(kind);
    if (!mounted) return;
    setState(() => _setLayout(layout, dirty: false));
  }

  void _setLayout(PrintLayout layout, {bool dirty = true}) {
    _layout = layout;
    _dirty = dirty;
    _width.text = layout.paper.widthMm.round().toString();
    _height.text = layout.paper.heightMm.round().toString();
    _rows.text = '${layout.rowsPerPage}';
  }

  PrintElement? get _current {
    final id = _selected;
    if (id == null) return null;
    return _layout?.elements.where((e) => e.id == id).firstOrNull;
  }

  void _update(PrintElement element) {
    final layout = _layout!;
    setState(() {
      _layout = layout.copyWith(
        elements: [
          for (final e in layout.elements)
            e.id == element.id ? element.clampTo(layout.paper) : e,
        ],
      );
      _dirty = true;
    });
  }

  void _select(String? id) {
    setState(() {
      _selected = id;
      final current = _current;
      if (current != null) _text.text = current.text;
    });
  }

  void _remove(String id) {
    final layout = _layout!;
    setState(() {
      _layout = layout.copyWith(
        elements: [
          for (final e in layout.elements)
            if (e.id != id) e,
        ],
      );
      _selected = null;
      _dirty = true;
    });
  }

  void _add(PrintElement element) {
    final layout = _layout!;
    setState(() {
      _layout = layout.copyWith(
        elements: [...layout.elements, element.clampTo(layout.paper)],
      );
      _selected = element.id;
      _text.text = element.text;
      _dirty = true;
    });
  }

  void _changePaper(PrintPaper paper) {
    final layout = _layout!;
    if (paper == layout.paper) return;
    setState(() => _setLayout(layout.resizedTo(paper)));
  }

  void _applyCustomSize() {
    final w = double.tryParse(_width.text.trim());
    final h = double.tryParse(_height.text.trim());
    if (w == null || h == null) return;
    _changePaper(PrintPaper.custom(w, h));
  }

  Future<void> _save() async {
    final layout = _layout;
    if (layout == null || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(printSettingsStoreProvider).saveLayout(layout);
      if (!mounted) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('حُفظ تصميم «{0}»', [tr(kind.label)]))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('العودة إلى الشكل الأصلي')),
        content: Text(
          tr('يُحذف تصميم «{0}» وتعود الورقة كما كانت.', [tr(kind.label)]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('إلغاء')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(tr('العودة إلى الأصل')),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await ref.read(printSettingsStoreProvider).resetLayout(kind);
    if (!mounted) return;
    setState(() {
      _selected = null;
      _setLayout(PrintLayout.defaultFor(kind), dirty: false);
    });
  }

  Future<void> _preview() async {
    final layout = _layout;
    if (layout == null) return;
    final bytes = await samplePrintPdf(ref, kind, layout: layout);
    if (!mounted) return;
    await presentPrintable(
      context,
      kind: kind,
      bytes: bytes,
      fileName: 'preview-${kind.code}.pdf',
      title: tr('معاينة: {0}', [tr(kind.label)]),
    );
  }

  Future<void> _showAddSheet() async {
    final layout = _layout!;
    final used = {
      for (final e in layout.elements)
        if (e.key.isNotEmpty) e.key,
    };
    final fields = PrintLayout.fieldsOf(kind);
    final picked = await showModalBottomSheet<PrintElement>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        PrintElement at(PrintFieldDef def) => PrintElement(
          id: layout.nextId(),
          type: def.type,
          key: def.key,
          x: 5,
          y: 5,
          w: def.w,
          h: def.h,
          fontSize: def.fontSize,
        );
        final extras = <(String, IconData, PrintElement)>[
          (
            tr('نص ثابت'),
            Icons.text_fields_outlined,
            PrintElement(
              id: layout.nextId(),
              type: PrintElementType.text,
              text: tr('نص'),
              x: 5,
              y: 5,
              w: 50,
              h: 7,
            ),
          ),
          (
            tr('خط'),
            Icons.horizontal_rule_outlined,
            PrintElement(
              id: layout.nextId(),
              type: PrintElementType.line,
              x: 5,
              y: 5,
              w: 60,
              h: 1,
            ),
          ),
          (
            tr('إطار'),
            Icons.crop_square_outlined,
            PrintElement(
              id: layout.nextId(),
              type: PrintElementType.frame,
              x: 5,
              y: 5,
              w: 60,
              h: 20,
            ),
          ),
        ];
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final def in fields)
                if (!used.contains(def.key))
                  ListTile(
                    leading: ClayIcon(_iconOf(def.type)),
                    title: Text(tr(def.label)),
                    subtitle: def.sample.isEmpty ? null : Text(def.sample),
                    onTap: () => Navigator.of(sheet).pop(at(def)),
                  ),
              const Divider(),
              for (final extra in extras)
                ListTile(
                  leading: ClayIcon(extra.$2),
                  title: Text(extra.$1),
                  onTap: () => Navigator.of(sheet).pop(extra.$3),
                ),
            ],
          ),
        );
      },
    );
    if (picked != null) _add(picked);
  }

  static IconData _iconOf(PrintElementType type) => switch (type) {
    PrintElementType.field => Icons.short_text_outlined,
    PrintElementType.text => Icons.text_fields_outlined,
    PrintElementType.logo => Icons.image_outlined,
    PrintElementType.qr => Icons.qr_code_2_outlined,
    PrintElementType.line => Icons.horizontal_rule_outlined,
    PrintElementType.frame => Icons.crop_square_outlined,
    PrintElementType.block => Icons.table_chart_outlined,
  };

  /// اسم العنصر في المحرر.
  String _nameOf(PrintElement e) => switch (e.type) {
    PrintElementType.text => tr('نص ثابت'),
    PrintElementType.line => tr('خط'),
    PrintElementType.frame => tr('إطار'),
    _ => tr(PrintLayout.fieldOf(kind, e.key)?.label ?? e.key),
  };

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('تغييرات لم تُحفظ')),
        content: Text(tr('تخرج دون حفظ التصميم؟')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('البقاء')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(tr('الخروج دون حفظ')),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmLeave()) {
          setState(() => _dirty = false);
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: ClayAppBar(
          title: tr('تصميم: {0}', [tr(kind.label)]),
          showBack: true,
          actions: [
            IconButton(
              tooltip: tr('معاينة PDF'),
              icon: const ClayIcon(Icons.visibility_outlined),
              onPressed: layout == null ? null : () => unawaited(_preview()),
            ),
            IconButton(
              tooltip: tr('العودة إلى الشكل الأصلي'),
              icon: const ClayIcon(Icons.restart_alt_outlined),
              onPressed: layout == null ? null : () => unawaited(_reset()),
            ),
          ],
        ),
        floatingActionButton: layout == null
            ? null
            : FloatingActionButton.extended(
                onPressed: _dirty && !_saving ? () => unawaited(_save()) : null,
                icon: const ClayIcon(Icons.save_outlined),
                label: Text(_dirty ? tr('حفظ') : tr('محفوظ')),
              ),
        body: layout == null
            ? const ClayLoadingView()
            : LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 900;
                  final canvas = _Canvas(
                    layout: layout,
                    kind: kind,
                    selected: _selected,
                    onSelect: _select,
                    onChange: _update,
                  );
                  final panel = _panel(context, layout);
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 340,
                          child: ListView(
                            padding: const EdgeInsets.all(ClaySpacing.lg),
                            children: panel,
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(ClaySpacing.lg),
                            child: canvas,
                          ),
                        ),
                      ],
                    );
                  }
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(
                      ClaySpacing.md,
                      ClaySpacing.md,
                      ClaySpacing.md,
                      96,
                    ),
                    children: [
                      canvas,
                      const SizedBox(height: ClaySpacing.lg),
                      ...panel,
                    ],
                  );
                },
              ),
      ),
    );
  }

  List<Widget> _panel(BuildContext context, PrintLayout layout) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final current = _current;
    final presetCodes = {for (final x in PrintPaper.presets) x.code};
    final paperCode = presetCodes.contains(layout.paper.code)
        ? layout.paper.code
        : PrintPaper.customCode;
    return [
      Text(
        tr(
          'اسحب أي عنصر بإصبعك أو بالفأرة إلى مكانه، وكبّره من الزاوية الزرقاء. اضغطه لتغيّر خطه أو تحذفه.',
        ),
        style: text.bodySmall!.copyWith(color: p.textMuted),
      ),
      const SizedBox(height: ClaySpacing.md),
      ClayDropdown<String>(
        label: tr('مقاس الورقة'),
        value: paperCode,
        searchable: false,
        options: [
          for (final preset in PrintPaper.presets)
            ClayOption(
              value: preset.code,
              label: tr(preset.label),
              subtitle:
                  '${preset.widthMm.round()}×${preset.heightMm.round()} مم',
            ),
          ClayOption(value: PrintPaper.customCode, label: tr('مقاس مخصص')),
        ],
        onChanged: (code) {
          if (code == null) return;
          if (code == PrintPaper.customCode) {
            _changePaper(
              PrintPaper.custom(layout.paper.widthMm, layout.paper.heightMm),
            );
            return;
          }
          _changePaper(PrintPaper.presets.firstWhere((x) => x.code == code));
        },
      ),
      if (paperCode == PrintPaper.customCode) ...[
        const SizedBox(height: ClaySpacing.sm),
        Row(
          children: [
            Expanded(
              child: ClayTextField(
                controller: _width,
                label: tr('العرض (مم)'),
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => _applyCustomSize(),
              ),
            ),
            const SizedBox(width: ClaySpacing.sm),
            Expanded(
              child: ClayTextField(
                controller: _height,
                label: tr('الطول (مم)'),
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => _applyCustomSize(),
              ),
            ),
            IconButton(
              tooltip: tr('تطبيق المقاس'),
              icon: const ClayIcon(Icons.check_outlined),
              onPressed: _applyCustomSize,
            ),
          ],
        ),
      ],
      if (kind == PrintDocKind.attendance) ...[
        const SizedBox(height: ClaySpacing.sm),
        ClayTextField(
          controller: _rows,
          label: tr('عدد التلاميذ في كل صفحة'),
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          helper: tr('ما زاد ينتقل إلى صفحة أخرى بالتصميم نفسه'),
          onChanged: (value) {
            final n = int.tryParse(value);
            if (n == null || n < 1 || n > 200) return;
            setState(() {
              _layout = layout.copyWith(rowsPerPage: n);
              _dirty = true;
            });
          },
        ),
      ],
      const SizedBox(height: ClaySpacing.md),
      ClayButton(
        label: tr('إضافة عنصر'),
        icon: Icons.add_outlined,
        kind: ClayButtonKind.secondary,
        expand: true,
        onPressed: _showAddSheet,
      ),
      const SizedBox(height: ClaySpacing.lg),
      if (current == null)
        Text(
          tr('اختر عنصراً من الورقة لتعدّله.'),
          style: text.bodyMedium!.copyWith(color: p.textMuted),
        )
      else
        ..._elementPanel(context, current),
    ];
  }

  List<Widget> _elementPanel(BuildContext context, PrintElement e) {
    final text = Theme.of(context).textTheme;
    final hasText =
        e.type == PrintElementType.field || e.type == PrintElementType.text;
    Widget number(String label, double value, PrintElement Function(double) f) {
      return Expanded(
        child: _MmField(
          key: ValueKey('${e.id}-$label'),
          label: label,
          value: value,
          onChanged: (v) => _update(f(v)),
        ),
      );
    }

    return [
      Row(
        children: [
          ClayIcon(_iconOf(e.type)),
          const SizedBox(width: ClaySpacing.sm),
          Expanded(child: Text(_nameOf(e), style: text.titleMedium)),
          IconButton(
            tooltip: tr('حذف العنصر'),
            icon: const ClayIcon(Icons.delete_outline_outlined),
            onPressed: () => _remove(e.id),
          ),
        ],
      ),
      if (e.type == PrintElementType.text) ...[
        const SizedBox(height: ClaySpacing.sm),
        ClayTextField(
          controller: _text,
          label: tr('النص'),
          onChanged: (value) => _update(e.copyWith(text: value)),
        ),
      ],
      const SizedBox(height: ClaySpacing.sm),
      Row(
        children: [
          number(tr('من اليسار'), e.x, (v) => e.copyWith(x: v)),
          const SizedBox(width: ClaySpacing.xs),
          number(tr('من الأعلى'), e.y, (v) => e.copyWith(y: v)),
        ],
      ),
      const SizedBox(height: ClaySpacing.xs),
      Row(
        children: [
          number(tr('العرض'), e.w, (v) => e.copyWith(w: v)),
          const SizedBox(width: ClaySpacing.xs),
          number(tr('الارتفاع'), e.h, (v) => e.copyWith(h: v)),
        ],
      ),
      if (hasText) ...[
        const SizedBox(height: ClaySpacing.md),
        Text(tr('حجم الخط: {0}', [e.fontSize.round()]), style: text.bodyMedium),
        Slider(
          value: e.fontSize.clamp(5, 48).toDouble(),
          min: 5,
          max: 48,
          divisions: 43,
          label: '${e.fontSize.round()}',
          onChanged: (v) => _update(e.copyWith(fontSize: v)),
        ),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<PrintAlign>(
              segments: [
                for (final a in PrintAlign.values)
                  ButtonSegment(value: a, label: Text(tr(a.label))),
              ],
              selected: {e.align},
              onSelectionChanged: (s) => _update(e.copyWith(align: s.first)),
            ),
            FilterChip(
              label: Text(tr('عريض')),
              selected: e.bold,
              onSelected: (v) => _update(e.copyWith(bold: v)),
            ),
            if (e.type == PrintElementType.field)
              FilterChip(
                label: Text(tr('اسم القيمة قبلها')),
                selected: e.showLabel,
                onSelected: (v) => _update(e.copyWith(showLabel: v)),
              ),
          ],
        ),
      ],
    ];
  }
}

/// خانة رقم بالمليمتر تُطبَّق عند الكتابة.
class _MmField extends StatefulWidget {
  const _MmField({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<_MmField> createState() => _MmFieldState();
}

class _MmFieldState extends State<_MmField> {
  late final _controller = TextEditingController(text: _format(widget.value));
  final _focus = FocusNode();

  static String _format(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  @override
  void didUpdateWidget(_MmField old) {
    super.didUpdateWidget(old);
    // السحب على الورقة يحدّث الخانة ما لم يكن المستخدم يكتب فيها.
    if (!_focus.hasFocus && old.value != widget.value) {
      _controller.text = _format(widget.value);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClayTextField(
    controller: _controller,
    focusNode: _focus,
    label: '${widget.label} (${tr('مم')})',
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textDirection: TextDirection.ltr,
    onChanged: (text) {
      final v = double.tryParse(text.replaceAll(',', '.'));
      if (v != null) widget.onChanged(v);
    },
  );
}

/// الورقة بمقاسها والعناصر عليها في مواضعها.
class _Canvas extends StatelessWidget {
  const _Canvas({
    required this.layout,
    required this.kind,
    required this.selected,
    required this.onSelect,
    required this.onChange,
  });

  final PrintLayout layout;
  final PrintDocKind kind;
  final String? selected;
  final ValueChanged<String?> onSelect;
  final ValueChanged<PrintElement> onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final paper = layout.paper;
        // تُعرض الورقة بعرض الشاشة، ولا يزيد طولها كثيراً عن ارتفاعها.
        var scale = box.maxWidth / paper.widthMm;
        final screen = MediaQuery.sizeOf(context).height * 0.85;
        if (paper.heightMm * scale > screen && screen > 200) {
          scale = screen / paper.heightMm;
        }
        final width = paper.widthMm * scale;
        final height = paper.heightMm * scale;
        return Center(
          child: Container(
            key: const ValueKey('print-canvas'),
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: p.outline),
              boxShadow: const [
                BoxShadow(color: Color(0x22000000), blurRadius: 8),
              ],
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(null),
              // المواضع على الورقة من اليسار كما في الطباعة.
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (final e in layout.elements)
                      _ElementBox(
                        key: ValueKey(e.id),
                        element: e,
                        kind: kind,
                        scale: scale,
                        selected: e.id == selected,
                        onSelect: () => onSelect(e.id),
                        onChange: onChange,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ElementBox extends StatelessWidget {
  const _ElementBox({
    required this.element,
    required this.kind,
    required this.scale,
    required this.selected,
    required this.onSelect,
    required this.onChange,
    super.key,
  });

  final PrintElement element;
  final PrintDocKind kind;

  /// بكسل لكل مليمتر.
  final double scale;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<PrintElement> onChange;

  static const double _handle = 18;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = element;
    return Positioned(
      left: e.x * scale,
      top: e.y * scale,
      width: e.w * scale,
      height: e.h * scale,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: ValueKey('element-${e.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: onSelect,
              onPanStart: (_) => onSelect(),
              onPanUpdate: (d) => onChange(
                e.copyWith(
                  x: e.x + d.delta.dx / scale,
                  y: e.y + d.delta.dy / scale,
                ),
              ),
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: selected
                          ? p.accent
                          : p.outline.withValues(alpha: 0.6),
                      width: selected ? 1.5 : 0.6,
                    ),
                  ),
                  child: _content(context),
                ),
              ),
            ),
          ),
          if (selected)
            Positioned(
              right: -_handle / 2,
              bottom: -_handle / 2,
              width: _handle,
              height: _handle,
              child: GestureDetector(
                key: ValueKey('resize-${e.id}'),
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => onChange(
                  e.copyWith(
                    w: e.w + d.delta.dx / scale,
                    h: e.h + d.delta.dy / scale,
                  ),
                ),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeDownRight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: p.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final e = element;
    const ink = Color(0xFF1E2433);
    switch (e.type) {
      case PrintElementType.field:
      case PrintElementType.text:
        final def = PrintLayout.fieldOf(kind, e.key);
        final sample = e.type == PrintElementType.text
            ? e.text
            : LayoutPdf.textOf(kind, e, {e.key: def?.sample ?? e.key});
        final align = switch (e.align) {
          PrintAlign.start => Alignment.centerRight,
          PrintAlign.center => Alignment.center,
          PrintAlign.end => Alignment.centerLeft,
        };
        return Align(
          alignment: align,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: align,
            child: Text(
              sample,
              textDirection: TextDirection.rtl,
              style: TextStyle(
                color: e.key == 'title' ? const Color(0xFF4F52C9) : ink,
                fontSize: (e.fontSize * _ptToMm * scale).clamp(4, 200),
                fontWeight: e.bold ? FontWeight.bold : FontWeight.normal,
                height: 1.1,
              ),
            ),
          ),
        );
      case PrintElementType.logo:
        return const FittedBox(
          child: ClayIcon(Icons.image_outlined, color: Color(0xFF5A6378)),
        );
      case PrintElementType.qr:
        return const FittedBox(
          child: ClayIcon(Icons.qr_code_2_outlined, color: ink),
        );
      case PrintElementType.line:
        return Center(
          child: Container(height: 1, color: const Color(0xFFC9CEDB)),
        );
      case PrintElementType.frame:
        return Container(
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF4F52C9), width: 1.5),
            borderRadius: BorderRadius.circular(4),
          ),
        );
      case PrintElementType.block:
        final label = tr(PrintLayout.fieldOf(kind, e.key)?.label ?? e.key);
        return Container(
          color: const Color(0xFFEEF0F7),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ClayIcon(
                    Icons.table_chart_outlined,
                    color: Color(0xFF5A6378),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(color: Color(0xFF5A6378)),
                  ),
                ],
              ),
            ),
          ),
        );
    }
  }
}
