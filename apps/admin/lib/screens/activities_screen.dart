import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

final Provider<ActivityService> activityServiceProvider =
    Provider<ActivityService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ActivityService(runtime.db, runtime.writer);
    });

final activitiesProvider = StreamProvider.autoDispose<List<ActivityRow>>(
  (ref) => ref.watch(activityServiceProvider).watch(),
);

/// «النشاطات المدرسية»: ما يراه الأولياء والزوار في تطبيق التلميذ. تبويب في «النشاطات والفعاليات»،
/// يديره من له صلاحية الفعاليات أو الأفواج (كما كان قبل الفعاليات).
class ActivitiesTab extends ConsumerWidget {
  const ActivitiesTab({super.key});

  static bool _can(WidgetRef ref, PermissionAction action) =>
      ref.can(PermissionModule.events, action) ||
      ref.can(PermissionModule.groups, action);

  Future<void> _edit(BuildContext context, [ActivityRow? activity]) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ActivityDialog(activity: activity),
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ActivityRow activity,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف النشاط'),
      message: tr('لن يظهر «{0}» للأولياء والزوار.', [activity.title]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok) await ref.read(activityServiceProvider).remove(activity.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = _can(ref, PermissionAction.add);
    final canEdit = _can(ref, PermissionAction.edit);
    final canDelete = _can(ref, PermissionAction.delete);
    final activities = ref.watch(activitiesProvider);
    return activities.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة النشاطات'),
        onRetry: () => ref.invalidate(activitiesProvider),
      ),
      data: (items) => ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          if (canAdd) ...[
            ClayButton(
              label: tr('إضافة نشاط'),
              icon: ClayIcons.add,
              expand: true,
              onPressed: () => _edit(context),
            ),
            const SizedBox(height: ClaySpacing.md),
          ],
          if (items.isEmpty)
            SizedBox(
              height: 260,
              child: ClayEmptyView(
                title: tr('لا نشاطات بعد'),
                message: tr('ما تضيفه هنا يظهر للأولياء والزوار'),
              ),
            ),
          for (final activity in items)
            ActivityCard(
              title: activity.title,
              body: activity.body,
              date: activity.eventDate,
              image: activity.image == null
                  ? null
                  : encodedImage(activity.image!),
              actions: [
                if (canEdit)
                  ClayButton(
                    label: tr('تعديل'),
                    kind: ClayButtonKind.secondary,
                    onPressed: () => _edit(context, activity),
                  ),
                if (canDelete)
                  ClayButton(
                    label: tr('حذف'),
                    kind: ClayButtonKind.secondary,
                    onPressed: () => _delete(context, ref, activity),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ActivityDialog extends ConsumerStatefulWidget {
  const _ActivityDialog({this.activity});

  final ActivityRow? activity;

  @override
  ConsumerState<_ActivityDialog> createState() => _ActivityDialogState();
}

class _ActivityDialogState extends ConsumerState<_ActivityDialog> {
  late final _title = TextEditingController(text: widget.activity?.title);
  late final _body = TextEditingController(text: widget.activity?.body);
  late String? _date = widget.activity?.eventDate;
  late String? _image = widget.activity?.image;
  bool _busy = false;
  String? _titleError;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await ref
          .read(fileSourceProvider)
          .pick(context, extensions: const ['jpg', 'jpeg', 'png', 'webp']);
      if (file == null) return;
      final image = await ActivityService.encodeImage(file.bytes);
      if (mounted) setState(() => _image = image);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.errors.values.join(tr('، ')));
    } on FileSystemException {
      if (mounted) setState(() => _error = tr('تعذّرت قراءة الملف'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showClayDatePicker(
      context,
      title: tr('تاريخ النشاط'),
      initial: _date == null ? null : DateTime.tryParse(_date!),
    );
    if (picked != null && mounted) setState(() => _date = DateKey.of(picked));
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _titleError = null;
      _error = null;
    });
    try {
      await ref
          .read(activityServiceProvider)
          .save(
            id: widget.activity?.id,
            title: _title.text,
            body: _body.text,
            eventDate: _date,
            image: _image,
          );
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() => _titleError = e.errors[ActivityService.fieldTitle]);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClayDialog(
      title: widget.activity == null ? tr('نشاط جديد') : tr('تعديل النشاط'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayTextField(
            controller: _title,
            label: tr('العنوان'),
            error: _titleError,
            maxLength: 120,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _body,
            label: tr('الوصف (اختياري)'),
            maxLines: 4,
            maxLength: 600,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: _date == null
                ? tr('اختيار التاريخ (اختياري)')
                : tr('التاريخ: {0}', [_date]),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : _pickDate,
          ),
          if (_date != null)
            TextButton(
              onPressed: _busy ? null : () => setState(() => _date = null),
              child: Text(tr('بلا تاريخ')),
            ),
          const SizedBox(height: ClaySpacing.sm),
          if (_image != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(ClayRadius.md),
              child: Image(
                image: encodedImage(_image!) ?? MemoryImage(Uint8List(0)),
                height: 140,
                fit: BoxFit.cover,
                semanticLabel: tr('صورة النشاط'),
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            TextButton(
              onPressed: _busy ? null : () => setState(() => _image = null),
              child: Text(tr('إزالة الصورة')),
            ),
          ],
          ClayButton(
            label: _image == null
                ? tr('إضافة صورة (اختياري)')
                : tr('تغيير الصورة'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : _pickImage,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(_error!, style: TextStyle(color: p.status.danger)),
            ),
        ],
      ),
      actions: [
        ClayButton(label: tr('حفظ'), loading: _busy, onPressed: _save),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
