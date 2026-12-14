import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'payment_receipt.dart';
import 'registration_screen.dart' show ChoiceDraft, FreeModeField;
import 'student_card_action.dart' show showStudentCardOf;
import 'student_picker.dart';

/// تلاميذ الفوج ووضع تسديد دورته الحالية (ويُعاد جلبه بعد كل إضافة أو دفعة).
final groupSetupRowsProvider = FutureProvider.autoDispose
    .family<List<GroupSetupRow>, String>(
      (ref, groupId) => ref.watch(groupSetupServiceProvider).students(groupId),
    );

/// عدد حصص الدورة الحالية التي سُجِّلت (المنعقدة).
final groupSetupHeldProvider = FutureProvider.autoDispose.family<int, String>(
  (ref, groupId) => ref.watch(groupSetupServiceProvider).heldSessions(groupId),
);

/// سعر دورة الفوج للتلميذ: ما عُيِّن عند إنشاء الفوج (لكل فوج سعره بحسب مادته وسنته).
final groupSetupPriceProvider = FutureProvider.autoDispose.family<int, String>(
  (ref, groupId) => ref.watch(groupSetupServiceProvider).priceOfGroup(groupId),
);

/// إضافة التلاميذ إلى الفوج من صفحته (R6): تلميذ جديد بأي نوع وأي طريقة دفع، أو تلاميذ مسجَّلون من قبل.
abstract final class GroupStudentActions {
  /// رسالة قصيرة أسفل الصفحة؛ الأحدث تحل محل السابقة.
  static void note(
    BuildContext context,
    String message, {
    SnackBarAction? action,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          duration: Duration(seconds: action == null ? 6 : 10),
        ),
      );
  }

  /// نافذة «تلميذ جديد»؛ وبعد كل تلميذ دفع شيئاً يظهر زر «طباعة الوصل» (R11).
  static Future<void> addNewStudent(
    BuildContext context,
    WidgetRef ref,
    String groupId,
  ) async {
    await showClayDialog<bool>(
      context,
      title: tr('تلميذ جديد في الفوج'),
      content: AddStudentForm(
        groupId: groupId,
        // من لا يملك «استلام المال» يُضيف التلميذ دون تسجيل دفعة.
        canPay: ref.can(PermissionModule.receiveMoney, PermissionAction.use),
        onAdded: (result) {
          ref.invalidate(groupSetupRowsProvider(groupId));
          if (!context.mounted) return;
          final payment = result.payment;
          if (payment == null) {
            // بلا وليّ: يدخل ببطاقته، فتُعرض طباعتها مع الرسالة.
            note(
              context,
              addedMessage(result),
              action: result.parentAccount == null
                  ? SnackBarAction(
                      label: tr('طباعة البطاقة'),
                      onPressed: () =>
                          showStudentCardOf(context, ref, result.student.id),
                    )
                  : null,
            );
          } else {
            announcePayments(context, [payment], message: addedMessage(result));
          }
        },
      ),
    );
  }

  static String addedMessage(GroupSetupResult result) {
    final name = '${result.student.firstName} ${result.student.lastName}';
    final parent = result.parentAccount;
    final account = parent == null
        ? tr('دون وليّ ولا حساب (يدخل ببطاقته)')
        : parent.created
        ? tr('وأُرسلت بيانات دخوله برسالة')
        : '';
    final payment = result.paidNow > 0
        ? tr('، وسُدِّد {0}', [Money.format(result.paidNow)])
        : '';
    final failure = result.paymentError == null
        ? ''
        : tr('. تعذّر تسجيل الدفعة: {0}', [result.paymentError]);
    return tr('أُضيف {0} {1}{2}{3}', [name, account, payment, failure]);
  }

  /// ينسب تلاميذ مسجَّلين من قبل إلى الفوج: يُختارون من قائمة المدرسة ببحث، فيُضافون بسعر
  /// الفوج الذي عُيِّن عند إنشائه (والملتحق في منتصف الدورة يأخذ رصيد ما فاته). التسديد من
  /// زر «تسديد» بعدها.
  static Future<void> addExisting(
    BuildContext context,
    WidgetRef ref,
    String groupId,
  ) async {
    final inGroup = {
      for (final row in await ref.read(groupSetupRowsProvider(groupId).future))
        row.studentId,
    };
    if (!context.mounted) return;
    final picked = await pickExistingStudents(context, exclude: inGroup);
    if (picked == null || picked.isEmpty || !context.mounted) return;
    final perCycle =
        ref.read(groupItemProvider(groupId))?.group.sessionsPerCycle ?? 0;
    // أول حصة لهم في هذا الشهر (التحاق في منتصفه): 0 = تلقائياً.
    final start = perCycle <= 0
        ? 0
        : await showClayBottomSheet<int>(
            context,
            title: tr('يبدأ من الحصة'),
            builder: (sheet) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClayListTile(
                  title: tr('تلقائياً (التالية لما انعقد)'),
                  onTap: () => Navigator.of(sheet).pop(0),
                ),
                for (var n = 1; n <= perCycle; n++)
                  ClayListTile(
                    title: tr('الحصة {0}', [n]),
                    onTap: () => Navigator.of(sheet).pop(n),
                  ),
              ],
            ),
          );
    if (start == null || !context.mounted) return;
    try {
      final result = await ref.read(groupSetupServiceProvider).addExisting(
        groupId,
        [for (final student in picked) student.id],
        firstSession: start == 0 ? null : start,
      );
      ref.invalidate(groupSetupRowsProvider(groupId));
      if (context.mounted) note(context, _existingMessage(result, picked));
    } on ValidationException catch (e) {
      if (context.mounted) note(context, e.toString());
    }
  }

  static String _existingMessage(
    ExistingStudentsResult result,
    List<StudentListItem> picked,
  ) {
    final names = {for (final s in picked) s.id: s.fullName};
    final count = result.added.length;
    final added = switch (count) {
      0 => tr('لم يُضَف أحد'),
      1 => tr('أُضيف {0} إلى الفوج', [names[result.added.single]]),
      2 => tr('أُضيف تلميذان إلى الفوج'),
      <= 10 => tr('أُضيف {0} تلاميذ إلى الفوج', [count]),
      _ => tr('أُضيف {0} تلميذاً إلى الفوج', [count]),
    };
    if (result.skipped.isEmpty) return added;
    final skipped = [
      for (final e in result.skipped.entries)
        '${names[e.key] ?? ''} (${e.value})',
    ].join(tr('، '));
    return tr('{0}. تعذّرت إضافة: {1}', [added, skipped]);
  }
}

/// تلميذ جديد في الفوج (R6): اسمه ووليّه، ويدفع أو مجاني بأنواعه أو بتخفيض، وأول حصة له، وما سدّده
/// (لا شيء، الشهر كله، عدد من الحصص، أو مبلغ).
class AddStudentForm extends ConsumerStatefulWidget {
  const AddStudentForm({
    required this.groupId,
    required this.canPay,
    required this.onAdded,
    super.key,
  });

  final String groupId;

  /// هل يُعرض اختيار ما سُدِّد من الدورة الحالية.
  final bool canPay;
  final ValueChanged<GroupSetupResult> onAdded;

  @override
  ConsumerState<AddStudentForm> createState() => AddStudentFormState();
}

class AddStudentFormState extends ConsumerState<AddStudentForm> {
  /// حقول تعرض أخطاءها بنفسها؛ غيرها يُعرض تحت النموذج.
  static const Set<String> _shownFields = {
    RegistrationService.fieldFirstName,
    RegistrationService.fieldLastName,
    RegistrationService.fieldParentName,
    RegistrationService.fieldPhone,
    GroupSetupService.fieldAmount,
  };

  final _first = TextEditingController();
  final _last = TextEditingController();
  final _parent = TextEditingController();
  final _phone = TextEditingController();
  final _partial = TextEditingController();
  CyclePaymentChoice _payment = CyclePaymentChoice.unpaid;
  int _sessions = 1;

  /// المجاني وأول حصة (الأزرار نفسها التي في استمارة التسجيل).
  final _draft = ChoiceDraft();
  bool _busy = false;
  Map<String, String> _errors = const {};
  String? _formError;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _parent.dispose();
    _phone.dispose();
    _partial.dispose();
    _draft.dispose();
    super.dispose();
  }

  /// يمسح بيانات التلميذ ويُبقي الوليّ لأخ يليه، لتسهيل إضافة الإخوة.
  void _afterAdd() {
    _first.clear();
    _last.clear();
    _partial.clear();
    _payment = CyclePaymentChoice.unpaid;
    _sessions = 1;
    _errors = const {};
  }

  Future<void> _submit({required bool another}) async {
    if (_busy) return;
    final amount = Num.tryParse(_partial.text) ?? 0;
    if (_payment == CyclePaymentChoice.partial && amount <= 0) {
      setState(
        () => _errors = {
          GroupSetupService.fieldAmount: tr('أدخل المبلغ المسدَّد'),
        },
      );
      return;
    }
    setState(() {
      _busy = true;
      _errors = const {};
      _formError = null;
    });
    try {
      final settings = await ref.read(settingsServiceProvider).load();
      final result = await ref
          .read(groupSetupServiceProvider)
          .addStudent(
            widget.groupId,
            GroupSetupStudent(
              firstName: _first.text,
              lastName: _last.text,
              parentName: _parent.text,
              parentPhone: _phone.text,
              payment: _draft.discountType == DiscountType.exempt
                  ? CyclePaymentChoice.unpaid
                  : _payment,
              partialAmount: amount,
              paidSessions: _sessions,
              firstSession: _draft.firstSession,
              discountType: _draft.discountType,
              discountValue:
                  _draft.discountType == DiscountType.percent ||
                      _draft.discountType == DiscountType.fixed
                  ? Num.tryParse(_draft.discount.text) ?? 0
                  : 0,
              bearer: _draft.discountType == DiscountType.none
                  ? DiscountBearer.school
                  : _draft.bearer,
              customTeacherAmount: _draft.customTeacherAmount,
            ),
            settings: settings,
          );
      widget.onAdded(result);
      if (!mounted) return;
      if (another) {
        setState(_afterAdd);
      } else {
        Navigator.of(context).pop(true);
      }
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final price = ref.watch(groupSetupPriceProvider(widget.groupId)).value;
    final perCycle =
        ref.watch(groupItemProvider(widget.groupId))?.group.sessionsPerCycle ??
        0;
    final exempt = _draft.discountType == DiscountType.exempt;
    String full() => price == null
        ? tr('مسدّدة كاملة')
        : tr('مسدّدة كاملة ({0})', [Money.format(price)]);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayTextField(
            controller: _first,
            label: tr('الاسم'),
            error: _errors[RegistrationService.fieldFirstName],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _last,
            label: tr('اللقب'),
            error: _errors[RegistrationService.fieldLastName],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _parent,
            label: tr('اسم الوليّ'),
            error: _errors[RegistrationService.fieldParentName],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _phone,
            label: tr('هاتف الوليّ'),
            hint: '0550123456',
            error: _errors[RegistrationService.fieldPhone],
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.next,
            helper: tr(
              'تصله رسالة ببيانات دخول حسابه تلقائياً. اترك الاسم والهاتف فارغين ليُضاف دون حساب ويدخل ببطاقته',
            ),
          ),
          const SizedBox(height: ClaySpacing.lg),
          FreeModeField(draft: _draft, onChanged: () => setState(() {})),
          if (!exempt) ...[
            const SizedBox(height: ClaySpacing.md),
            Text(tr('تخفيض (اختياري)'), style: text.bodySmall),
            const SizedBox(height: ClaySpacing.xs),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.xs,
              children: [
                for (final type in const [
                  DiscountType.none,
                  DiscountType.percent,
                  DiscountType.fixed,
                ])
                  ClayChip(
                    label: switch (type) {
                      DiscountType.percent => tr('تخفيض بنسبة'),
                      DiscountType.fixed => tr('تخفيض بمبلغ'),
                      _ => tr('دون تخفيض'),
                    },
                    selected: _draft.discountType == type,
                    onTap: () => setState(() => _draft.discountType = type),
                  ),
              ],
            ),
            if (_draft.discountType == DiscountType.percent ||
                _draft.discountType == DiscountType.fixed) ...[
              const SizedBox(height: ClaySpacing.sm),
              ClayTextField(
                controller: _draft.discount,
                label: _draft.discountType == DiscountType.percent
                    ? tr('نسبة التخفيض (%)')
                    : tr('مبلغ التخفيض (دج)'),
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(height: ClaySpacing.xs),
              Wrap(
                spacing: ClaySpacing.sm,
                children: [
                  ClayChip(
                    label: tr('التخفيض على المدرسة'),
                    selected: _draft.bearer == DiscountBearer.school,
                    onTap: () =>
                        setState(() => _draft.bearer = DiscountBearer.school),
                  ),
                  ClayChip(
                    label: tr('التخفيض على الأستاذ'),
                    selected: _draft.bearer == DiscountBearer.teacher,
                    onTap: () =>
                        setState(() => _draft.bearer = DiscountBearer.teacher),
                  ),
                ],
              ),
            ],
          ],
          if (perCycle > 0) ...[
            const SizedBox(height: ClaySpacing.md),
            ClayDropdown<int?>(
              label: tr('يبدأ من الحصة'),
              searchable: false,
              value: _draft.firstSession,
              options: [
                ClayOption(
                  value: null,
                  label: tr('تلقائياً (التالية لما انعقد)'),
                ),
                for (var n = 1; n <= perCycle; n++)
                  ClayOption(value: n, label: tr('الحصة {0}', [n])),
              ],
              helper: tr(
                'التحق في منتصف الشهر؟ اختر أول حصة حضرها. ما قبلها يُحسب له في الشهر التالي',
              ),
              onChanged: (value) => setState(() => _draft.firstSession = value),
            ),
          ],
          if (widget.canPay && !exempt) ...[
            const SizedBox(height: ClaySpacing.lg),
            Text(tr('الدورة الحالية'), style: text.titleSmall),
            const SizedBox(height: ClaySpacing.sm),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                ClayChip(
                  label: tr('غير مسدّدة'),
                  selected: _payment == CyclePaymentChoice.unpaid,
                  onTap: () =>
                      setState(() => _payment = CyclePaymentChoice.unpaid),
                ),
                ClayChip(
                  label: full(),
                  selected: _payment == CyclePaymentChoice.full,
                  onTap: () =>
                      setState(() => _payment = CyclePaymentChoice.full),
                ),
                if (perCycle > 1)
                  ClayChip(
                    label: tr('سدّد عدداً من الحصص'),
                    selected: _payment == CyclePaymentChoice.sessions,
                    onTap: () =>
                        setState(() => _payment = CyclePaymentChoice.sessions),
                  ),
                ClayChip(
                  label: tr('سُدِّد جزء منها'),
                  selected: _payment == CyclePaymentChoice.partial,
                  onTap: () =>
                      setState(() => _payment = CyclePaymentChoice.partial),
                ),
              ],
            ),
            if (_payment == CyclePaymentChoice.sessions) ...[
              const SizedBox(height: ClaySpacing.md),
              Text(tr('كم حصة دفع؟ (من أول حصة له)'), style: text.bodySmall),
              const SizedBox(height: ClaySpacing.xs),
              Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.xs,
                children: [
                  for (var n = 1; n < perCycle; n++)
                    ClayChip(
                      label: SessionCount.label(n),
                      selected: _sessions == n,
                      onTap: () => setState(() => _sessions = n),
                    ),
                ],
              ),
            ],
            if (_payment == CyclePaymentChoice.partial) ...[
              const SizedBox(height: ClaySpacing.md),
              ClayTextField(
                controller: _partial,
                label: tr('المبلغ المسدَّد (دج)'),
                error: _errors[GroupSetupService.fieldAmount],
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
              ),
            ] else if (_errors[GroupSetupService.fieldAmount] != null)
              Padding(
                padding: const EdgeInsets.only(top: ClaySpacing.sm),
                child: Text(
                  _errors[GroupSetupService.fieldAmount]!,
                  style: text.bodySmall!.copyWith(color: p.status.danger),
                ),
              ),
          ],
          for (final entry in _errors.entries)
            if (!_shownFields.contains(entry.key))
              Padding(
                padding: const EdgeInsets.only(top: ClaySpacing.sm),
                child: Text(
                  entry.value,
                  style: text.bodySmall!.copyWith(color: p.status.danger),
                ),
              ),
          if (_formError != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(
                _formError!,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
            ),
          const SizedBox(height: ClaySpacing.lg),
          ClayButton(
            label: tr('حفظ'),
            expand: true,
            loading: _busy,
            onPressed: () => _submit(another: false),
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: tr('حفظ وإضافة تلميذ آخر'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : () => _submit(another: true),
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: tr('إغلاق'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}
