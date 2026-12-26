import 'package:flutter/material.dart';

import 'package:school_core/school_core.dart' show tr;

import '../shell/undo_action_scope.dart';
import '../shell/undo_toolbar_action.dart';
import '../theme/clay_colors.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import '../tutorial/coach_marks.dart';
import 'clay_classic.dart';
import 'clay_icons.dart';
import 'clay_pressable.dart';

/// وجهة في شريط التنقل أو القائمة الجانبية.
class ClayDestination {
  const ClayDestination({
    required this.label,
    required this.icon,
    this.badge = 0,
    this.coachId,
  });

  final String label;
  final IconData icon;

  /// عدد التنبيهات غير المقروءة؛ 0 يعني بلا شارة.
  final int badge;

  /// اسم عنصر الوجهة في الشريط عند الجولة التعليمية ([CoachTarget]).
  final String? coachId;
}

/// نقاط التحول بين الهاتف والحاسوب.
abstract final class ClayBreakpoints {
  /// من هذا العرض فما فوق تُستعمل القائمة الجانبية بدل الشريط السفلي.
  static const double desktop = 840;
}

/// شارة عدد التنبيهات.
class _Badge extends StatelessWidget {
  const _Badge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: p.status.danger,
        borderRadius: BorderRadius.circular(ClayRadius.pill),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall!
              .copyWith(color: p.onAccent, fontSize: 11, height: 1.2),
        ),
      ),
    );
  }
}

/// الشريط السفلي للهاتف: من 2 إلى 7 وجهات. فوق خمس تصغر الأيقونات والأسماء لتتسع كلها.
class ClayBottomNav extends StatelessWidget {
  const ClayBottomNav({
    required this.destinations,
    required this.currentIndex,
    required this.onSelected,
    super.key,
  }) : assert(
         destinations.length >= 2 && destinations.length <= maxItems,
         'الشريط السفلي من 2 إلى 7 وجهات',
       );

  /// أكثر عدد للوجهات في الشريط.
  static const int maxItems = 7;

  final List<ClayDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    // ست أو سبع وجهات: أيقونات وأسماء أصغر وهامش أضيق لتتسع في عرض الهاتف.
    final compact = destinations.length > 5;
    final items = SizedBox(
      height: 64,
      child: Row(
        children: [
          for (var i = 0; i < destinations.length; i++)
            Expanded(
              child: _coach(
                destinations[i],
                _BottomItem(
                  destination: destinations[i],
                  selected: i == currentIndex,
                  onTap: () => onSelected(i),
                  color: i == currentIndex ? p.accent : p.textMuted,
                  style: compact
                      ? text.labelSmall!.copyWith(fontSize: 10)
                      : text.labelSmall!,
                  iconSize: compact
                      ? 22
                      : p.classic
                      ? 26
                      : 24,
                ),
              ),
            ),
        ],
      ),
    );
    if (p.classic) {
      final side = compact ? ClaySpacing.xs : ClaySpacing.md;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            side,
            ClaySpacing.xs,
            side,
            ClaySpacing.sm,
          ),
          child: ClassicSurface(
            radius: ClayRadius.xl,
            elevation: 5,
            child: items,
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.outline)),
      ),
      child: SafeArea(top: false, child: items),
    );
  }
}

class _BottomItem extends StatelessWidget {
  const _BottomItem({
    required this.destination,
    required this.selected,
    required this.onTap,
    required this.color,
    required this.style,
    this.iconSize = 24,
  });

  final ClayDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final Color color;
  final TextStyle style;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final classic = context.palette.classic;
    final icon = ClayIcon(
      selected && !classic
          ? ClayIcons.filled(destination.icon)
          : destination.icon,
      color: color,
      size: iconSize,
    );
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      excludeSemantics: true,
      onTap: onTap,
      child: ClayPressable(
        onTap: onTap,
        builder: (context, state) => Stack(
          alignment: Alignment.center,
          children: [
            // «أنت هنا»: شريط ذهبي قصير أعلى الوجهة، مع أيقونة ممتلئة واسم عريض.
            if (!classic)
              Align(
                alignment: Alignment.topCenter,
                child: AnimatedContainer(
                  duration: ClayDuration.of(context, ClayDuration.fast),
                  width: selected ? 28 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: context.palette.marker,
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(3),
                    ),
                  ),
                ),
              ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    icon,
                    if (destination.badge > 0)
                      PositionedDirectional(
                        top: -6,
                        end: -10,
                        child: _Badge(destination.badge),
                      ),
                  ],
                ),
                SizedBox(height: classic ? 2 : ClaySpacing.xs),
                // خط الهاتف المكبَّر لا يقطع الاسم («أفواج الد…»): يصغر بقدر ما يلزم ليبقى كاملاً.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    destination.label,
                    maxLines: 1,
                    style: style.copyWith(
                      color: color,
                      fontWeight: switch ((classic, selected)) {
                        (true, true) => FontWeight.w700,
                        (true, false) => FontWeight.w500,
                        (false, true) => FontWeight.w600,
                        (false, false) => FontWeight.w400,
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// القائمة الجانبية للحاسوب (نسخة Windows).
class ClaySidebar extends StatelessWidget {
  const ClaySidebar({
    required this.destinations,
    required this.currentIndex,
    required this.onSelected,
    this.header,
    this.footer,
    super.key,
  });

  final List<ClayDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelected;

  /// أعلى القائمة (شعار واسم المدرسة).
  final Widget? header;

  /// أسفلها (المستخدم الحالي وزر الخروج).
  final Widget? footer;

  /// لوحة بارزة على خلفية الصفحة.
  Widget _classic(ClayPalette p) => SizedBox(
    width: 260,
    child: ColoredBox(
      color: p.background,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: ClassicSurface(
            radius: ClayRadius.lg,
            elevation: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null)
                  Padding(
                    padding: const EdgeInsets.all(ClaySpacing.lg),
                    child: header,
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.md,
                      vertical: ClaySpacing.xs,
                    ),
                    itemCount: destinations.length,
                    itemExtent: 52,
                    itemBuilder: (context, i) => _coach(
                      destinations[i],
                      _SidebarItem(
                        destination: destinations[i],
                        selected: i == currentIndex,
                        onTap: () => onSelected(i),
                      ),
                    ),
                  ),
                ),
                if (footer != null)
                  Padding(
                    padding: const EdgeInsets.all(ClaySpacing.lg),
                    child: footer,
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (p.classic) return _classic(p);
    // ما في اللوحة (اسم المدرسة، المستخدم، زر الخروج) يُرسم بألوان الوضع الداكن: خلفيتها حبر التطبيق.
    return Theme(
      data: ClayThemeData.onInk(context.clay.app, p.brightness),
      child: SizedBox(
        width: 248,
        child: ColoredBox(
          color: p.panel,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      ClaySpacing.lg,
                      ClaySpacing.xl,
                      ClaySpacing.lg,
                      ClaySpacing.lg,
                    ),
                    child: header,
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.sm,
                      vertical: ClaySpacing.xs,
                    ),
                    itemCount: destinations.length,
                    itemExtent: ClaySpacing.minTouchTarget + ClaySpacing.xs,
                    itemBuilder: (context, i) => _coach(
                      destinations[i],
                      _SidebarItem(
                        destination: destinations[i],
                        selected: i == currentIndex,
                        onTap: () => onSelected(i),
                      ),
                    ),
                  ),
                ),
                if (footer != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: p.onPanel.withValues(alpha: 0.16),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(ClaySpacing.lg),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: p.onPanel),
                        child: footer!,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final ClayDestination destination;
  final bool selected;
  final VoidCallback onTap;

  Widget _classic(ClayPalette p, TextTheme text) {
    final color = selected ? p.onAccent : p.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        button: true,
        selected: selected,
        label: destination.label,
        excludeSemantics: true,
        onTap: onTap,
        child: ClayPressable(
          onTap: onTap,
          builder: (context, state) => DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? p.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(ClayRadius.md),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: ClaySpacing.md),
              child: Row(
                children: [
                  ClayIcon(destination.icon, color: color, size: 22),
                  const SizedBox(width: ClaySpacing.md),
                  Expanded(
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall!.copyWith(color: color),
                    ),
                  ),
                  if (destination.badge > 0) _Badge(destination.badge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    if (p.classic) return _classic(p, text);
    final color = selected ? p.text : p.text.withValues(alpha: 0.82);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        button: true,
        selected: selected,
        label: destination.label,
        excludeSemantics: true,
        onTap: onTap,
        child: ClayPressable(
          onTap: onTap,
          builder: (context, state) => DecoratedBox(
            decoration: BoxDecoration(
              color: p.text.withValues(
                alpha: selected
                    ? 0.14
                    : state.hovered || state.pressed
                    ? 0.07
                    : 0,
              ),
              borderRadius: BorderRadius.circular(ClayRadius.md),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: ClayDuration.of(context, ClayDuration.fast),
                  width: 3,
                  height: selected ? 24 : 0,
                  decoration: BoxDecoration(
                    color: p.marker,
                    borderRadius: BorderRadius.circular(ClayRadius.pill),
                  ),
                ),
                const SizedBox(width: ClaySpacing.md),
                ClayIcon(
                  selected
                      ? ClayIcons.filled(destination.icon)
                      : destination.icon,
                  color: color,
                  size: 22,
                ),
                const SizedBox(width: ClaySpacing.md),
                Expanded(
                  child: Text(
                    destination.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium!.copyWith(
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (destination.badge > 0) _Badge(destination.badge),
                const SizedBox(width: ClaySpacing.md),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// شريط العنوان: في الشكل المعروف العنوان في الوسط، وفي الجديد في بداية السطر مع المحتوى تحته.
class ClayAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ClayAppBar({
    required this.title,
    this.leading,
    this.actions = const [],
    this.showBack = false,
    super.key,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;

  /// يضيف زر الرجوع تلقائياً عند وجود صفحة سابقة.
  final bool showBack;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 8);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final canPop = showBack && (ModalRoute.of(context)?.canPop ?? false);
    final undoScope = UndoActionScope.maybeOf(context);
    final start =
        leading ??
        (canPop
            ? IconButton(
                tooltip: tr('رجوع'),
                // Flutter يعكس السهم تلقائياً في RTL فيشير يميناً.
                icon: ClayIcon(ClayIcons.back, color: p.text),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null);
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: preferredSize.height,
        child: Padding(
          padding: p.classic
              ? const EdgeInsets.symmetric(horizontal: ClaySpacing.sm)
              : EdgeInsetsDirectional.only(
                  start: start == null
                      ? ClaySpacing.screenPadding
                      : ClaySpacing.xs,
                  end: ClaySpacing.sm,
                ),
          child: Row(
            children: [
              if (start != null || p.classic)
                SizedBox(width: ClaySpacing.minTouchTarget, child: start),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: p.classic ? TextAlign.center : TextAlign.start,
                    style: p.classic
                        ? Theme.of(context).textTheme.titleLarge
                        : Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
              ),
              ConstrainedBox(
                // مقابل مكان زر الرجوع، فيبقى العنوان في الوسط.
                constraints: BoxConstraints(
                  minWidth: p.classic ? ClaySpacing.minTouchTarget : 0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (undoScope?.enabled ?? false) const UndoToolbarAction(),
                    ...actions,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// هيكل متكيّف: شريط سفلي على الهاتف، وقائمة جانبية على الحاسوب.
class ClayAdaptiveScaffold extends StatelessWidget {
  const ClayAdaptiveScaffold({
    required this.destinations,
    required this.currentIndex,
    required this.onSelected,
    required this.body,
    this.appBar,
    this.sidebarHeader,
    this.sidebarFooter,
    this.floatingActionButton,
    super.key,
  });

  final List<ClayDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? sidebarHeader;
  final Widget? sidebarFooter;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= ClayBreakpoints.desktop;
    if (wide) {
      return Scaffold(
        floatingActionButton: floatingActionButton,
        body: Row(
          children: [
            ClaySidebar(
              destinations: destinations,
              currentIndex: currentIndex,
              onSelected: onSelected,
              header: sidebarHeader,
              footer: sidebarFooter,
            ),
            Expanded(
              child: Column(
                children: [
                  ?appBar,
                  Expanded(child: body),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: appBar,
      body: body,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: ClayBottomNav(
        destinations: destinations,
        currentIndex: currentIndex,
        onSelected: onSelected,
      ),
    );
  }
}

/// يغلّف عنصر الوجهة بـ [CoachTarget] إن كان له اسم في الجولة التعليمية.
Widget _coach(ClayDestination destination, Widget child) {
  final id = destination.coachId;
  return id == null ? child : CoachTarget(id: id, child: child);
}
