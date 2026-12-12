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
      title: 'إخفاء الملاحظة',
      message:
          'إخفاء ملاحظة ${note.teacherName} عن ${note.studentName}؟ تختفي من '
          'تطبيق الوليّ، وتُلغى رسالتها إن لم تُرسل بعد.',
      confirmLabel: 'إخفاء',
      danger: true,
    );
    if (ok) await service.hide(note.id);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canHide = ref.can(PermissionModule.students, PermissionAction.edit);
    return Scaffold(
      appBar: const ClayAppBar(title: 'ملاحظات الأساتذة', showBack: true),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
            ),
            child: Text(
              'تصل الملاحظة إلى الوليّ فور كتابتها، ويمكنك إخفاؤها بعد ذلك',
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: Wrap(
              spacing: ClaySpacing.sm,
              children: [
                ClayChip(
                  label: 'كل الملاحظات',
                  selected: !_hiddenOnly,
                  onTap: () => setState(() => _hiddenOnly = false),
                ),
                ClayChip(
                  label: 'المخفية',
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
                    message: 'تعذّرت قراءة الملاحظات',
                    onRetry: () => ref.invalidate(_notesProvider),
                  ),
                  data: (all) {
                    final notes = _hiddenOnly
                        ? all.where((n) => n.hidden).toList()
                        : all;
                    if (notes.isEmpty) {
                      return ClayEmptyView(
                        title: _hiddenOnly
                            ? 'لا ملاحظات مخفية'
                            : 'لا ملاحظات بعد',
                        message: 'يكتبها الأستاذ من تطبيقه عن تلميذ يدرّسه',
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
                                          ? 'مخفية'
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
                                    if (note.read) 'قرأها الوليّ',
                                  ].join(' · '),
                                  style: text.bodySmall!.copyWith(
                                    color: p.textMuted,
                                  ),
                                ),
                                if (canHide)
                                  Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: TextButton(
                                      key: Key('note-toggle-${note.id}'),
                                      onPressed: () => _toggle(note),
                                      child: Text(
                                        note.hidden ? 'إظهار' : 'إخفاء',
                                      ),
                                    ),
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
