import 'package:flutter/material.dart';

import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';

/// صفوف قائمة طويلة بارتفاع ثابت [itemExtent]: عمود واحد على الهاتف، وعمودان أو ثلاثة حين تتسع الشاشة، فلا يمتد
/// اسم ورقم هاتف بعرض الحاسوب كله. تُبنى الصفوف الظاهرة وحدها في الحالين.
///
/// كل توزيعات هذا الملف للشكل الجديد: في الشكل المعروف عمود واحد وإجراء أسفل الصفحة على كل الشاشات، كما اعتادوه.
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

  /// أصغر عرض يُقرأ فيه الصف مرتاحاً.
  static const double minColumnWidth = 420;

  /// ارتفاع صف صُمّم بارتفاع [extent] حين يكبّر صاحب الجهاز خطه: نصف الصف تقريباً نص، فيكبر معه ولا يُقصّ.
  static double scaled(BuildContext context, double extent) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return scale <= 1 ? extent : extent * (1 + 0.6 * (scale - 1));
  }

  static int columnsFor(double width) =>
      (width / minColumnWidth).floor().clamp(1, 3);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = context.palette.classic
          ? 1
          : columnsFor(constraints.maxWidth);
      final extent = scaled(context, itemExtent);
      if (columns == 1) {
        return ListView.builder(
          controller: controller,
          padding: padding,
          shrinkWrap: shrinkWrap,
          physics: physics,
          itemCount: itemCount,
          itemExtent: extent,
          itemBuilder: itemBuilder,
        );
      }
      return GridView.builder(
        controller: controller,
        padding: padding,
        shrinkWrap: shrinkWrap,
        physics: physics,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: extent,
          crossAxisSpacing: ClaySpacing.md,
        ),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    },
  );
}

/// صفحة قائمة: [search] ثم [meta] (عدد، مرشّحات) ثم [body]، و[actions] إجراءاتها.
///
/// على الهاتف الإجراءات في شريط أسفل الصفحة تحت الإبهام؛ وعلى الشاشة العريضة بجانب البحث في أعلاها حيث تُرى مع
/// ما تعمل عليه.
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

  /// أزرار (`ClayButton` بـ `expand` على الهاتف)؛ أولها الأهم.
  final List<Widget> actions;

  /// من هذا العرض تصعد الإجراءات إلى أعلى الصفحة.
  static const double wideFrom = 720;

  static bool _wide(BuildContext context, BoxConstraints constraints) =>
      !context.palette.classic && constraints.maxWidth >= wideFrom;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final p = context.palette;
      final wide = _wide(context, constraints);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (search != null || (wide && actions.isNotEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ClaySpacing.screenPadding,
                ClaySpacing.sm,
                ClaySpacing.screenPadding,
                ClaySpacing.sm,
              ),
              child: !wide
                  ? search
                  : Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: search ?? const SizedBox.shrink(),
                            ),
                          ),
                        ),
                        for (final action in actions.reversed) ...[
                          const SizedBox(width: ClaySpacing.md),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: IntrinsicWidth(child: action),
                          ),
                        ],
                      ],
                    ),
            ),
          ...meta,
          Expanded(child: body),
          if (!wide && actions.isNotEmpty)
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
                  padding: EdgeInsets.symmetric(
                    horizontal: ClaySpacing.screenPadding,
                    vertical: p.classic
                        ? ClaySpacing.screenPadding
                        : ClaySpacing.md,
                  ),
                  child: ClayActions(children: actions),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// أزرار إجراءات متتابعة: تحت بعضها بعرض الشاشة على الهاتف، وبجانب بعضها بعرض نصوصها حين تتسع.
class ClayActions extends StatelessWidget {
  const ClayActions({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        ClayListLayout._wide(context, constraints)
        ? Wrap(
            spacing: ClaySpacing.md,
            runSpacing: ClaySpacing.md,
            children: [
              for (final child in children) IntrinsicWidth(child: child),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, child) in children.indexed) ...[
                if (i > 0) const SizedBox(height: ClaySpacing.sm),
                child,
              ],
            ],
          ),
  );
}

/// خانات تصفية القائمة: تحت بعضها على الهاتف، وبجانب بعضها على الشاشة العريضة (كل واحدة بعرض يُقرأ).
class ClayFilterRow extends StatelessWidget {
  const ClayFilterRow({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: ClaySpacing.screenPadding,
      vertical: ClaySpacing.sm,
    ),
    child: LayoutBuilder(
      builder: (context, constraints) =>
          ClayListLayout._wide(context, constraints)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) const SizedBox(width: ClaySpacing.md),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: child,
                    ),
                  ),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) const SizedBox(height: ClaySpacing.sm),
                  child,
                ],
              ],
            ),
    ),
  );
}
