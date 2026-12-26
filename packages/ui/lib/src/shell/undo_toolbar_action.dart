import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_icons.dart';
import '../clay/clay_overlays.dart';
import 'password_confirm.dart';
import 'providers.dart';

class UndoToolbarAction extends ConsumerWidget {
  const UndoToolbarAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = ref.watch(latestUndoOperationProvider);
    final operation = latest.value;
    final busy = ref.watch(undoInProgressProvider);
    final label = operation == null
        ? tr('لا توجد عملية للتراجع')
        : tr('رجوع إلى الإعداد السابق: {0}', [operation.label]);
    return IconButton(
      tooltip: label,
      onPressed: operation == null || busy
          ? null
          : () => _undo(context, ref, operation),
      icon: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const ClayIcon(Icons.undo_outlined),
    );
  }

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    UndoOperation operation,
  ) async {
    final changes = operation.changeCount == 1
        ? tr('تتضمن تغييراً واحداً.')
        : tr('تتضمن {0} تغييرات.', [operation.changeCount]);
    final title = tr('تراجع عن العملية الأخيرة؟');
    final message = tr('سيتم عكس «{0}». {1}', [operation.label, changes]);
    final confirmed = operation.removesMoney
        ? await confirmWithPassword(
            context,
            title: title,
            message: message,
            confirmLabel: tr('تراجع'),
          )
        : await showClayConfirm(
            context,
            title: title,
            message: message,
            confirmLabel: tr('تراجع'),
            danger: true,
          );
    if (!confirmed || !context.mounted) return;
    ref.read(undoInProgressProvider.notifier).setBusy(true);
    try {
      final result = await ref.read(undoServiceProvider).undoLatest();
      if (!context.mounted) return;
      final message = switch (result.status) {
        UndoWriteStatus.undone => tr('تم التراجع عن «{0}»', [result.label]),
        UndoWriteStatus.conflict => tr('تعذّر التراجع: {0}', [
          result.reason ?? 'تغيّر السجل بعد العملية',
        ]),
        UndoWriteStatus.empty => tr('لا توجد عملية متاحة للتراجع'),
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('تعذّر التراجع: {0}', [error]))),
        );
      }
    } finally {
      if (context.mounted) {
        ref.read(undoInProgressProvider.notifier).setBusy(false);
      }
    }
  }
}
