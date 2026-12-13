import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// ملفات المجموعة: دروس وتمارين يرفعها الأستاذ لتلاميذه، يفتح كل ملف
/// بالضغط عليه، وتُعاد تسميته أو يُحذف.
class GroupFilesScreen extends ConsumerWidget {
  const GroupFilesScreen({required this.groupId, super.key});

  final String groupId;

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    GroupFileItem item,
  ) async {
    final me = ref.read(myTeacherIdProvider);
    if (me == null) return;
    final title = await showClayDialog<String>(
      context,
      title: tr('تعديل العنوان'),
      content: _TitleField(initial: item.title),
    );
    if (title == null) return;
    try {
      await ref
          .read(groupFileServiceProvider)
          .rename(item.id, title: title, teacherId: me);
    } on ValidationException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.errors.values.first)));
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    GroupFileItem item,
  ) async {
    final me = ref.read(myTeacherIdProvider);
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الملف'),
      message: tr('سيُحذف «{0}» من الفوج ولن يراه التلاميذ.', [item.title]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || me == null) return;
    await ref.read(groupFileServiceProvider).remove(item.id, teacherId: me);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final group = ref.watch(groupItemProvider(groupId));
    final files = ref.watch(groupFilesProvider(groupId));
    return Scaffold(
      appBar: ClayAppBar(
        title: group == null
            ? tr('الملفات')
            : tr('ملفات الفوج {0}', [group.number]),
        showBack: true,
      ),
      body: Column(
        children: [
          Expanded(
            child: files.when(
              loading: () => const ClaySkeletonList(),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة الملفات'),
                onRetry: () => ref.invalidate(groupFilesProvider),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return ClayEmptyView(
                    title: tr('لا ملفات بعد'),
                    message: tr('ارفع دروساً أو تمارين PDF لتلاميذ فوجك'),
                    icon: ClayIcons.files,
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  itemCount: items.length,
                  itemExtent: 96,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return ClayListTile(
                      title: item.title,
                      subtitle:
                          '${item.fileName} · ${fileSizeText(item.sizeBytes)}',
                      leading: Icon(
                        item.isPdf ? ClayIcons.files : ClayIcons.receipt,
                        color: p.accent,
                      ),
                      onTap: () => openGroupFile(context, ref, item),
                      trailing: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            item.uploaded
                                ? ClayBadge(
                                    label: tr('مرفوع'),
                                    tone: ClayTone.success,
                                  )
                                : ClayBadge(
                                    label: tr('في الانتظار'),
                                    tone: ClayTone.warning,
                                  ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: tr('تعديل العنوان'),
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(ClayIcons.edit, size: 20),
                                  onPressed: () => _rename(context, ref, item),
                                ),
                                IconButton(
                                  tooltip: tr('حذف الملف'),
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    ClayIcons.delete,
                                    size: 20,
                                    color: p.status.danger,
                                  ),
                                  onPressed: () => _delete(context, ref, item),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('ملفات PDF أو صور، حتى 10 م.ب للملف'),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
                const SizedBox(height: ClaySpacing.sm),
                ClayButton(
                  label: tr('إضافة ملف'),
                  icon: ClayIcons.add,
                  expand: true,
                  onPressed: () => context.push('/groups/$groupId/files/new'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// حقل عنوان داخل حوار: يملك متحكّمه، ويعيد النص عند «حفظ».
class _TitleField extends StatefulWidget {
  const _TitleField({required this.initial});

  final String initial;

  @override
  State<_TitleField> createState() => _TitleFieldState();
}

class _TitleFieldState extends State<_TitleField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClayTextField(controller: _controller, label: tr('عنوان الملف')),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('حفظ'),
          expand: true,
          onPressed: () => Navigator.of(context).pop(_controller.text),
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// إضافة ملف: اختيار الملف من الجهاز، وعنوان (اسم الملف افتراضاً)، ثم حفظ
/// يضعه في المجموعة ويرفعه في الخلفية.
class AddGroupFileScreen extends ConsumerStatefulWidget {
  const AddGroupFileScreen({required this.groupId, super.key});

  final String groupId;

  @override
  ConsumerState<AddGroupFileScreen> createState() => _AddGroupFileScreenState();
}

class _AddGroupFileScreenState extends ConsumerState<AddGroupFileScreen> {
  final _title = TextEditingController();
  PickedFile? _file;
  bool _saving = false;
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    PickedFile? picked;
    try {
      picked = await ref
          .read(fileSourceProvider)
          .pick(
            context,
            extensions: GroupFileService.allowedExtensions.toList(),
          );
    } on Exception {
      if (mounted) {
        setState(
          () =>
              _errors = {GroupFileService.fieldFile: tr('تعذّرت قراءة الملف')},
        );
      }
      return;
    }
    if (picked == null || !mounted) return;
    setState(() {
      _file = picked;
      _errors = const {};
      // العنوان الافتراضي اسم الملف بلا امتداده، ما لم يكتب الأستاذ عنواناً.
      if (_title.text.trim().isEmpty) {
        final dot = picked!.name.lastIndexOf('.');
        _title.text = dot > 0 ? picked.name.substring(0, dot) : picked.name;
      }
    });
  }

  Future<void> _save() async {
    final me = ref.read(myTeacherIdProvider);
    final file = _file;
    if (me == null || _saving) return;
    if (file == null) {
      setState(
        () => _errors = {GroupFileService.fieldFile: tr('اختر الملف أولاً')},
      );
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
    });
    try {
      await ref
          .read(groupFileServiceProvider)
          .add(
            groupId: widget.groupId,
            teacherId: me,
            title: _title.text,
            fileName: file.name,
            bytes: file.bytes,
          );
      if (mounted) context.pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final file = _file;
    return Scaffold(
      appBar: ClayAppBar(title: tr('إضافة ملف'), showBack: true),
      body: ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          ClayButton(
            label: file == null ? tr('اختيار ملف') : tr('تغيير الملف'),
            icon: ClayIcons.files,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _pick,
          ),
          if (file != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(
                '${file.name} · ${fileSizeText(file.bytes.length)}',
                style: text.bodyMedium,
              ),
            ),
          if (_errors[GroupFileService.fieldFile] != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.xs),
              child: Text(
                _errors[GroupFileService.fieldFile]!,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
            ),
          if (_errors[GroupFileService.fieldGroup] != null)
            Text(
              _errors[GroupFileService.fieldGroup]!,
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          const SizedBox(height: ClaySpacing.lg),
          ClayTextField(
            controller: _title,
            label: tr('عنوان الملف'),
            hint: tr('مثال: تمارين الفصل الأول'),
            error: _errors[GroupFileService.fieldTitle],
          ),
          const SizedBox(height: ClaySpacing.xl),
          ClayButton(
            label: tr('حفظ ورفع'),
            icon: ClayIcons.check,
            expand: true,
            loading: _saving,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
