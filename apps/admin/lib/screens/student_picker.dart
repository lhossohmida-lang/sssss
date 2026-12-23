import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// يفتح ورقة لاختيار عدة تلاميذ من المسجَّلين من قبل، ببحث بالاسم أو اللقب أو هاتف الوليّ (بالبداية كقائمة
/// التلاميذ، فلا يمسح الجدول كله مهما كثروا) وبالسنة الدراسية، و«تحديد الكل» لكل المطابقين لا للظاهر منهم
/// وحده. [exclude] معرّفات تُخفى (منتسبو الفوج مثلاً)، و[emptyMessage] ما يُقال إن لم يبق غيرهم. يعيد
/// المختارين بترتيب اختيارهم، أو `null` عند الإغلاق دون إضافة.
Future<List<StudentListItem>?> pickExistingStudents(
  BuildContext context, {
  Set<String> exclude = const {},
  String title = 'إضافة تلاميذ موجودين',
  String confirmLabel = 'إضافة',
  String emptyMessage = 'كل التلاميذ المسجَّلين في الفوج أصلاً',
}) {
  return showClayBottomSheet<List<StudentListItem>>(
    context,
    title: tr(title),
    builder: (_) => _StudentMultiPicker(
      exclude: exclude,
      confirmLabel: tr(confirmLabel),
      emptyMessage: tr(emptyMessage),
    ),
  );
}

/// ينفّذ [action] (إضافة [count] تلميذاً) وتحته «جارٍ الإضافة» حين يكثرون: ألف تلميذ يأخذون ثواني، فلا يظن
/// المستخدم أن الزر لم يعمل ولا يضغطه ثانية.
Future<T> withAddingProgress<T>(
  BuildContext context,
  int count,
  Future<T> Function() action,
) async {
  if (count < 50) return action();
  final navigator = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(
          child: SizedBox(
            height: 160,
            child: ClayLoadingView(
              message: tr('جارٍ إضافة {0} تلميذاً…', [count]),
            ),
          ),
        ),
      ),
    ),
  );
  // تُرسم النافذة أولاً، ثم يبدأ العمل.
  await WidgetsBinding.instance.endOfFrame;
  try {
    return await action();
  } finally {
    if (navigator.mounted) navigator.pop();
  }
}

/// من لم يُضافوا وسبب كل منهم، في جملة واحدة: أول الأسماء، ثم عدد الباقين.
String skippedStudents(
  ExistingStudentsResult result,
  Iterable<StudentListItem> picked,
) {
  const shown = 5;
  final names = {for (final s in picked) s.id: s.fullName};
  final rest = result.skipped.length - shown;
  return [
    for (final e in result.skipped.entries.take(shown))
      '${names[e.key] ?? ''} (${e.value})',
    if (rest > 0) tr('و{0} غيرهم', [rest]),
  ].join(tr('، '));
}

typedef _PageKey = ({String query, StudentLevelFilter level, int limit});

final _pageProvider = StreamProvider.autoDispose.family<StudentPage, _PageKey>(
  (ref, key) => ref
      .watch(studentQueriesProvider)
      .watchPage(query: key.query, level: key.level, limit: key.limit),
);

/// تلاميذ المدرسة المطابقون لـ[query] في [level]، دون [exclude]: يُقرأ منهم المزيد كلما قرب التمرير من آخر ما
/// قُرئ، حتى آخرهم مهما كثروا.
class PagedStudentList extends ConsumerStatefulWidget {
  const PagedStudentList({
    required this.query,
    required this.itemBuilder,
    this.level = StudentLevelFilter.any,
    this.exclude = const {},
    this.emptyTitle = 'لا يوجد تلاميذ بعد',
    this.emptyMessage,
    this.padding,
    super.key,
  });

  final String query;
  final StudentLevelFilter level;
  final Set<String> exclude;
  final Widget Function(BuildContext context, StudentListItem item) itemBuilder;

  /// بلا بحث ولا سنة ولا أحد.
  final String emptyTitle;
  final String? emptyMessage;
  final EdgeInsetsGeometry? padding;

  @override
  ConsumerState<PagedStudentList> createState() => _PagedStudentListState();
}

class _PagedStudentListState extends ConsumerState<PagedStudentList> {
  static const int _firstPage = StudentQueries.pageSize;

  int _limit = _firstPage;

  /// آخر ما قُرئ للبحث نفسه: يبقى معروضاً وفي موضعه حتى تصل الصفحة الأكبر.
  StudentPage? _last;

  @override
  void didUpdateWidget(PagedStudentList old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.level != widget.level) {
      _limit = _firstPage;
      _last = null;
    }
  }

  /// يتضاعف المقروء في كل مرة، فيُبلغ آخر آلاف التلاميذ بقراءات قليلة.
  void _more(int from) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _limit == from) setState(() => _limit = from * 2);
    });
  }

  @override
  Widget build(BuildContext context) {
    final key = (query: widget.query, level: widget.level, limit: _limit);
    final state = ref.watch(_pageProvider(key));
    final page = state.value ?? _last;
    if (page == null) {
      return state.hasError
          ? ClayErrorView(
              message: tr('تعذّرت قراءة التلاميذ'),
              onRetry: () => ref.invalidate(_pageProvider),
            )
          : const ClayLoadingView();
    }
    _last = page;
    final items = [
      for (final item in page.items)
        if (!widget.exclude.contains(item.id)) item,
    ];
    if (items.isEmpty && !page.hasMore) {
      final all =
          widget.query.isEmpty && widget.level == StudentLevelFilter.any;
      return ClayEmptyView(
        title: all ? tr(widget.emptyTitle) : tr('لا نتائج مطابقة للبحث'),
        message: all ? widget.emptyMessage : null,
        icon: ClayIcons.students,
      );
    }
    return ListView.builder(
      key: ValueKey((widget.query, widget.level)),
      padding: widget.padding,
      itemCount: items.length + (page.hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i < items.length) return widget.itemBuilder(context, items[i]);
        // بلغ التمرير آخر ما قُرئ.
        if (state.hasValue) _more(_limit);
        return Padding(
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: Text(
            tr('جارٍ التحميل'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        );
      },
    );
  }
}

class _StudentMultiPicker extends ConsumerStatefulWidget {
  const _StudentMultiPicker({
    required this.exclude,
    required this.confirmLabel,
    required this.emptyMessage,
  });

  final Set<String> exclude;
  final String confirmLabel;
  final String emptyMessage;

  @override
  ConsumerState<_StudentMultiPicker> createState() =>
      _StudentMultiPickerState();
}

class _StudentMultiPickerState extends ConsumerState<_StudentMultiPicker> {
  final _controller = TextEditingController();

  /// المحدَّدون بترتيب تحديدهم؛ يبقون محدَّدين عبر تغيير البحث والسنة.
  final Map<String, StudentListItem> _selected = {};
  Timer? _debounce;
  String _query = '';
  StudentLevelFilter _level = StudentLevelFilter.any;
  bool _selecting = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _toggle(StudentListItem item) => setState(() {
    if (_selected.remove(item.id) == null) _selected[item.id] = item;
  });

  /// يحدد كل المطابقين للبحث والسنة، ومنهم من لم يُعرض بعد.
  Future<void> _selectAll() async {
    if (_selecting) return;
    // ما كُتب الآن في البحث ولم تنته مهلته يُحسب.
    _debounce?.cancel();
    setState(() {
      _selecting = true;
      _query = _controller.text.trim();
    });
    try {
      final all = await ref
          .read(studentQueriesProvider)
          .all(query: _query, level: _level);
      if (!mounted) return;
      setState(() {
        for (final item in all) {
          if (!widget.exclude.contains(item.id)) {
            _selected.putIfAbsent(item.id, () => item);
          }
        }
      });
    } finally {
      if (mounted) setState(() => _selecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    final height = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      320.0,
      620.0,
    );
    final desktop = const {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }.contains(Theme.of(context).platform);
    final narrow = MediaQuery.sizeOf(context).width < 480;
    // من حُدّد في سنة ثم غُيّرت السنة يبقى محدَّداً ولا يظهر في القائمة: يُذكر عدده.
    final elsewhere = _level == StudentLevelFilter.any
        ? 0
        : _selected.values
              .where((item) => item.student.levelId != _level.id)
              .length;
    final search = ClayTextField(
      controller: _controller,
      hint: tr('ابحث بالاسم أو اللقب أو هاتف الوليّ'),
      prefixIcon: ClayIcons.search,
      autofocus: desktop,
      onChanged: _onChanged,
    );
    final year = levels.isEmpty
        ? null
        : ClayDropdown<StudentLevelFilter>(
            key: const ValueKey('picker-year'),
            searchable: false,
            value: _level,
            options: [
              ClayOption(
                value: StudentLevelFilter.any,
                label: tr('كل السنوات'),
              ),
              for (final level in levels)
                ClayOption(
                  value: StudentLevelFilter.level(level.id),
                  label: level.name,
                ),
              ClayOption(
                value: StudentLevelFilter.without,
                label: tr('بلا سنة'),
              ),
            ],
            onChanged: (value) =>
                setState(() => _level = value ?? StudentLevelFilter.any),
          );
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (narrow) ...[
            search,
            if (year != null) ...[const SizedBox(height: ClaySpacing.sm), year],
          ] else
            Row(
              children: [
                Expanded(flex: 3, child: search),
                if (year != null) ...[
                  const SizedBox(width: ClaySpacing.sm),
                  Expanded(flex: 2, child: year),
                ],
              ],
            ),
          // لوحة المفاتيح مفتوحة على هاتف: المكان لنتائج البحث، والعدد على الزر.
          if (MediaQuery.viewInsetsOf(context).bottom == 0)
            Wrap(
              spacing: ClaySpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _selected.isEmpty
                      ? tr('اضغط على تلميذ لتحديده')
                      : elsewhere == 0
                      ? tr('المحدَّد: {0}', [_selected.length])
                      : tr('المحدَّد: {0}، منهم {1} من سنة أخرى', [
                          _selected.length,
                          elsewhere,
                        ]),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
                TextButton(
                  key: const ValueKey('picker-select-all'),
                  onPressed: _selecting ? null : _selectAll,
                  child: Text(tr('تحديد الكل')),
                ),
                if (_selected.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(_selected.clear),
                    child: Text(tr('إلغاء التحديد')),
                  ),
              ],
            ),
          Expanded(
            child: PagedStudentList(
              query: _query,
              level: _level,
              exclude: widget.exclude,
              emptyTitle: 'لا تلاميذ للإضافة',
              emptyMessage: widget.emptyMessage,
              itemBuilder: (context, item) {
                final subtitle = [
                  if (item.levelName != null) item.levelName!,
                  item.student.parentPhone.isEmpty
                      ? tr('بلا وليّ')
                      : tr('الوليّ {0}', [item.student.parentPhone]),
                ].join(' · ');
                return InkWell(
                  borderRadius: BorderRadius.circular(ClayRadius.md),
                  onTap: () => _toggle(item),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.xs,
                      vertical: ClaySpacing.sm,
                    ),
                    child: Row(
                      children: [
                        ClayCheckbox(
                          value: _selected.containsKey(item.id),
                          semanticLabel: item.fullName,
                          onChanged: (_) => _toggle(item),
                        ),
                        const SizedBox(width: ClaySpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.fullName, style: text.bodyLarge),
                              Text(
                                subtitle,
                                style: text.bodySmall!.copyWith(
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: _selected.isEmpty
                ? widget.confirmLabel
                : '${widget.confirmLabel} (${_selected.length})',
            icon: ClayIcons.check,
            expand: true,
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.of(context).pop(_selected.values.toList()),
          ),
        ],
      ),
    );
  }
}
