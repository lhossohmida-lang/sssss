import 'dart:math' as math;

import 'package:flutter/material.dart';

/// أسطر متساوية الارتفاع في قائمة أكبر منها تتمرر عمودياً (جدول الحضور تحت بطاقات الفوج): مكانها كلها محجوز،
/// ولا يُبنى منها إلا الظاهر وما حوله. فوج بألف تلميذ يُفتح كفوج بثلاثين.
///
/// تصلح حيث لا تصلح `ListView.builder`: داخل جدول يتمرر أفقياً، فيتمرر رأسه وأسطره معاً.
class WindowedRows extends StatefulWidget {
  const WindowedRows({
    required this.count,
    required this.extent,
    required this.itemBuilder,
    super.key,
  });

  final int count;

  /// ارتفاع السطر الواحد.
  final double extent;
  final IndexedWidgetBuilder itemBuilder;

  /// ما يُبنى زيادة فوق الظاهر وتحته: يغطي التمرير السريع حتى الإطار التالي. وقائمة لا تزيد عليهما معاً
  /// تُبنى كلها.
  static const int overscan = 20;

  @override
  State<WindowedRows> createState() => _WindowedRowsState();
}

class _WindowedRowsState extends State<WindowedRows> {
  /// النافذة تتحرك بعشرة أسطر، فلا يُعاد البناء مع كل سطر يمرّ.
  static const int _step = 10;

  int _first = 0;
  int _last = WindowedRows.overscan * 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_check);
  }

  /// بعد كل إطار (تمرير، أو تغيّر ارتفاع ما فوق الأسطر): أين صارت الأسطر من الشاشة؟ لا يطلب إطاراً
  /// جديداً إلا إن تغيّرت النافذة.
  void _check(Duration _) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_check);
    if (widget.count <= WindowedRows.overscan * 2) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final view = Scrollable.maybeOf(
      context,
      axis: Axis.vertical,
    )?.context.findRenderObject();
    final viewport = view is RenderBox && view.hasSize ? view : null;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final height = viewport?.size.height ?? MediaQuery.sizeOf(context).height;
    final start = (-top / widget.extent).floor() - WindowedRows.overscan;
    final end = ((height - top) / widget.extent).ceil() + WindowedRows.overscan;
    final first = math.max(0, start ~/ _step * _step);
    final last = math.max(first, (end / _step).ceil() * _step);
    if (first == _first && last == _last) return;
    setState(() {
      _first = first;
      _last = last;
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.count <= WindowedRows.overscan * 2;
    final first = all ? 0 : math.min(_first, widget.count);
    final last = all ? widget.count : math.min(_last, widget.count);
    return SizedBox(
      height: widget.count * widget.extent,
      child: Stack(
        children: [
          Positioned(
            top: first * widget.extent,
            left: 0,
            right: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = first; i < last; i++)
                  SizedBox(
                    key: ValueKey(i),
                    height: widget.extent,
                    // كما تفعل القوائم الكسولة: كل سطر وحدة لقارئ الشاشة، ويُرسم وحده.
                    child: RepaintBoundary(
                      child: IndexedSemantics(
                        index: i,
                        child: widget.itemBuilder(context, i),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
