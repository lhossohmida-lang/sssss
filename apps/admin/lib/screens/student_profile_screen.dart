import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'payment_receipt.dart';
import 'registration_screen.dart'
    show ChoiceDraft, FreeModeField, SubjectChoiceCard;
import 'sms_auto_sender.dart' show ParentSmsToggle;
import 'student_card_action.dart';
import 'teachers_screens.dart' show showCredentialsDialog;

/// ملف التلميذ: بياناته ووليّه، مجموعاته بحضوره ومستحقاته، قوائم انتظاره،
/// رمز QR، وإجراءات التعديل وإضافة مادة والمغادرة والحذف.
class StudentProfileScreen extends ConsumerWidget {
  const StudentProfileScreen({required this.studentId, super.key});

  final String studentId;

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

  Future<void> _leaveGroup(
    BuildContext context,
    WidgetRef ref,
    EnrolmentInfo info,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('مغادرة الفوج'),
      message: tr(
        'سيغادر التلميذ فوج {0} رقم {1}. تبقى دوراته السابقة ومستحقاتها، ولا تُحسب عليه الدورات القادمة.',
        [info.subjectName, info.groupNumber],
      ),
      confirmLabel: tr('مغادرة'),
      danger: true,
    );
    if (ok) {
      await ref
          .read(studentServiceProvider)
          .leaveGroup(studentId, info.groupId);
    }
  }

  Future<void> _resetParentPassword(
    BuildContext context,
    WidgetRef ref,
    StudentProfile profile,
  ) async {
    final parent = profile.parent;
    if (parent == null) return;
    final ok = await showClayConfirm(
      context,
      title: tr('إعادة كلمة سر الوليّ'),
      message: tr(
        'ستُولَّد كلمة سر جديدة وتُرسل إلى {0}، ولن تعمل كلمة السر القديمة.',
        [parent.phone],
      ),
      confirmLabel: tr('إعادة التوليد'),
    );
    if (!ok || !context.mounted) return;
    try {
      final accounts = ref.read(accountServiceProvider);
      final account = await accounts.findByEmail(parent.email);
      if (account == null) {
        throw ValidationException.field('account', tr('لا حساب لهذا الوليّ'));
      }
      final result = await accounts.resetPassword(account.id);
      if (!context.mounted) return;
      await showCredentialsDialog(
        context,
        account: result,
        ownerName: parent.name.isEmpty ? tr('الوليّ') : parent.name,
        phone: parent.phone,
      );
    } on Object catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    StudentProfile profile,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف التلميذ'),
      message: tr(
        'سيختفي {0} من القوائم ويغادر أفواجه، وتبقى مدفوعاته وحضوره في السجلات.',
        [profile.fullName],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await ref.read(studentServiceProvider).remove(studentId);
    if (context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.students, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.students,
      PermissionAction.delete,
    );
    // المبالغ والمستحقات لمن يملك عرض «المدفوعات» فقط (2.25).
    final canSeeMoney = ref.can(
      PermissionModule.payments,
      PermissionAction.view,
    );
    final canReceive = ref.can(
      PermissionModule.receiveMoney,
      PermissionAction.use,
    );
    final state = ref.watch(studentProfileProvider(studentId));

    Widget card(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: text.titleMedium),
            ),
            const SizedBox(height: ClaySpacing.md),
            ...children,
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: ClayAppBar(title: tr('ملف التلميذ'), showBack: true),
      body: state.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة ملف التلميذ'),
          onRetry: () => ref.invalidate(studentProfileProvider(studentId)),
        ),
        data: (profile) {
          if (profile == null) {
            return ClayEmptyView(title: tr('هذا التلميذ غير موجود'));
          }
          final s = profile.student;
          final parent = profile.parent;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
                    child: ClayCard(
                      child: Column(
                        children: [
                          ClayAvatar(
                            name: profile.fullName,
                            image: localPhoto(s.photoLocalPath),
                            size: 72,
                          ),
                          const SizedBox(height: ClaySpacing.md),
                          Text(profile.fullName, style: text.headlineSmall),
                          if (profile.levelName != null)
                            Text(profile.levelName!, style: text.bodyMedium),
                          if (canSeeMoney) ...[
                            const SizedBox(height: ClaySpacing.md),
                            ClayBadge(
                              label: profile.totalRemaining == 0
                                  ? tr('لا مستحقات')
                                  : tr('عليه {0}', [
                                      Money.format(profile.totalRemaining),
                                    ]),
                              tone: profile.totalRemaining == 0
                                  ? ClayTone.success
                                  : ClayTone.warning,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  card(tr('الوليّ'), [
                    // سُجِّل بلا وليّ ولا هاتف: لا حساب له، يدخل ببطاقته.
                    if (parent == null && s.parentPhone.isEmpty)
                      Text(
                        tr(
                          'بلا وليّ ولا حساب: لا تصله رسائل، ويدخل ببطاقته (رمز QR أسفله).',
                        ),
                        style: text.bodyMedium!.copyWith(color: p.textMuted),
                      )
                    else ...[
                      _InfoRow(
                        label: tr('الاسم'),
                        value: parent == null || parent.name.isEmpty
                            ? tr('غير مسجَّل')
                            : parent.name,
                      ),
                      _InfoRow(
                        label: tr('الهاتف'),
                        value: s.parentPhone,
                        ltr: true,
                      ),
                      ParentSmsToggle(phone: s.parentPhone),
                    ],
                    if (parent != null)
                      _InfoRow(
                        label: LoginCredentials.isNameEmail(parent.email)
                            ? tr('اسم الدخول')
                            : tr('رقم الدخول'),
                        value: LoginCredentials.displayLogin(
                          parent.email,
                          name: '${s.firstName} ${s.lastName}',
                        ),
                        ltr: !LoginCredentials.isNameEmail(parent.email),
                      ),
                  ]),
                  card(tr('أفواج الدعم'), [
                    if (profile.enrolments.isEmpty)
                      Text(
                        tr('غير منتسب إلى أي فوج'),
                        style: text.bodyMedium!.copyWith(color: p.textMuted),
                      ),
                    for (final info in profile.enrolments)
                      _EnrolmentTile(
                        info: info,
                        showMoney: canSeeMoney,
                        onLeave: canEdit
                            ? () => _leaveGroup(context, ref, info)
                            : null,
                        onTerms: canEdit
                            ? () => showClayDialog<void>(
                                context,
                                title: tr('يدفع أم يدرس مجاناً؟'),
                                content: EnrolmentTermsForm(info: info),
                              )
                            : null,
                      ),
                  ]),
                  if (profile.waiting.isNotEmpty)
                    card(tr('قوائم الانتظار'), [
                      for (final w in profile.waiting)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                w.levelName == null
                                    ? w.subjectName
                                    : '${w.subjectName} (${w.levelName})',
                                style: text.bodyLarge,
                              ),
                            ),
                            if (canEdit)
                              IconButton(
                                tooltip: tr('إزالة من انتظار {0}', [
                                  w.subjectName,
                                ]),
                                icon: const ClayIcon(ClayIcons.close),
                                onPressed: () => ref
                                    .read(studentServiceProvider)
                                    .leaveWaiting(w.entryId),
                              ),
                          ],
                        ),
                    ]),
                  if (canSeeMoney)
                    card(tr('المستحقات'), [
                      _InfoRow(
                        label: tr('الدورات'),
                        value: Money.format(profile.cyclesRemaining),
                      ),
                      _InfoRow(
                        label: tr('حقوق التسجيل'),
                        value: Money.format(profile.registrationFeeRemaining),
                      ),
                      if (s.usesTransport)
                        _InfoRow(
                          label: tr('نقل هذا الشهر'),
                          value: Money.format(profile.transportRemaining),
                        ),
                      const Divider(),
                      _InfoRow(
                        label: tr('المجموع'),
                        value: Money.format(profile.totalRemaining),
                      ),
                    ]),
                  card(tr('رمز الدخول'), [
                    Center(
                      child: ClayQrCode(
                        data: s.qrCode,
                        semanticLabel: tr('رمز QR للتلميذ {0}', [
                          profile.fullName,
                        ]),
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    Center(
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: SelectableText(s.qrCode, style: text.bodySmall),
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('بطاقة التلميذ PDF'),
                      icon: ClayIcons.print,
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: () => showStudentCard(context, ref, profile),
                    ),
                  ]),
                  if (canReceive && canSeeMoney) ...[
                    ClayButton(
                      label: tr('تسجيل دفعة'),
                      icon: ClayIcons.payments,
                      expand: true,
                      onPressed: () =>
                          context.push('/payments/new?student=$studentId'),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                  ],
                  if (canEdit) ...[
                    ClayButton(
                      label: tr('تعديل البيانات'),
                      icon: ClayIcons.edit,
                      expand: true,
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => StudentEditDialog(student: s),
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('إضافة مادة'),
                      icon: ClayIcons.add,
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => AddSubjectDialog(student: s),
                      ),
                    ),
                    if (parent == null && s.parentAccountId == null) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('إضافة وليّ وحساب'),
                        icon: ClayIcons.add,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => AddGuardianDialog(student: s),
                        ),
                      ),
                    ],
                    if (parent != null) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('إعادة كلمة سر الوليّ'),
                        icon: ClayIcons.sms,
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: () =>
                            _resetParentPassword(context, ref, profile),
                      ),
                    ],
                  ],
                  if (canDelete) ...[
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('حذف التلميذ'),
                      icon: ClayIcons.delete,
                      kind: ClayButtonKind.danger,
                      expand: true,
                      onPressed: () => _delete(context, ref, profile),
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

class _EnrolmentTile extends StatelessWidget {
  const _EnrolmentTile({
    required this.info,
    required this.onLeave,
    required this.showMoney,
    this.onTerms,
  });

  final EnrolmentInfo info;
  final VoidCallback? onLeave;

  /// تغيير «يدفع / مجاني» لهذا الانتساب.
  final VoidCallback? onTerms;

  /// هل تُعرض الأسعار والباقي؟ (لمن يملك عرض المدفوعات).
  final bool showMoney;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayContainer.flat(
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('{0} · الفوج {1}', [info.subjectName, info.groupNumber]),
                    style: text.titleSmall,
                  ),
                ),
                if (onTerms != null)
                  IconButton(
                    tooltip: tr('يدفع أم مجاني في {0}', [info.subjectName]),
                    icon: const ClayIcon(ClayIcons.edit),
                    onPressed: onTerms,
                  ),
                if (onLeave != null)
                  IconButton(
                    tooltip: tr('مغادرة فوج {0}', [info.subjectName]),
                    icon: const ClayIcon(ClayIcons.logout),
                    onPressed: onLeave,
                  ),
              ],
            ),
            Text(
              showMoney
                  ? tr('{0} · {1} للدورة', [
                      info.teacherName,
                      Money.format(info.netPrice),
                    ])
                  : info.teacherName,
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: ClaySpacing.sm),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.xs,
              children: [
                ClayBadge(
                  label: tr('حاضر {0}', [info.present]),
                  tone: ClayTone.success,
                ),
                ClayBadge(
                  label: tr('غائب {0}', [info.absent]),
                  tone: ClayTone.danger,
                ),
                ClayBadge(
                  label: tr('برخصة {0}', [info.excused]),
                  tone: ClayTone.excused,
                ),
                if (info.enrolment.discountType == DiscountType.exempt.code)
                  ClayBadge(
                    label: EnrolmentTermsForm.freeLabel(info.enrolment),
                    tone: ClayTone.info,
                  ),
                if (showMoney && info.remaining > 0)
                  ClayBadge(
                    label: tr('الباقي {0}', [Money.format(info.remaining)]),
                    tone: ClayTone.warning,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// تعديل بيانات التلميذ وصورته ونقله.
class StudentEditDialog extends ConsumerStatefulWidget {
  const StudentEditDialog({required this.student, super.key});

  final StudentRow student;

  @override
  ConsumerState<StudentEditDialog> createState() => _StudentEditDialogState();
}

class _StudentEditDialogState extends ConsumerState<StudentEditDialog> {
  late final _first = TextEditingController(text: widget.student.firstName);
  late final _last = TextEditingController(text: widget.student.lastName);
  late final _transportPrice = TextEditingController(
    text: widget.student.usesTransport
        ? '${widget.student.transportPrice}'
        : '',
  );
  late String? _levelId = widget.student.levelId;
  late bool _transport = widget.student.usesTransport;
  late String? _lineId = widget.student.transportLineId;
  Uint8List? _photo;
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _transportPrice.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref
          .read(studentServiceProvider)
          .update(
            widget.student.id,
            firstName: _first.text,
            lastName: _last.text,
            levelId: _levelId,
            usesTransport: _transport,
            transportPrice: Num.tryParse(_transportPrice.text) ?? 0,
            transportLineId: _lineId,
          );
      final photo = _photo;
      if (photo != null) {
        try {
          await ref
              .read(photoServiceProvider)
              .attach(PhotoOwner.student, widget.student.id, photo);
        } on FormatException catch (e) {
          messenger?.showSnackBar(
            SnackBar(content: Text(tr('تعذّر حفظ الصورة: {0}', [e.message]))),
          );
        }
      }
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    final lines =
        ref.watch(transportLinesProvider).value ?? const <TransportLineRow>[];
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: ClaySpacing.md);
    return ClayDialog(
      title: tr('تعديل بيانات التلميذ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayPhotoField(
            name: '${_first.text} ${_last.text}',
            current: localPhoto(widget.student.photoLocalPath),
            pending: _photo,
            enabled: !_saving,
            onChanged: (bytes) => setState(() => _photo = bytes),
          ),
          gap,
          ClayTextField(
            controller: _first,
            label: tr('الاسم'),
            error: _errors[StudentService.fieldFirstName],
          ),
          gap,
          ClayTextField(
            controller: _last,
            label: tr('اللقب'),
            error: _errors[StudentService.fieldLastName],
          ),
          gap,
          ClayDropdown<String?>(
            label: tr('المستوى'),
            value: _levelId,
            options: [
              ClayOption(value: null, label: tr('غير محدد')),
              for (final level in levels)
                ClayOption(value: level.id, label: level.name),
            ],
            onChanged: (value) => setState(() => _levelId = value),
          ),
          gap,
          Row(
            children: [
              Expanded(
                child: Text(tr('يستعمل نقل المدرسة'), style: text.bodyLarge),
              ),
              ClayToggle(
                value: _transport,
                semanticLabel: tr('يستعمل نقل المدرسة'),
                onChanged: (value) => setState(() => _transport = value),
              ),
            ],
          ),
          if (_transport) ...[
            gap,
            ClayTextField(
              controller: _transportPrice,
              label: tr('سعر النقل الشهري ({0})', [Money.currency]),
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              error: _errors[StudentService.fieldTransport],
            ),
            if (lines.isNotEmpty) ...[
              gap,
              ClayDropdown<String?>(
                label: tr('خط النقل'),
                value: _lineId,
                options: [
                  ClayOption(value: null, label: tr('غير محدد')),
                  for (final line in lines)
                    ClayOption(value: line.id, label: line.name),
                ],
                onChanged: (value) => setState(() => _lineId = value),
              ),
            ],
          ],
        ],
      ),
      actions: [
        ClayButton(label: tr('حفظ'), loading: _saving, onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// وليّ لتلميذ سُجِّل بلاه: اسمه وهاتفه، فيُنشأ للتلميذ حساب باسمه وتصل بياناته برسالة.
class AddGuardianDialog extends ConsumerStatefulWidget {
  const AddGuardianDialog({required this.student, super.key});

  final StudentRow student;

  @override
  ConsumerState<AddGuardianDialog> createState() => _AddGuardianDialogState();
}

class _AddGuardianDialogState extends ConsumerState<AddGuardianDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  Map<String, String> _errors = const {};
  String? _formError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
      _formError = null;
    });
    try {
      final account = await ref
          .read(registrationServiceProvider)
          .addGuardian(
            widget.student.id,
            parentName: _name.text,
            parentPhone: _phone.text,
          );
      if (!mounted) return;
      // أُنشئ الحساب: يتوقف مؤشر الحفظ، وتُعرض بياناته فوق هذه النافذة ثم تُغلق.
      setState(() => _saving = false);
      await showCredentialsDialog(
        context,
        account: account,
        ownerName: account.name,
        phone: PhoneNumbers.normalize(_phone.text),
      );
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final student = widget.student;
    return ClayDialog(
      title: tr('إضافة وليّ وحساب'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('يُنشأ لـ{0} حساب باسمه، وتصل بيانات دخوله إلى هاتف الوليّ.', [
              '${student.firstName} ${student.lastName}',
            ]),
            style: text.bodyMedium,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _name,
            label: tr('اسم الوليّ'),
            error: _errors[RegistrationService.fieldParentName],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _phone,
            label: tr('هاتف الوليّ'),
            hint: '0550123456',
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            error: _errors[RegistrationService.fieldPhone],
          ),
          if (_formError != null) ...[
            const SizedBox(height: ClaySpacing.sm),
            Text(
              _formError!,
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          ],
        ],
      ),
      actions: [
        ClayButton(
          label: tr('إنشاء الحساب'),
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

/// إضافة مادة لتلميذ مسجَّل: مجموعة بسعر وتخفيض، أو قائمة الانتظار.
class AddSubjectDialog extends ConsumerStatefulWidget {
  const AddSubjectDialog({required this.student, super.key});

  final StudentRow student;

  @override
  ConsumerState<AddSubjectDialog> createState() => _AddSubjectDialogState();
}

class _AddSubjectDialogState extends ConsumerState<AddSubjectDialog> {
  final _draft = ChoiceDraft();
  Map<String, String> _errors = const {};
  String? _formError;
  bool _saving = false;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final subjectId = _draft.subjectId;
    if (subjectId == null) {
      setState(() => _formError = tr('اختر المادة'));
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
      _formError = null;
    });
    final service = ref.read(enrolmentServiceProvider);
    try {
      final groupId = _draft.groupId;
      if (groupId == null) {
        await service.addToWaiting(
          studentId: widget.student.id,
          subjectId: subjectId,
          levelId: widget.student.levelId,
          preferredTeacherId: _draft.preferredTeacherId,
        );
      } else {
        // السعر سعر الفوج الذي عُيِّن عند إنشائه: تأخذه الخدمة منه.
        await service.enrol(
          studentId: widget.student.id,
          groupId: groupId,
          discountType: _draft.discountType,
          discountValue: Num.tryParse(_draft.discount.text) ?? 0,
          bearer: _draft.discountType == DiscountType.none
              ? DiscountBearer.school
              : _draft.bearer,
          customTeacherAmount: _draft.customTeacherAmount,
          firstSession: _draft.firstSession,
        );
        if (_draft.payNow > 0 && _draft.discountType != DiscountType.exempt) {
          final payment = await ref
              .read(paymentServiceProvider)
              .payAtEnrolment(
                studentId: widget.student.id,
                groupId: groupId,
                sessions: _draft.payNow,
              );
          if (payment != null && mounted) announcePayments(context, [payment]);
        }
      }
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        // أخطاء السعر والتخفيض عند حقليهما، وغيرها (المجموعة) أسفل النموذج.
        _errors = {
          for (final entry in e.errors.entries)
            RegistrationService.choiceField(0, entry.key): entry.value,
        };
        _formError = e.errors[EnrolmentService.fieldGroup];
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(subjectsProvider).value ?? const <SubjectItem>[];
    final levelId = widget.student.levelId;
    // مواد مستواه والمواد العامة (دون العامة التي لها مادة بالاسم نفسه في مستواه).
    final offered = SubjectItem.offeredFor(subjects, levelId);
    final p = context.palette;
    return ClayDialog(
      title: tr('إضافة مادة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SubjectChoiceCard(
            index: 0,
            draft: _draft,
            subjects: offered,
            errors: _errors,
            onChanged: () => setState(() {}),
            onRemove: null,
            // يُضاف نقل التلميذ الشهري (إن استعمله) إلى ما يدفعه.
            transportPrice: widget.student.usesTransport
                ? widget.student.transportPrice
                : 0,
          ),
          if (_formError != null)
            Text(
              _formError!,
              style: Theme.of(context).textTheme.bodySmall!
                  .copyWith(color: p.status.danger),
            ),
        ],
      ),
      actions: [
        ClayButton(label: tr('إضافة'), loading: _saving, onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// تغيير «يدفع / مجاني» لانتساب قائم: الأزرار نفسها التي في الانتساب.
class EnrolmentTermsForm extends ConsumerStatefulWidget {
  const EnrolmentTermsForm({required this.info, super.key});

  final EnrolmentInfo info;

  /// اسم نوع المجاني من صف الانتساب (نصيب الأستاذ يميّزه).
  static String freeLabel(GroupStudentRow e) {
    final amount = e.teacherAmount;
    if (amount == null) return tr('مجاني على الإدارة');
    if (amount == 0) return tr('مجاني لا يُحسب على أحد');
    if (amount < 0) return tr('مجاني على الأستاذ');
    return tr('مجاني');
  }

  @override
  ConsumerState<EnrolmentTermsForm> createState() => _EnrolmentTermsFormState();
}

class _EnrolmentTermsFormState extends ConsumerState<EnrolmentTermsForm> {
  late final ChoiceDraft _draft = _initial();
  bool _saving = false;
  String? _error;

  ChoiceDraft _initial() {
    final e = widget.info.enrolment;
    final draft = ChoiceDraft()
      ..groupId = e.groupId
      ..discountType = DiscountType.fromCode(e.discountType);
    draft.discount.text = e.discountValue == 0 ? '' : '${e.discountValue}';
    if (draft.discountType == DiscountType.exempt) {
      final amount = e.teacherAmount;
      if (amount == null) {
        draft.bearer = DiscountBearer.school;
      } else if (amount == 0) {
        draft.bearer = DiscountBearer.custom;
        draft.teacherAmount.text = '0';
      } else if (amount < 0) {
        draft.bearer = DiscountBearer.teacherFull;
      } else {
        draft.bearer = DiscountBearer.custom;
        draft.teacherAmount.text = '$amount';
      }
    }
    return draft;
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(enrolmentServiceProvider)
          .updateTerms(
            studentId: widget.info.enrolment.studentId,
            groupId: widget.info.enrolment.groupId,
            discountType: _draft.discountType,
            discountValue: Num.tryParse(_draft.discount.text) ?? 0,
            bearer: _draft.discountType == DiscountType.none
                ? DiscountBearer.school
                : _draft.bearer,
            customTeacherAmount: _draft.customTeacherAmount,
          );
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.errors.values.isEmpty
              ? tr('تعذّر الحفظ')
              : e.errors.values.first,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('{0} · الفوج {1}', [
            widget.info.subjectName,
            widget.info.groupNumber,
          ]),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: ClaySpacing.md),
        FreeModeField(draft: _draft, onChanged: () => setState(() {})),
        if (_error != null) ...[
          const SizedBox(height: ClaySpacing.sm),
          Text(
            _error!,
            style: Theme.of(context).textTheme.bodySmall!
                .copyWith(color: p.status.danger),
          ),
        ],
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(
          label: tr('حفظ'),
          loading: _saving,
          expand: true,
          onPressed: _save,
        ),
      ],
    );
  }
}
