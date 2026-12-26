import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'guests_panel.dart';
import 'payment_receipt.dart';

/// الحضور: حصص يوم محدد (اليوم افتراضياً)، ومنها إلى ورقة حضور الحصة.
class AttendanceScreen extends ConsumerStatefulWidget {
  const AttendanceScreen({super.key});

  @override
  ConsumerState<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends ConsumerState<AttendanceScreen> {
  late DateTime _date = _today();

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void _shift(int days) => setState(
    () => _date = DateTime(_date.year, _date.month, _date.day + days),
  );

  Future<void> _pick() async {
    final picked = await showClayDatePicker(
      context,
      title: tr('يوم الحصص'),
      initial: _date,
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final key = DateKey.of(_date);
    final isToday = key == DateKey.of(DateTime.now());
    final sessions = ref.watch(daySessionsProvider(key));

    return Scaffold(
      appBar: ClayAppBar(title: tr('الحضور'), showBack: true),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: tr('اليوم السابق'),
                  icon: const ClayIcon(Icons.chevron_left_outlined),
                  onPressed: () => _shift(-1),
                ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      children: [
                        Text(
                          trWeekday(_date.weekday),
                          textAlign: TextAlign.center,
                          style: text.titleMedium,
                        ),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            key,
                            style: text.bodySmall!.copyWith(color: p.textMuted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('اليوم التالي'),
                  icon: const ClayIcon(Icons.chevron_right_outlined),
                  onPressed: () => _shift(1),
                ),
                IconButton(
                  tooltip: tr('اختيار يوم'),
                  icon: const ClayIcon(ClayIcons.schedule),
                  onPressed: _pick,
                ),
              ],
            ),
          ),
          if (!isToday)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.xs),
              child: ClayChip(
                label: tr('العودة إلى اليوم'),
                icon: ClayIcons.check,
                onTap: () => setState(() => _date = _today()),
              ),
            ),
          Expanded(
            child: sessions.when(
              loading: () => const ClayLoadingView(),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة حصص اليوم'),
                onRetry: () => ref.invalidate(daySessionsProvider),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return ClayEmptyView(
                    title: tr('لا حصص في هذا اليوم'),
                    icon: ClayIcons.schedule,
                  );
                }
                return ClayRows(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ClaySpacing.screenPadding,
                  ),
                  itemCount: items.length,
                  itemExtent: 112,
                  itemBuilder: (context, i) => _SessionTile(item: items[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({required this.item});

  final DaySession item;

  @override
  Widget build(BuildContext context) {
    final s = item.session;
    final times =
        '${DateKey.formatMinutes(s.startMinutes)}–'
        '${DateKey.formatMinutes(s.endMinutes)}';
    final badge = item.cancelled
        ? ClayBadge(label: tr('ملغاة'), tone: ClayTone.danger)
        : item.closed
        ? ClayBadge(label: tr('مغلقة'), tone: ClayTone.neutral)
        : item.students > 0 && item.unmarked == 0
        ? ClayBadge(label: tr('مكتملة'), tone: ClayTone.success)
        : ClayBadge(
            label: item.students == 0
                ? tr('بلا تلاميذ')
                : tr('{0} بلا تسجيل', [item.unmarked]),
            tone: ClayTone.warning,
          );
    return ClayListTile(
      title: tr('الفوج {0} · {1}', [item.groupNumber, item.subjectName]),
      subtitle: tr('{0} · {1} · {2}\nحاضر {3} · غائب {4} · برخصة {5}', [
        times,
        item.teacherName,
        item.roomName ?? 'بلا قاعة',
        item.present,
        item.absent,
        item.excused,
      ]),
      subtitleLines: 2,
      onTap: () => context.push('/attendance/${item.id}'),
      trailing: [badge],
    );
  }
}

/// ورقة الحضور في الإدارة بصلاحياتها: التسجيل لمن يملك إضافة أو تعديل الحضور،
/// و«غائب برخصة» لهم أيضاً.
class AdminSessionRoster extends ConsumerWidget {
  const AdminSessionRoster({required this.sessionId, super.key});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canWrite =
        ref.can(PermissionModule.attendance, PermissionAction.add) ||
        ref.can(PermissionModule.attendance, PermissionAction.edit);
    return SessionRosterScreen(
      sessionId: sessionId,
      canWrite: canWrite,
      canExcuse: canWrite,
      // تلاميذ لمرة واحدة أو من فوج آخر يحضرون هذه الحصة ويدفعون ثمنها.
      belowHeader: canWrite
          ? (roster) => Column(
              children: [
                GuestsButton(roster: roster),
                SessionActions(roster: roster),
              ],
            )
          : null,
    );
  }
}

/// أزرار الإدارة في ورقة الحصة: دفع الحصة لكل حاضر لم يسدّد دورته، وحذف حضور الحصة كله.
class SessionActions extends ConsumerStatefulWidget {
  const SessionActions({required this.roster, super.key});

  final SessionRoster roster;

  @override
  ConsumerState<SessionActions> createState() => _SessionActionsState();
}

class _SessionActionsState extends ConsumerState<SessionActions> {
  bool _busy = false;

  /// [action] يعيد رسالة تُعرض، أو `null` إن عرض رسالته بنفسه.
  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final message = await action();
      if (message != null) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } on ValidationException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.errors.values.isEmpty
                ? tr('تعذّرت العملية')
                : e.errors.values.first,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final sure = await showClayDialog<bool>(
      context,
      title: tr('حذف حضور الحصة كله؟'),
      content: Text(
        tr(
          'تعود الحصة بلا تسجيل لكل تلاميذها (ولو كانت مغلقة)، وتُحذف أرصدة الغياب برخصة فيها. المدفوعات لا تتغير.',
        ),
      ),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: tr('إلغاء'),
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ),
        Builder(
          builder: (context) => ClayButton(
            label: tr('حذف الحضور'),
            kind: ClayButtonKind.danger,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ),
      ],
    );
    if (sure != true || !mounted) return;
    await _run(() async {
      final count = await ref
          .read(attendanceServiceProvider)
          .clearSession(widget.roster.session.id);
      return tr('حُذف حضور {0} تلميذ في هذه الحصة', [count]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final roster = widget.roster;
    if (roster.cancelled) return const SizedBox.shrink();
    final canPay = ref.can(PermissionModule.receiveMoney, PermissionAction.use);
    final marked = roster.students.length - roster.unmarked;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ClaySpacing.screenPadding,
        0,
        ClaySpacing.screenPadding,
        ClaySpacing.md,
      ),
      child: Wrap(
        spacing: ClaySpacing.sm,
        runSpacing: ClaySpacing.sm,
        children: [
          if (canPay && roster.count(AttendanceStatus.present) > 0)
            ClayButton(
              label: tr('دفع الحصة للحاضرين'),
              icon: ClayIcons.check,
              kind: ClayButtonKind.secondary,
              loading: _busy,
              onPressed: () => _run(() async {
                final paid = await ref
                    .read(paymentServiceProvider)
                    .paySessionForPresentRows(roster.session.id);
                if (paid.isEmpty) {
                  return tr('كل الحاضرين سدّدوا دورتهم أو معفون');
                }
                if (context.mounted) {
                  announcePayments(
                    context,
                    paid,
                    message: tr('دُفعت الحصة لـ{0} تلميذ', [paid.length]),
                  );
                }
                return null;
              }),
            ),
          if (marked > 0)
            ClayButton(
              label: tr('حذف حضور الحصة'),
              icon: ClayIcons.delete,
              kind: ClayButtonKind.secondary,
              loading: _busy,
              onPressed: _clear,
            ),
        ],
      ),
    );
  }
}
