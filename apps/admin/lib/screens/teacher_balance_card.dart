import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// حسابات الأستاذ عن كل أفواجه (يُعاد حسابها عند فتح الملف).
final teacherAccountsProvider = FutureProvider.autoDispose
    .family<List<TeacherGroupAccount>, String>(
      (ref, teacherId) =>
          ref.watch(payoutServiceProvider).teacherAccounts(teacherId),
    );

/// بطاقة «حساب الأستاذ مع المدرسة» في ملفه: لكل فوج ما يستحقه وما دُفع له، والمجموع: له على
/// المدرسة أم عليه لها (دُفع له أكثر مما يستحق). لمن يرى خلاص الأساتذة.
class TeacherBalanceCard extends ConsumerWidget {
  const TeacherBalanceCard({required this.teacherId, super.key});

  final String teacherId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.can(PermissionModule.payouts, PermissionAction.view)) {
      return const SizedBox.shrink();
    }
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final accounts = ref.watch(teacherAccountsProvider(teacherId));
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: accounts.when(
          loading: () => const SizedBox(
            height: 64,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => Text(
            tr('تعذّر حساب ما للأستاذ وما عليه'),
            style: text.bodyMedium!.copyWith(color: p.textMuted),
          ),
          data: (list) {
            final earned = list.fold(0, (s, g) => s + g.account.earned);
            final paid = list.fold(0, (s, g) => s + g.account.paid);
            final balance = earned - paid;
            final owes = balance < 0;
            final color = balance == 0
                ? p.textMuted
                : owes
                ? p.status.danger
                : p.status.success;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('حساب الأستاذ مع المدرسة'), style: text.titleMedium),
                const SizedBox(height: ClaySpacing.sm),
                Text(
                  balance == 0
                      ? tr('الحساب متوازن: لا له ولا عليه')
                      : owes
                      ? tr('عليه للمدرسة {0}', [Money.format(-balance)])
                      : tr('له على المدرسة {0}', [Money.format(balance)]),
                  key: const Key('teacher-balance'),
                  style: text.headlineSmall!.copyWith(color: color),
                ),
                const SizedBox(height: ClaySpacing.xs),
                Text(
                  tr('يستحق {0} · دُفع له {1}', [
                    Money.format(earned),
                    Money.format(paid),
                  ]),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.sm),
                    child: Text(
                      tr('لا أفواج لهذا الأستاذ'),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                  ),
                for (final g in list) ...[
                  const Divider(height: ClaySpacing.lg),
                  Text(g.label, style: text.titleSmall),
                  const SizedBox(height: ClaySpacing.xs),
                  Text(
                    tr('يستحق {0} · دُفع له {1} · {2} {3}', [
                      Money.format(g.account.earned),
                      Money.format(g.account.paid),
                      g.account.balance < 0 ? 'عليه' : 'له',
                      Money.format(g.account.balance.abs()),
                    ]),
                    style: text.bodySmall!.copyWith(
                      color: g.account.balance < 0
                          ? p.status.danger
                          : p.textMuted,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
