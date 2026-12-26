import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

final _notesProvider = StreamProvider.autoDispose<List<StudentNoteItem>>(
  (ref) => ref.watch(studentNoteServiceProvider).watchAll(),
);

/// ملاحظات الأساتذة لأولياء الأمور: تصل دون موافقة، والإدارة تراقبها بعد الإرسال وتُخفي ما لا يصلح.
class StudentNotesScreen extends ConsumerStatefulWidget {
  const StudentNotesScreen({super.key});

  @override
  ConsumerState<StudentNotesScreen> createState() => _StudentNotesScreenState();
}

class _StudentNotesScreenState extends ConsumerState<StudentNotesScreen> {
  bool _hiddenOnly = false;

  Future<void> _toggle(StudentNoteItem note) async {
    final service = ref.read(studentNoteServiceProvider);
    if (note.hidden) {
      await service.unhide(note.id);
      return;
    }
    final ok = await showClayConfirm(
      context,
      title: tr('إخفاء الملاحظة'),
      message: tr(
        'إخفاء ملاحظة {0} عن {1}؟ تختفي من تطبيق الوليّ، وتُلغى رسالتها إن لم تُرسل بعد.',
        [note.teacherName, note.studentName],
      ),
      confirmLabel: tr('إخفاء'),
      danger: true,
    );
    if (ok) await service.hide(note.id);
  }

  Future<void> _delete(StudentNoteItem note) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الملاحظة'),
      message: tr(
        'حذف ملاحظة {0} عن {1}؟ تختفي عند الأستاذ والوليّ والإدارة.',
        [note.teacherName, note.studentName],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok) await ref.read(studentNoteServiceProvider).remove(note.id);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canHide = ref.can(PermissionModule.students, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.students,
      PermissionAction.delete,
    );
    return Scaffold(
      appBar: ClayAppBar(title: tr('ملاحظات الأساتذة'), showBack: true),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
            ),
            child: Text(
              tr('تصل الملاحظة إلى الوليّ فور كتابتها، ويمكنك إخفاؤها بعد ذلك'),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: Wrap(
              spacing: ClaySpacing.sm,
              children: [
                ClayChip(
                  label: tr('كل الملاحظات'),
                  selected: !_hiddenOnly,
                  onTap: () => setState(() => _hiddenOnly = false),
                ),
                ClayChip(
                  label: tr('المخفية'),
                  selected: _hiddenOnly,
                  onTap: () => setState(() => _hiddenOnly = true),
                ),
              ],
            ),
          ),
          Expanded(
            child: ref
                .watch(_notesProvider)
                .when(
                  loading: () => const ClaySkeletonList(),
                  error: (_, _) => ClayErrorView(
                    message: tr('تعذّرت قراءة الملاحظات'),
                    onRetry: () => ref.invalidate(_notesProvider),
                  ),
                  data: (all) {
                    final notes = _hiddenOnly
                        ? all.where((n) => n.hidden).toList()
                        : all;
                    if (notes.isEmpty) {
                      return ClayEmptyView(
                        title: _hiddenOnly
                            ? tr('لا ملاحظات مخفية')
                            : tr('لا ملاحظات بعد'),
                        message: tr('يكتبها الأستاذ من تطبيقه عن تلميذ يدرّسه'),
                        icon: ClayIcons.chat,
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: ClaySpacing.screenPadding,
                      ),
                      itemCount: notes.length,
                      itemBuilder: (context, i) {
                        final note = notes[i];
                        return Padding(
                          padding: const EdgeInsets.only(
                            bottom: ClaySpacing.sm,
                          ),
                          child: ClayCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${note.teacherName} ← '
                                        '${note.studentName}',
                                        style: text.titleSmall,
                                      ),
                                    ),
                                    ClayBadge(
                                      label: note.hidden
                                          ? tr('مخفية')
                                          : note.kind.label,
                                      tone: note.hidden
                                          ? ClayTone.danger
                                          : note.kind == StudentNoteKind.praise
                                          ? ClayTone.success
                                          : ClayTone.neutral,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: ClaySpacing.xs),
                                Text(note.row.body),
                                const SizedBox(height: ClaySpacing.xs),
                                Text(
                                  [
                                    paymentDateText(note.row.createdAt),
                                    if (note.context.isNotEmpty) note.context,
                                    if (note.read) tr('قرأها الوليّ'),
                                  ].join(' · '),
                                  style: text.bodySmall!.copyWith(
                                    color: p.textMuted,
                                  ),
                                ),
                                if (canHide || canDelete)
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    children: [
                                      if (canDelete)
                                        TextButton(
                                          key: Key('note-delete-${note.id}'),
                                          onPressed: () => _delete(note),
                                          child: Text(tr('حذف')),
                                        ),
                                      if (canHide)
                                        TextButton(
                                          key: Key('note-toggle-${note.id}'),
                                          onPressed: () => _toggle(note),
                                          child: Text(
                                            note.hidden
                                                ? tr('إظهار')
                                                : tr('إخفاء'),
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
          ),
        ],
      ),
    );
  }
}
