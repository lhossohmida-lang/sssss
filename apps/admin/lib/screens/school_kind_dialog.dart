import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// يسأل المدير مرة واحدة عن نوع مدرسته (خاصة بأقسام، أو دروس دعم بأفواج، أو الاثنان) عند أول دخول لمدرسة
/// جديدة. المدرسة القائمة (فيها أفواج أو أقسام) تُضبط بصمت على «أفواج دعم» فلا يتغير شيء لمن يعمل بها.
class SchoolKindGate extends ConsumerStatefulWidget {
  const SchoolKindGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SchoolKindGate> createState() => _SchoolKindGateState();
}

class _SchoolKindGateState extends ConsumerState<SchoolKindGate> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider.select((s) => s.value));
    if (!_checked &&
        session != null &&
        ref.watch(schoolKindPromptEnabledProvider)) {
      _checked = true;
      // العامل بلا إذن تعديل الإعدادات لا يُسأل ولا يُكتب شيء باسمه؛ يسأل المدير عند أول دخول له.
      if (session.can(PermissionModule.settings, PermissionAction.edit)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_ask());
        });
      }
    }
    return widget.child;
  }

  Future<void> _ask() async {
    final service = ref.read(settingsServiceProvider);
    final settings = await service.load();
    if (settings.featuresChosen || !mounted) return;
    final db = ref.read(runtimeProvider).db;
    final hasGroups =
        await (db.select(db.groups)
              ..where((g) => g.deletedAt.isNull())
              ..limit(1))
            .get();
    if (hasGroups.isNotEmpty) {
      await service.save(
        settings.copyWith(
          featuresChosen: true,
          supportGroupsEnabled: true,
          privateClassesEnabled: settings.privateClassesEnabled,
        ),
      );
      return;
    }
    if (!mounted) return;
    final choice = await showDialog<({bool classes, bool support})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const SchoolKindDialog(),
    );
    if (choice == null) return;
    await service.save(
      settings.copyWith(
        featuresChosen: true,
        privateClassesEnabled: choice.classes,
        supportGroupsEnabled: choice.support,
      ),
    );
  }
}

/// «ما نوع مدرستك؟»: مربعا اختيار (يمكن الاثنان)، و«متابعة» لا تعمل قبل اختيار واحد على الأقل.
class SchoolKindDialog extends StatefulWidget {
  const SchoolKindDialog({super.key});

  @override
  State<SchoolKindDialog> createState() => _SchoolKindDialogState();
}

class _SchoolKindDialogState extends State<SchoolKindDialog> {
  bool _classes = false;
  bool _support = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('ما نوع مدرستك؟'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('يمكنك اختيار الاثنين، وتغيير ذلك لاحقاً من الإعدادات.'),
            CheckboxListTile(
              key: const ValueKey('kind-private'),
              contentPadding: EdgeInsets.zero,
              title: const Text('مدرسة خاصة (أقسام وبرنامج يومي)'),
              value: _classes,
              onChanged: (v) => setState(() => _classes = v ?? false),
            ),
            CheckboxListTile(
              key: const ValueKey('kind-support'),
              contentPadding: EdgeInsets.zero,
              title: const Text('مدرسة دروس دعم (أفواج)'),
              value: _support,
              onChanged: (v) => setState(() => _support = v ?? false),
            ),
          ],
        ),
        actions: [
          FilledButton(
            key: const ValueKey('kind-continue'),
            onPressed: _classes || _support
                ? () => Navigator.of(
                    context,
                  ).pop((classes: _classes, support: _support))
                : null,
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
  }
}
