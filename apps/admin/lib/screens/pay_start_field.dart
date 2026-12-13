import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// دفع شهر دورة معيّنة لتلميذ: ما تُعرض أيامه.
typedef PayStartKey = ({String studentId, String groupId, int cycle});

/// أيام يمكن أن يبدأ منها الدفع من [PayStartKey.cycle] وما بعده (R24). فارغة إن لم تكن في تلك الدورة
/// حصة غير مدفوعة معروفة (فوج بلا جدول مثلاً)، فيُدفع المبلغ للدورة نفسها كما هو.
final payStartsProvider = FutureProvider.autoDispose
    .family<List<PayStart>, PayStartKey>((ref, key) async {
      final starts = await ref
          .watch(paymentServiceProvider)
          .payStarts(
            studentId: key.studentId,
            groupId: key.groupId,
            fromCycle: key.cycle,
          );
      return starts.firstOrNull?.cycleNumber == key.cycle ? starts : const [];
    });

/// خانة «يبدأ الدفع من»: الافتراضي أول حصة غير مدفوعة.
class PayStartField extends ConsumerWidget {
  const PayStartField({
    required this.starts,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final PayStartKey starts;

  /// معرّف الحصة المختارة، و`null` للافتراضي.
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(payStartsProvider(starts)).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayDropdown<String>(
        key: const ValueKey('pay-start'),
        label: tr('يبدأ الدفع من'),
        helper: tr('ما قبل هذا اليوم يبقى مستحقاً'),
        searchable: false,
        value: list.any((s) => s.sessionId == value)
            ? value
            : list.first.sessionId,
        options: [
          for (final s in list) ClayOption(value: s.sessionId, label: s.label),
        ],
        onChanged: onChanged,
      ),
    );
  }
}
