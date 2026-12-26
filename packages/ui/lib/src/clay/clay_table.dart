import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart' show tr;

import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_container.dart';
import 'clay_display.dart';
import 'clay_layout.dart';
import 'clay_pressable.dart';

/// عمود في [ClayTable]. [flex] عرض نسبي، و[width] عرض ثابت يتقدم عليه.
class ClayColumn<T> {
  const ClayColumn({
    required this.title,
    required this.cell,
    this.flex = 1,
    this.width,
    this.numeric = false,
  });

  final String title;

  /// يبني خلية الصف. للنص البسيط استعمل `Text`.
  final Widget Function(BuildContext context, T row) cell;
  final int flex;
  final double? width;

  /// الأرقام تُحاذى إلى نهاية الخلية وتُكتب يسار-يمين.
  final bool numeric;
}

/// جدول عريض لنسخة Windows: رأس ثابت وصفوف في `ListView.builder` بارتفاع
/// ثابت (فيبقى التمرير سلساً مهما كثرت الصفوف).
class ClayTable<T> extends StatelessWidget {
  const ClayTable({
    required this.columns,
    required this.rows,
    this.onRowTap,
    this.rowHeight = 52,
    this.emptyTitle = 'لا توجد بيانات',
    super.key,
  }) : assert(rowHeight >= 40, 'ارتفاع الصف 40 على الأقل');

  final List<ClayColumn<T>> columns;
  final List<T> rows;
  final ValueChanged<T>? onRowTap;
  final double rowHeight;
  final String emptyTitle;

  Widget _cells(BuildContext context, T? row, {required TextStyle? style}) {
    return Row(
      children: [
        for (final column in columns)
          _sized(
            column,
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.palette.classic
                    ? ClaySpacing.sm
                    : ClaySpacing.md,
              ),
              child: Align(
                alignment: column.numeric
                    ? AlignmentDirectional.centerEnd
                    : AlignmentDirectional.centerStart,
                child: row == null
                    ? Text(
                        column.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      )
                    : Directionality(
                        textDirection: column.numeric
                            ? TextDirection.ltr
                            : Directionality.of(context),
                        child: column.cell(context, row),
                      ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sized(ClayColumn<T> column, Widget child) => column.width != null
      ? SizedBox(width: column.width, child: child)
      : Expanded(flex: column.flex, child: child);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return ClayContainer(
      padding: p.classic ? const EdgeInsets.all(ClaySpacing.xs) : null,
      child: Column(
        children: [
          SizedBox(
            height: 48,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: p.surfacePressed,
                borderRadius: p.classic
                    ? BorderRadius.circular(ClayRadius.md)
                    : BorderRadius.vertical(
                        top: Radius.circular(ClayRadius.lg - 1),
                      ),
              ),
              child: Semantics(
                header: true,
                child: _cells(
                  context,
                  null,
                  style: text.labelLarge!.copyWith(color: p.textMuted),
                ),
              ),
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? ClayEmptyView(title: tr(emptyTitle))
                : ListView.builder(
                    itemCount: rows.length,
                    itemExtent: ClayRows.scaled(context, rowHeight),
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      Widget content(Color? color) => DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          border: Border(
                            bottom: BorderSide(
                              color: p.classic
                                  ? p.outline.withValues(alpha: 0.4)
                                  : p.outline,
                            ),
                          ),
                        ),
                        child: _cells(context, row, style: null),
                      );
                      if (onRowTap == null) return content(null);
                      return ClayPressable(
                        onTap: () => onRowTap!(row),
                        radius: 0,
                        builder: (context, state) => content(
                          state.pressed
                              ? p.accent.withValues(alpha: 0.10)
                              : state.hovered
                              ? p.accent.withValues(alpha: 0.04)
                              : null,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
