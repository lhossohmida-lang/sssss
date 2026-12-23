import 'dart:math' as math;

import 'package:flutter/material.dart';

/// قائمة داخل بطاقة أو نافذة: القليلة تُعرض كاملة في مكانها، والكثيرة (فوج بمئات التلاميذ) في إطار محدود
/// الارتفاع يتمرر وحده ولا يُبنى منه إلا الظاهر، فلا يبتعد ما تحتها ولا يثقل فتحها.
class BoundedList extends StatelessWidget {
  const BoundedList({
    required this.count,
    required this.itemBuilder,
    this.maxHeight = 360,
    super.key,
  });

  final int count;
  final IndexedWidgetBuilder itemBuilder;

  /// ارتفاع الإطار حين يكثر ما فيه (ولا يتجاوز نصف الشاشة).
  final double maxHeight;

  /// ما لا يزيد عليه يُعرض كاملاً.
  static const int eager = 30;

  @override
  Widget build(BuildContext context) {
    if (count <= eager) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < count; i++) itemBuilder(context, i)],
      );
    }
    return SizedBox(
      height: math.min(maxHeight, MediaQuery.sizeOf(context).height / 2),
      child: ListView.builder(
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: count,
        itemBuilder: itemBuilder,
      ),
    );
  }
}
