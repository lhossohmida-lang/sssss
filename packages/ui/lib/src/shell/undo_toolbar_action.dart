import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_overlays.dart';
import 'providers.dart';

class UndoToolbarAction extends ConsumerWidget {
  const UndoToolbarAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = ref.watch(latestUndoOperationProvider);
    final operation = latest.value;
    final busy = ref.watch(undoInProgressProvider);
    final label = operation == null
        ? 'لا توجد عملية للتراجع'
        : 'رجوع إلى الإعداد السابق: ${operation.label}';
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
          : const Icon(Icons.undo_rounded),
    );
  }

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    UndoOperation operation,
  ) async {
    final changes = operation.changeCount == 1
        ? 'تتضمن تغييراً واحداً.'
        : 'تتضمن ${operation.changeCount} تغييرات.';
    final confirmed = await showClayConfirm(
      context,
      title: 'تراجع عن العملية الأخيرة؟',
      message: 'سيتم عكس «${operation.label}». $changes',
      confirmLabel: 'تراجع',
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
    ref.read(undoInProgressProvider.notifier).setBusy(true);
    try {
      final result = await ref.read(undoServiceProvider).undoLatest();
      if (!context.mounted) return;
      final message = switch (result.status) {
        UndoWriteStatus.undone => 'تم التراجع عن «${result.label}»',
        UndoWriteStatus.conflict =>
          'تعذّر التراجع: ${result.reason ?? 'تغيّر السجل بعد العملية'}',
        UndoWriteStatus.empty => 'لا توجد عملية متاحة للتراجع',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذّر التراجع: $error')));
      }
    } finally {
      if (context.mounted) {
        ref.read(undoInProgressProvider.notifier).setBusy(false);
      }
    }
  }
}
