import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'class_payouts_screens.dart';
import 'staff_card_action.dart';
import 'staff_debts_card.dart';
import 'teacher_balance_card.dart';

/// يعرض بيانات دخول حساب أُنشئ أو أُعيد توليده. كلمة السر تظهر هنا مرة
/// واحدة فقط، وتُرسل لصاحبها برسالة قصيرة.
Future<void> showCredentialsDialog(
  BuildContext context, {
  required ProvisionedAccount account,
  required String ownerName,
  required String phone,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => HelpHidden(
      child: _CredentialsDialog(
        account: account,
        ownerName: ownerName,
        phone: phone,
      ),
    ),
  );
}

class _CredentialsDialog extends StatelessWidget {
  const _CredentialsDialog({
    required this.account,
    required this.ownerName,
    required this.phone,
  });

  final ProvisionedAccount account;
  final String ownerName;
  final String phone;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: text.bodySmall),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableText(value, style: text.titleMedium),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('نسخ {0}', [label]),
            icon: const ClayIcon(Icons.copy_outlined),
            onPressed: () => Clipboard.setData(ClipboardData(text: value)),
          ),
        ],
      ),
    );

    return ClayDialog(
      title: tr('بيانات دخول {0}', [ownerName]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row(
            LoginCredentials.isNameEmail(account.email)
                ? tr('اسم الدخول')
                : tr('رقم الدخول'),
            LoginCredentials.displayLogin(account.email, name: account.name),
          ),
          if (account.password.isNotEmpty)
            row(tr('كلمة السر'), account.password),
          Text(
            account.pending
                ? tr(
                    'لا إنترنت الآن: حُفظ كل شيء على هذا الجهاز، ويُنشأ الحساب على الخادم وتُرسل الرسالة إلى {0} وحدها عند عودة الاتصال. احفظ كلمة السر الآن فلن تظهر ثانية.',
                    [phone],
                  )
                : account.smsQueued
                ? tr(
                    'وُضعت رسالة بهذه البيانات في طابور الإرسال إلى {0}. احفظ كلمة السر الآن فلن تظهر ثانية.',
                    [phone],
                  )
                : tr('الحساب موجود من قبل ولم تُنشأ كلمة سر جديدة.'),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
        ],
      ),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: tr('تم'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

/// قائمة الأساتذة.
class TeachersScreen extends ConsumerWidget {
  const TeachersScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final created = await showDialog<TeacherCreated>(
      context: context,
      builder: (_) => const TeacherFormDialog(),
    );
    if (created == null || !context.mounted) return;
    await showCredentialsDialog(
      context,
      account: created.account,
      ownerName: created.teacher.name,
      phone: created.teacher.phone,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.teachers, PermissionAction.add);
    return ClayListPage<TeacherItem>(
      title: tr('الأساتذة'),
      data: ref.watch(teachersProvider),
      emptyTitle: tr('لا يوجد أساتذة بعد'),
      emptyMessage: tr('أضف الأساتذة لتُنشأ حساباتهم ورموزهم وتصلهم بياناتهم'),
      searchHint: tr('ابحث بالاسم أو الهاتف أو المادة'),
      matches: (item, query) =>
          item.name.contains(query) ||
          item.teacher.phone.contains(query) ||
          item.subjectNames.any((s) => s.contains(query)),
      onRetry: () => ref.invalidate(teachersProvider),
      actions: [
        IconButton(
          tooltip: tr('تحديد للطباعة والرسائل'),
          icon: const ClayIcon(Icons.checklist_outlined),
          onPressed: () => context.push('/bulk/teachers'),
        ),
      ],
      addLabel: tr('إضافة أستاذ'),
      onAdd: canAdd ? () => _add(context, ref) : null,
      itemExtent: 76,
      itemBuilder: (context, item) => ClayListTile(
        leading: ClayAvatar(
          name: item.name,
          image: localPhoto(item.teacher.photoLocalPath),
        ),
        title: item.name,
        subtitle: item.subjectNames.isEmpty
            ? item.teacher.phone
            : '${item.subjectNames.join(tr('، '))} · ${item.teacher.phone}',
        onTap: () => context.push('/teachers/${item.id}'),
        trailing: const [ClayIcon(Icons.chevron_left_outlined)],
      ),
    );
  }
}

/// نموذج إضافة أستاذ أو تعديله. عند الحفظ يُغلق ويعيد [TeacherCreated] في
/// الإضافة (ليُعرض حسابه)، ولا شيء في التعديل.
class TeacherFormDialog extends ConsumerStatefulWidget {
  const TeacherFormDialog({this.initial, this.initialSubjectIds, super.key});

  final TeacherRow? initial;
  final Set<String>? initialSubjectIds;

  @override
  ConsumerState<TeacherFormDialog> createState() => _TeacherFormDialogState();
}

class _TeacherFormDialogState extends ConsumerState<TeacherFormDialog> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _phone = TextEditingController(text: widget.initial?.phone ?? '');
  late final Set<String> _subjects = {...?widget.initialSubjectIds};

  /// نص البحث في المواد؛ المختارة منها تبقى ظاهرة دائماً.
  String _subjectQuery = '';
  Uint8List? _photo;
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    // ما يأخذه الأستاذ عن كل تلميذ يُعيَّن لكل فوج عند إنشائه، فلا يُسأل عنه هنا (القيمة الافتراضية
    // القديمة في ملفه تبقى كما هي، تقترحها شاشة إنشاء الفوج).
    final rate = widget.initial?.ratePerStudent ?? 0;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(teacherServiceProvider);
    try {
      final initial = widget.initial;
      if (initial == null) {
        final created = await service.add(
          name: _name.text,
          phone: _phone.text,
          subjectIds: _subjects,
          ratePerStudent: rate,
        );
        await _attachPhoto(created.teacher.id);
        if (mounted) Navigator.of(context).pop(created);
      } else {
        await service.update(
          initial.id,
          name: _name.text,
          phone: _phone.text,
          subjectIds: _subjects,
          ratePerStudent: rate,
        );
        await _attachPhoto(initial.id);
        if (mounted) Navigator.of(context).pop();
      }
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _errors = {'form': e.message});
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// يحفظ الصورة الملتقطة بعد حفظ الأستاذ. فشلها لا يُلغي الحفظ: تُعرض رسالة
  /// ويُعاد التقاطها من «تعديل البيانات».
  Future<void> _attachPhoto(String teacherId) async {
    final bytes = _photo;
    if (bytes == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref
          .read(photoServiceProvider)
          .attach(PhotoOwner.teacher, teacherId, bytes);
    } on FormatException catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            tr('حُفظ الأستاذ لكن تعذّر حفظ الصورة: {0}', [e.message]),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(subjectsProvider).value ?? const <SubjectItem>[];
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return ClayDialog(
      title: widget.initial == null ? tr('إضافة أستاذ') : tr('تعديل الأستاذ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ClayPhotoField(
              name: _name.text,
              current: localPhoto(widget.initial?.photoLocalPath),
              pending: _photo,
              enabled: !_saving,
              onChanged: (bytes) => setState(() => _photo = bytes),
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _name,
            label: tr('الاسم الكامل'),
            autofocus: true,
            error: _errors[TeacherService.fieldName],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _phone,
            label: tr('الهاتف'),
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            helper: widget.initial == null
                ? tr('يُبنى منه بريد الدخول وتصله عليه كلمة السر')
                : tr('بريد الدخول لا يتغير بتغيير الهاتف'),
            error: _errors[TeacherService.fieldPhone],
          ),
          const SizedBox(height: ClaySpacing.md),
          Text(tr('المواد التي يدرّسها'), style: text.labelMedium),
          const SizedBox(height: ClaySpacing.xs),
          if (subjects.isEmpty)
            Text(
              tr('لا توجد مواد بعد؛ أضفها من «المزيد ← المواد».'),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            )
          else ...[
            ClayTextField(
              hint: tr('ابحث عن مادة'),
              prefixIcon: ClayIcons.search,
              onChanged: (value) => setState(() => _subjectQuery = value),
            ),
            const SizedBox(height: ClaySpacing.sm),
            Builder(
              builder: (context) {
                String labelOf(SubjectItem subject) => subject.levelName == null
                    ? subject.name
                    : '${subject.name} (${subject.levelName})';
                final shown = [
                  for (final subject in subjects)
                    if (_subjects.contains(subject.id) ||
                        SearchText.matches(_subjectQuery, [labelOf(subject)]))
                      subject,
                ];
                if (shown.isEmpty) {
                  return Text(
                    tr('لا مادة بهذا الاسم'),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  );
                }
                return Wrap(
                  spacing: ClaySpacing.sm,
                  children: [
                    for (final subject in shown)
                      ClayChip(
                        label: labelOf(subject),
                        selected: _subjects.contains(subject.id),
                        onTap: () => setState(() {
                          if (!_subjects.add(subject.id)) {
                            _subjects.remove(subject.id);
                          }
                        }),
                      ),
                  ],
                );
              },
            ),
          ],
          if (_errors['form'] != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.md),
              child: Text(
                _errors['form']!,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
            ),
        ],
      ),
      actions: [
        ClayButton(
          label: tr('حفظ'),
          ownerOnly: true,
          loading: _saving,
          onPressed: _submit,
        ),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// ملف الأستاذ: بياناته، مواده، رمز QR، وإجراءات التعديل وإعادة كلمة السر
/// والحذف.
class TeacherProfileScreen extends ConsumerWidget {
  const TeacherProfileScreen({required this.teacherId, super.key});

  final String teacherId;

  Future<void> _edit(BuildContext context, WidgetRef ref, TeacherRow t) async {
    final ids = await ref.read(teacherServiceProvider).subjectIdsOf(t.id);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => TeacherFormDialog(initial: t, initialSubjectIds: ids),
    );
  }

  Future<void> _reset(BuildContext context, WidgetRef ref, TeacherRow t) async {
    final ok = await showClayConfirm(
      context,
      title: tr('إعادة كلمة السر'),
      message: tr(
        'ستُولَّد كلمة سر جديدة وتُرسل لـ {0}، ولن تعمل كلمة السر القديمة.',
        [t.name],
      ),
      confirmLabel: tr('إعادة التوليد'),
    );
    if (!ok || !context.mounted) return;
    try {
      final account = await ref
          .read(teacherServiceProvider)
          .resetPassword(t.id);
      if (!context.mounted) return;
      await showCredentialsDialog(
        context,
        account: account,
        ownerName: t.name,
        phone: t.phone,
      );
    } on Object catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    TeacherRow t,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الأستاذ'),
      message: tr(
        'سيُعطَّل حساب {0} ويختفي من القوائم، وتبقى سجلاته المالية وحضوره.',
        [t.name],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(teacherServiceProvider).remove(t.id);
      if (context.mounted) context.pop();
    } on ValidationException catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }

  void _showError(BuildContext context, Object error) {
    showClayDialog<void>(
      context,
      title: tr('تعذّرت العملية'),
      message: error.toString(),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: tr('حسناً'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.teachers, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.teachers,
      PermissionAction.delete,
    );
    final items = ref.watch(teachersProvider);
    return Scaffold(
      appBar: ClayAppBar(title: tr('ملف الأستاذ'), showBack: true),
      body: items.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة بيانات الأستاذ'),
          onRetry: () => ref.invalidate(teachersProvider),
        ),
        data: (list) {
          final matches = list.where((i) => i.id == teacherId);
          if (matches.isEmpty) {
            return ClayEmptyView(title: tr('هذا الأستاذ غير موجود'));
          }
          final item = matches.first;
          final t = item.teacher;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                children: [
                  ClayCard(
                    child: Column(
                      children: [
                        ClayAvatar(
                          name: t.name,
                          image: localPhoto(t.photoLocalPath),
                          size: 72,
                        ),
                        const SizedBox(height: ClaySpacing.md),
                        Text(t.name, style: text.headlineSmall),
                        const SizedBox(height: ClaySpacing.xs),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(t.phone, style: text.bodyMedium),
                        ),
                        const SizedBox(height: ClaySpacing.md),
                        Wrap(
                          spacing: ClaySpacing.sm,
                          runSpacing: ClaySpacing.xs,
                          alignment: WrapAlignment.center,
                          children: [
                            for (final subject in item.subjectNames)
                              ClayChip(label: subject),
                            if (item.subjectNames.isEmpty)
                              Text(
                                tr('لم تُحدَّد مواد'),
                                style: text.bodySmall!.copyWith(
                                  color: p.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: ClaySpacing.lg),
                  ClayCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _InfoRow(
                          label: LoginCredentials.isNameEmail(t.email)
                              ? tr('اسم الدخول')
                              : tr('رقم الدخول'),
                          value: LoginCredentials.displayLogin(
                            t.email,
                            name: t.name,
                          ),
                          ltr: !LoginCredentials.isNameEmail(t.email),
                        ),
                        // نصيبه عن كل تلميذ يُعيَّن لكل فوج عند إنشائه (يظهر في تفاصيل الفوج).
                      ],
                    ),
                  ),
                  const SizedBox(height: ClaySpacing.lg),
                  TeacherBalanceCard(teacherId: t.id),
                  TeacherPayRulesCard(teacherId: t.id),
                  StaffDebtsCard(
                    kind: StaffKind.teacher,
                    staffId: t.id,
                    staffName: t.name,
                  ),
                  const SizedBox(height: ClaySpacing.lg),
                  ClayCard(
                    child: Column(
                      children: [
                        Text(tr('رمز حضور الأستاذ'), style: text.titleMedium),
                        const SizedBox(height: ClaySpacing.md),
                        ClayQrCode(
                          data: t.qrCode,
                          semanticLabel: tr('رمز QR للأستاذ {0}', [t.name]),
                        ),
                        const SizedBox(height: ClaySpacing.sm),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: SelectableText(
                            t.qrCode,
                            style: text.bodySmall,
                          ),
                        ),
                        const SizedBox(height: ClaySpacing.md),
                        ClayButton(
                          label: tr('طباعة بطاقة الأستاذ'),
                          icon: ClayIcons.print,
                          kind: ClayButtonKind.secondary,
                          expand: true,
                          onPressed: () => showStaffCard(
                            context,
                            ref,
                            id: t.id,
                            name: t.name,
                            role: item.subjectNames.isEmpty
                                ? 'أستاذ'
                                : 'أستاذ · ${item.subjectNames.join('، ')}',
                            qrCode: t.qrCode,
                            phone: t.phone,
                            photoLocalPath: t.photoLocalPath,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: ClaySpacing.xl),
                  if (canEdit) ...[
                    ClayButton(
                      label: tr('تعديل البيانات'),
                      icon: ClayIcons.edit,
                      expand: true,
                      onPressed: () => _edit(context, ref, t),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('إعادة توليد كلمة السر'),
                      icon: ClayIcons.sms,
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: () => _reset(context, ref, t),
                    ),
                  ],
                  if (canDelete) ...[
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('حذف الأستاذ'),
                      icon: ClayIcons.delete,
                      kind: ClayButtonKind.danger,
                      expand: true,
                      onPressed: () => _delete(context, ref, t),
                    ),
                  ],
                  const SizedBox(height: ClaySpacing.xl),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.ltr = false});

  final String label;
  final String value;
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Row(
        children: [
          Text(label, style: text.bodyMedium!.copyWith(color: p.textMuted)),
          const SizedBox(width: ClaySpacing.md),
          Expanded(
            child: Directionality(
              textDirection: ltr
                  ? TextDirection.ltr
                  : Directionality.of(context),
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: text.titleSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
