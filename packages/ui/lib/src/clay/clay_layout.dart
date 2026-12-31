import 'package:flutter/material.dart';

import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';

/// صفوف قائمة طويلة بارتفاع ثابت [itemExtent]: عمود واحد على كل الشاشات، ولا يُبنى إلا الظاهر منها.
class ClayRows extends StatelessWidget {
  const ClayRows({
    required this.itemCount,
    required this.itemExtent,
    required this.itemBuilder,
    this.controller,
    this.padding,
    this.shrinkWrap = false,
    this.physics,
    super.key,
  });

  final int itemCount;
  final double itemExtent;
  final NullableIndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  /// ارتفاع صف صُمّم بارتفاع [extent] حين يكبّر صاحب الجهاز خطه: نصف الصف تقريباً نص، فيكبر معه ولا يُقصّ.
  static double scaled(BuildContext context, double extent) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return scale <= 1 ? extent : extent * (1 + 0.6 * (scale - 1));
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: controller,
    padding: padding,
    shrinkWrap: shrinkWrap,
    physics: physics,
    itemCount: itemCount,
    itemExtent: scaled(context, itemExtent),
    itemBuilder: itemBuilder,
  );
}

/// صفحة قائمة: [search] ثم [meta] (عدد، مرشّحات) ثم [body]، و[actions] إجراءاتها في شريط أسفل الصفحة.
class ClayListLayout extends StatelessWidget {
  const ClayListLayout({
    required this.body,
    this.search,
    this.meta = const [],
    this.actions = const [],
    super.key,
  });

  final Widget? search;
  final List<Widget> meta;
  final Widget body;

  /// أزرار (`ClayButton` بـ `expand`)؛ أولها الأهم.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (search != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ClaySpacing.screenPadding,
              ClaySpacing.sm,
              ClaySpacing.screenPadding,
              ClaySpacing.sm,
            ),
            child: search,
          ),
        ...meta,
        Expanded(child: body),
        if (actions.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.background,
              border: p.classic
                  ? null
                  : Border(top: BorderSide(color: p.outline)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                child: ClayActions(children: actions),
              ),
            ),
          ),
      ],
    );
  }
}

/// أزرار إجراءات متتابعة تحت بعضها بعرض مكانها.
class ClayActions extends StatelessWidget {
  const ClayActions({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: ClaySpacing.sm,
    children: children,
  );
}

/// خانات تصفية القائمة تحت بعضها.
class ClayFilterRow extends StatelessWidget {
  const ClayFilterRow({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: ClaySpacing.screenPadding,
      vertical: ClaySpacing.sm,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ClaySpacing.sm,
      children: children,
    ),
  );
}
