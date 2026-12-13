import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:school_core/school_core.dart' show tr;

import '../clay/clay_selection.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// مبدّل الأبناء: شرائح بأسمائهم الأولى يختار منها الوليّ من تُعرض بياناته.
/// يختفي إن كان للوليّ ابن واحد.
class ChildSwitcher extends ConsumerWidget {
  const ChildSwitcher({this.showAll = false, super.key});

  /// شريحة «الكل» قبل الأسماء (الرئيسية)، وهي المختارة ما لم يُختر ابن.
  final bool showAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final children = ref.watch(childrenProvider).value ?? const [];
    if (children.length < 2) return const SizedBox.shrink();
    final selected = showAll
        ? ref.watch(selectedChildIdProvider)
        : ref.watch(selectedChildProvider.select((s) => s?.id));
    final extra = showAll ? 1 : 0;
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.screenPadding,
          vertical: ClaySpacing.xs,
        ),
        itemCount: children.length + extra,
        separatorBuilder: (_, _) => const SizedBox(width: ClaySpacing.sm),
        itemBuilder: (context, i) {
          if (i < extra) {
            return ClayChip(
              label: tr('الكل'),
              selected: selected == null,
              onTap: () =>
                  ref.read(selectedChildIdProvider.notifier).select(null),
            );
          }
          final child = children[i - extra];
          return ClayChip(
            label: child.firstName,
            selected: child.id == selected,
            onTap: () =>
                ref.read(selectedChildIdProvider.notifier).select(child.id),
          );
        },
      ),
    );
  }
}
