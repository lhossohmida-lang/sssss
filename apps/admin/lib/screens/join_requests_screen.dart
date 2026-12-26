import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// طلبات التسجيل من الأولياء والزوار: المعلّقة أولاً.
class JoinRequestsScreen extends ConsumerWidget {
  const JoinRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(joinRequestsProvider(null));
    return Scaffold(
      appBar: ClayAppBar(title: tr('طلبات التسجيل'), showBack: true),
      body: requests.when(
        loading: () => const ClaySkeletonList(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة الطلبات'),
          onRetry: () => ref.invalidate(joinRequestsProvider),
        ),
        data: (items) => items.isEmpty
            ? ClayEmptyView(
                title: tr('لا طلبات بعد'),
                message: tr('تظهر هنا طلبات الأولياء والزوار'),
                icon: ClayIcons.students,
              )
            : ListView.builder(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                itemCount: items.length,
                itemBuilder: (_, i) => _RequestCard(item: items[i]),
              ),
      ),
    );
  }
}

class _RequestCard extends ConsumerWidget {
  const _RequestCard({required this.item});

  final JoinRequestItem item;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ValidationException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(e.errors.values.join(tr('، ')))),
      );
    }
  }

  Future<void> _place(BuildContext context, WidgetRef ref) async {
    final service = ref.read(joinRequestServiceProvider);
    final groups = await service.groups(item.request.subjectId);
    if (!context.mounted) return;
    // '' تعني قائمة الانتظار.
    final choice = await showClayDialog<String>(
      context,
      title: tr('أين يوضع {0}؟', [item.studentName ?? 'التلميذ']),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (groups.isEmpty) Text(tr('لا أفواج لهذه المادة بعد.')),
          for (final group in groups)
            Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                child: ClayButton(
                  label:
                      '${group.option.label} · '
                      '${group.isWaiting ? tr('فوج منتظِر') : tr('فوج نشط')}'
                      ' (${group.option.studentCount})',
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => Navigator.of(context).pop(group.option.id),
                ),
              ),
            ),
          Builder(
            builder: (context) => ClayButton(
              label: tr('قائمة انتظار المادة'),
              kind: ClayButtonKind.secondary,
              expand: true,
              onPressed: () => Navigator.of(context).pop(''),
            ),
          ),
        ],
      ),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: tr('إلغاء'),
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
    if (choice == null || !context.mounted) return;
    await _run(
      context,
      () => choice.isEmpty
          ? service.placeInWaitingList(item.id)
          : service.placeInGroup(item.id, choice),
      choice.isEmpty ? tr('أضيف إلى قائمة الانتظار') : tr('أضيف إلى الفوج'),
    );
  }

  Future<void> _reject(BuildContext context, WidgetRef ref) async {
    final ok = await showClayConfirm(
      context,
      title: tr('رفض الطلب'),
      message: tr('يُغلق طلب التسجيل في «{0}».', [item.subjectName]),
      confirmLabel: tr('رفض'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await _run(
      context,
      () => ref.read(joinRequestServiceProvider).reject(item.id),
      tr('رُفض الطلب'),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الطلب'),
      message: tr('يختفي طلب «{0}» من القائمة، ويبقى التلميذ حيث وُضع.', [
        item.subjectName,
      ]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await _run(
      context,
      () => ref.read(joinRequestServiceProvider).remove(item.id),
      tr('حُذف الطلب'),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.requests, PermissionAction.edit);
    final request = item.request;
    final who = item.fromVisitor
        ? (request.contactName.isEmpty
              ? tr('زائر بلا اسم')
              : request.contactName)
        : (item.studentName ?? tr('تلميذ محذوف'));
    final (status, tone) = switch (request.status) {
      JoinStatus.accepted => (
        item.groupNumber != null
            ? tr('الفوج {0}', [item.groupNumber])
            : item.fromVisitor
            ? tr('تم الاتصال')
            : tr('قائمة الانتظار'),
        ClayTone.success,
      ),
      JoinStatus.rejected => (tr('مرفوض'), ClayTone.danger),
      _ => (tr('جديد'), ClayTone.warning),
    };
    final created = DateTime.fromMillisecondsSinceEpoch(request.createdAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(who, style: text.titleMedium)),
                ClayBadge(label: status, tone: tone),
              ],
            ),
            Text(tr('المادة: {0}', [item.subjectName]), style: text.bodyMedium),
            Text(
              '${item.fromVisitor ? tr('من زائر') : tr('من الوليّ {0}', [item.parentName ?? ''])}'
              ' · ${DateKey.of(created)}',
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            if (item.phone.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(
                        item.phone,
                        textAlign: TextAlign.right,
                        style: text.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('نسخ الهاتف'),
                    icon: const ClayIcon(Icons.copy_outlined),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: item.phone)),
                  ),
                ],
              ),
            if (request.note.isNotEmpty)
              Text(tr('ملاحظة: {0}', [request.note]), style: text.bodyMedium),
            if (!item.isPending && canEdit)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => _delete(context, ref),
                  icon: const ClayIcon(ClayIcons.delete),
                  label: Text(tr('حذف')),
                ),
              ),
            if (item.isPending && canEdit) ...[
              const SizedBox(height: ClaySpacing.md),
              Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.sm,
                children: [
                  if (item.fromVisitor)
                    ClayButton(
                      label: tr('تم الاتصال'),
                      onPressed: () => _run(
                        context,
                        () => ref
                            .read(joinRequestServiceProvider)
                            .markContacted(item.id),
                        tr('أُغلق الطلب'),
                      ),
                    )
                  else
                    ClayButton(
                      label: tr('وضعه في فوج'),
                      onPressed: () => _place(context, ref),
                    ),
                  ClayButton(
                    label: tr('رفض'),
                    kind: ClayButtonKind.secondary,
                    onPressed: () => _reject(context, ref),
                  ),
                ],
              ),
              if (item.fromVisitor)
                Padding(
                  padding: const EdgeInsets.only(top: ClaySpacing.sm),
                  child: Text(
                    tr(
                      'بعد الاتصال به سجّله من «تسجيل تلميذ» ثم اضغط «تم الاتصال».',
                    ),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
