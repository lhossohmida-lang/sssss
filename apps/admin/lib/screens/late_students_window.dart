import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_ui/school_ui.dart';

import 'sms_auto_sender.dart';

/// متأخرو اليوم الذين لم يقرر المدير هل تُرسل رسائلهم.
final lateStudentsProvider = StreamProvider.autoDispose<List<LateSms>>(
  (ref) => ref.watch(smsQueueServiceProvider).watchLate(),
);

/// نافذة صغيرة أعلى التطبيق بالتلاميذ المتأخرين: رسالة التأخر وحدها لا تخرج حتى يختار المدير لمن تُرسل، أو
/// يرسلها للكل بضغطة، أو يتركهم. تظهر في كل الصفحات عدا الماسح (تغطي الكاميرا)، لمن يملك صلاحية الإرسال.
class LateStudentsWindow extends ConsumerWidget {
  const LateStudentsWindow({super.key});

  static const Set<String> _hiddenOn = {'/scan', '/scanner', '/sms/permission'};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = ref.watch(
      sessionProvider.select((s) {
        final session = s.value;
        return session != null &&
            !session.mustChangePassword &&
            (session.can(PermissionModule.sms, PermissionAction.use) ||
                session.can(PermissionModule.sms, PermissionAction.edit));
      }),
    );
    if (!allowed) return const SizedBox.shrink();
    final late = ref.watch(lateStudentsProvider).value ?? const <LateSms>[];
    if (late.isEmpty) return const SizedBox.shrink();
    final route = GoRouter.of(context).routerDelegate;
    return ListenableBuilder(
      listenable: route,
      builder: (context, _) => _LateWindow(
        late: late,
        visible: !_hiddenOn.contains(route.currentConfiguration.uri.path),
      ),
    );
  }
}

class _LateWindow extends ConsumerStatefulWidget {
  const _LateWindow({required this.late, required this.visible});

  final List<LateSms> late;

  /// تبقى حية وهي مخفية، فلا تنسى «لاحقاً».
  final bool visible;

  @override
  ConsumerState<_LateWindow> createState() => _LateWindowState();
}

class _LateWindowState extends ConsumerState<_LateWindow> {
  /// من رآهم المدير وضغط «لاحقاً»: تعود النافذة بهم حين يتأخر غيرهم.
  final Set<String> _later = {};

  /// من رفع عنهم العلامة. الأصل أن الكل محدَّد.
  final Set<String> _skipped = {};
  bool _choosing = false;
  bool _saving = false;

  Future<void> _decide({required Set<String> send}) async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final sent = await ref
          .read(smsQueueServiceProvider)
          .decideLate(
            send: send,
            dismiss: {for (final item in widget.late) item.message.id}
              ..removeAll(send),
          );
      ref.read(smsAutoDispatcherProvider)?.kick();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            sent == 0
                ? tr('لن تُرسل رسالة تأخر إلى أحد')
                : tr('رسائل التأخر الخارجة إلى الأولياء: {0}', [sent]),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _choosing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final late = widget.late;
    final all = {for (final item in late) item.message.id};
    if (!widget.visible || _later.containsAll(all)) {
      return const SizedBox.shrink();
    }
    final chosen = all.difference(_skipped);
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ClaySpacing.sm),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 420,
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
            ),
            child: Material(
              color: p.surface,
              elevation: 8,
              borderRadius: BorderRadius.circular(ClayRadius.lg),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(ClaySpacing.md),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const ClayIcon(Icons.schedule_outlined),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: Text(
                            tr('التلاميذ المتأخرون: {0}', [late.length]),
                            style: text.titleSmall,
                          ),
                        ),
                        // بلا تلميح: هذه الطبقة فوق المتصفّح (Navigator) فلا مكان يُرسم فيه.
                        Semantics(
                          button: true,
                          label: tr('لاحقاً'),
                          excludeSemantics: true,
                          child: ClayPressable(
                            key: const Key('late-later'),
                            onTap: () => setState(() => _later.addAll(all)),
                            builder: (context, _) => const SizedBox.square(
                              dimension: ClaySpacing.minTouchTarget,
                              child: Center(child: ClayIcon(ClayIcons.close)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_choosing)
                      for (final item in late)
                        _LateRow(
                          item: item,
                          chosen: chosen.contains(item.message.id),
                          onChanged: (value) => setState(
                            () => value
                                ? _skipped.remove(item.message.id)
                                : _skipped.add(item.message.id),
                          ),
                        )
                    else
                      Text(
                        late.map((item) => item.student).join(tr('، ')),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium,
                      ),
                    const SizedBox(height: ClaySpacing.md),
                    // زر الشكل المعروف يملأ العرض وحده: بعرض نصه تبقى النافذة صغيرة.
                    Wrap(
                      spacing: ClaySpacing.sm,
                      runSpacing: ClaySpacing.sm,
                      children: [
                        IntrinsicWidth(
                          child: ClayButton(
                            label: !_choosing || chosen.length == all.length
                                ? tr('إرسال للكل')
                                : tr('إرسال للمحدّدين ({0})', [chosen.length]),
                            icon: ClayIcons.sms,
                            ownerOnly: true,
                            loading: _saving,
                            onPressed: _choosing && chosen.isEmpty
                                ? null
                                : () => _decide(send: _choosing ? chosen : all),
                          ),
                        ),
                        if (_choosing)
                          IntrinsicWidth(
                            child: ClayButton(
                              label: tr('لا ترسل لأحد'),
                              kind: ClayButtonKind.secondary,
                              onPressed: _saving
                                  ? null
                                  : () => _decide(send: const {}),
                            ),
                          )
                        else
                          IntrinsicWidth(
                            child: ClayButton(
                              label: tr('اختر'),
                              kind: ClayButtonKind.secondary,
                              onPressed: () => setState(() => _choosing = true),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// تلميذ متأخر ونص رسالته، ومربع تحديده.
class _LateRow extends StatelessWidget {
  const _LateRow({
    required this.item,
    required this.chosen,
    required this.onChanged,
  });

  final LateSms item;
  final bool chosen;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        ClayCheckbox(
          value: chosen,
          semanticLabel: item.student,
          onChanged: onChanged,
        ),
        const SizedBox(width: ClaySpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.student, style: text.titleSmall),
              Text(
                item.message.message,
                style: text.bodySmall!.copyWith(
                  color: context.palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
