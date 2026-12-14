import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// قائمة التلاميذ: بحث مفهرس بالاسم أو اللقب أو هاتف الوليّ، وتحميل مقسّم
/// (50 ثم 50 كلما اقتربت من نهاية القائمة)، وصور مصغّرة محلية.
class StudentsScreen extends ConsumerStatefulWidget {
  const StudentsScreen({super.key});

  @override
  ConsumerState<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends ConsumerState<StudentsScreen> {
  final _scroll = ScrollController();
  Timer? _debounce;
  String _query = '';
  int _limit = StudentQueries.pageSize;

  /// آخر صفحة وصلت، تُعرض أثناء تحميل الصفحة التالية فلا تومض القائمة.
  StudentPage? _last;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    final page = _last;
    if (page == null || !page.hasMore) return;
    if (_scroll.position.extentAfter < 600 && page.items.length >= _limit) {
      setState(() => _limit += StudentQueries.pageSize);
    }
  }

  void _search(String value) {
    _debounce?.cancel();
    // مهلة قصيرة حتى لا يُعاد الاستعلام مع كل حرف.
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _limit = StudentQueries.pageSize;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final state = ref.watch(
      studentPageProvider((query: _query, limit: _limit)),
    );
    state.whenData((page) => _last = page);
    final page = state.value ?? _last;

    Widget body;
    if (page == null) {
      body = state.hasError
          ? ClayErrorView(
              message: tr('تعذّرت قراءة التلاميذ من القاعدة المحلية'),
              onRetry: () => ref.invalidate(studentPageProvider),
            )
          : const ClaySkeletonList();
    } else if (page.items.isEmpty) {
      body = ClayEmptyView(
        title: _query.isEmpty
            ? tr('لا يوجد تلاميذ بعد')
            : tr('لا نتائج مطابقة للبحث'),
        message: _query.isEmpty
            ? tr('يُسجَّل التلاميذ من استمارة التسجيل')
            : tr('جرّب جزءاً من الاسم أو أول أرقام هاتف الوليّ'),
        icon: ClayIcons.students,
      );
    } else {
      body = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.screenPadding,
        ),
        itemCount: page.items.length,
        itemExtent: 72,
        itemBuilder: (context, i) => _StudentTile(item: page.items[i]),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ClaySpacing.screenPadding,
            ClaySpacing.sm,
            ClaySpacing.screenPadding,
            ClaySpacing.xs,
          ),
          child: ClayTextField(
            hint: tr('ابحث بالاسم أو اللقب أو هاتف الوليّ'),
            prefixIcon: ClayIcons.search,
            onChanged: _search,
          ),
        ),
        if (page != null && page.items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
              vertical: ClaySpacing.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _query.isEmpty
                        ? tr('{0} تلميذ', [page.total])
                        : tr('{0} نتيجة', [page.total]),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => context.push('/bulk/students'),
                  icon: const Icon(Icons.checklist_rounded, size: 18),
                  label: Text(tr('تحديد وطباعة')),
                ),
              ],
            ),
          ),
        Expanded(child: body),
        if (ref.can(PermissionModule.students, PermissionAction.add))
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: CoachTarget(
              id: 'students.add',
              child: ClayButton(
                label: tr('تسجيل تلميذ'),
                icon: ClayIcons.add,
                expand: true,
                onPressed: () => context.push('/students/new'),
              ),
            ),
          ),
      ],
    );
  }
}

class _StudentTile extends StatelessWidget {
  const _StudentTile({required this.item});

  final StudentListItem item;

  @override
  Widget build(BuildContext context) {
    // تلميذ بلا وليّ ولا هاتف: يدخل ببطاقته.
    final phone = item.student.parentPhone.isEmpty
        ? tr('بلا وليّ')
        : item.student.parentPhone;
    return ClayListTile(
      leading: ClayAvatar(
        name: item.fullName,
        image: localPhoto(item.student.photoLocalPath),
      ),
      title: item.fullName,
      subtitle: item.levelName == null ? phone : '${item.levelName} · $phone',
      onTap: () => context.push('/students/${item.id}'),
    );
  }
}
