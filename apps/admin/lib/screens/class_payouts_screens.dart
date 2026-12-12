import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// أرصدة أساتذة الأقسام، تُعاد كلما تغيّرت حصة أو حضور أو قاعدة أو دفعة.
final classTeacherBalancesProvider =
    StreamProvider.autoDispose<List<ClassTeacherBalance>>((ref) {
      final service = ref.watch(classPayoutServiceProvider);
      return service.watchChanges().asyncMap((_) => service.balances());
    });

final classTeacherAccountProvider = StreamProvider.autoDispose
    .family<ClassTeacherAccount, String>((ref, teacherId) {
      final service = ref.watch(classPayoutServiceProvider);
      return service.watchChanges().asyncMap((_) => service.account(teacherId));
    });

final _rulesProvider = StreamProvider.autoDispose
    .family<List<TeacherPayRuleRow>, String>(
      (ref, teacherId) =>
          ref.watch(classPayoutServiceProvider).watchRules(teacherId),
    );

/// «أقسام المدرسة» في خلاص الأساتذة: كل أستاذ ورصيده.
class ClassPayoutsPanel extends ConsumerWidget {
  const ClassPayoutsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return ref
        .watch(classTeacherBalancesProvider)
        .when(
          loading: () => const ClaySkeletonList(),
          error: (_, _) => ClayErrorView(
            message: 'تعذّر حساب أجور أساتذة الأقسام',
            onRetry: () => ref.invalidate(classTeacherBalancesProvider),
          ),
          data: (items) {
            if (items.isEmpty) {
              return const ClayEmptyView(
                title: 'لا قواعد أجر بعد',
                message:
                    'أضف قاعدة أجر من ملف الأستاذ (بالحصة، بالساعة، راتب '
                    'شهري...) فيُحسب ما يستحقه من حصص الأقسام',
                icon: ClayIcons.payments,
              );
            }
            final remaining = items.fold(
              0,
              (sum, item) => sum + item.account.remaining,
            );
            return ListView(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.screenPadding,
              ),
              children: [
                Text(
                  'الباقي لأساتذة الأقسام ${Money.format(remaining)}',
                  style: text.titleSmall!.copyWith(
                    color: remaining > 0 ? p.status.warning : p.text,
                  ),
                ),
                const SizedBox(height: ClaySpacing.sm),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title: item.name,
                      subtitle:
                          'يستحق ${Money.format(item.account.earned)} · '
                          'دُفع له ${Money.format(item.account.paid)}',
                      onTap: () =>
                          context.push('/payouts/classes/${item.teacherId}'),
                      trailing: [
                        ClayBadge(
                          label: item.account.balance < 0
                              ? 'عليه ${Money.format(-item.account.balance)}'
                              : 'له ${Money.format(item.account.balance)}',
                          tone: item.account.balance > 0
                              ? ClayTone.warning
                              : item.account.balance < 0
                              ? ClayTone.danger
                              : ClayTone.neutral,
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        );
  }
}

/// كشف أستاذ الأقسام الشهري ودفعاته، وتأكيد الدفع له بوصل.
class ClassTeacherPayScreen extends ConsumerStatefulWidget {
  const ClassTeacherPayScreen({required this.teacherId, super.key});

  final String teacherId;

  @override
  ConsumerState<ClassTeacherPayScreen> createState() =>
      _ClassTeacherPayScreenState();
}

class _ClassTeacherPayScreenState extends ConsumerState<ClassTeacherPayScreen> {
  late String _month = DateKey.of(DateTime.now()).substring(0, 7);

  Future<void> _pay(ClassTeacherAccount account, String teacherName) async {
    final payment = await showDialog<ClassTeacherPaymentRow>(
      context: context,
      builder: (_) => _ClassPayDialog(
        teacherId: widget.teacherId,
        teacherName: teacherName,
        remaining: account.remaining,
        month: _month,
      ),
    );
    if (payment != null && mounted) {
      await printClassTeacherReceipt(context, payment, teacherName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final teachers =
        ref.watch(teacherOptionsProvider).value ?? const <TeacherRow>[];
    final name =
        teachers.where((t) => t.id == widget.teacherId).firstOrNull?.name ?? '';
    final account = ref.watch(classTeacherAccountProvider(widget.teacherId));
    final canPay = ref.can(PermissionModule.payouts, PermissionAction.add);
    final canDelete =
        ref.can(PermissionModule.payouts, PermissionAction.delete) &&
        ref.can(PermissionModule.payouts, PermissionAction.edit);
    return Scaffold(
      appBar: ClayAppBar(title: 'أجر $name في الأقسام', showBack: true),
      body: account.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => const ClayErrorView(message: 'تعذّر حساب الأجر'),
        data: (account) {
          final lines = account.statement.lines
              .where((line) => line.month == _month)
              .toList();
          final months = {
            ...account.byMonth.keys,
            DateKey.of(DateTime.now()).substring(0, 7),
          }.toList()..sort((a, b) => b.compareTo(a));
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              ClayCard(
                flat: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      account.balance < 0
                          ? 'عليه للمدرسة ${Money.format(-account.balance)}'
                          : 'الباقي له ${Money.format(account.remaining)}',
                      key: const Key('class-teacher-remaining'),
                      style: text.titleMedium!.copyWith(
                        color: account.balance < 0 ? p.status.danger : p.text,
                      ),
                    ),
                    Text(
                      'يستحق ${Money.format(account.earned)} منذ أول قاعدة · '
                      'دُفع له ${Money.format(account.paid)}',
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                    if (account.statement.unruledSessions > 0)
                      Text(
                        '${account.statement.unruledSessions} حصة منعقدة بلا '
                        'قاعدة أجر تنطبق عليها، أضف قاعدة من ملف الأستاذ',
                        style: text.bodySmall!.copyWith(
                          color: p.status.warning,
                        ),
                      ),
                    if (canPay && account.remaining > 0) ...[
                      const SizedBox(height: ClaySpacing.sm),
                      ClayButton(
                        key: const Key('class-teacher-pay'),
                        label: 'تأكيد الدفع للأستاذ',
                        expand: true,
                        onPressed: () => _pay(account, name),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
              Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.sm,
                children: [
                  for (final month in months.take(6))
                    ClayChip(
                      label: DateKey.monthLabel(month),
                      selected: month == _month,
                      onTap: () => setState(() => _month = month),
                    ),
                ],
              ),
              const SizedBox(height: ClaySpacing.md),
              Text(
                'كشف ${DateKey.monthLabel(_month)}: '
                '${Money.format(account.byMonth[_month] ?? 0)}',
                style: text.titleSmall,
              ),
              const SizedBox(height: ClaySpacing.sm),
              if (lines.isEmpty)
                Text(
                  'لا حصص منعقدة ولا أجر في هذا الشهر',
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: ClayListTile(
                    title: line.label,
                    subtitle: [
                      if (line.sessions > 0 && line.kind == 'sessions')
                        '${line.sessions} حصة · '
                            '${DateKey.durationText(line.minutes)}',
                      line.detail,
                    ].where((part) => part.isNotEmpty).join(' · '),
                    subtitleLines: 2,
                    trailing: [
                      ClayBadge(
                        label: Money.format(line.amount),
                        tone: line.amount < 0
                            ? ClayTone.danger
                            : line.kind == 'unruled'
                            ? ClayTone.warning
                            : ClayTone.neutral,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: ClaySpacing.md),
              Text('الدفعات', style: text.titleSmall),
              const SizedBox(height: ClaySpacing.sm),
              if (account.payments.isEmpty)
                Text(
                  'لم يُدفع له شيء بعد',
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              for (final payment in account.payments)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: ClayListTile(
                    title: Money.format(payment.amount),
                    subtitle:
                        '${paymentDateText(payment.paidAt)} · '
                        'وصل ${payment.receiptNumber}',
                    trailing: [
                      IconButton(
                        tooltip: 'طباعة الوصل',
                        icon: const Icon(ClayIcons.print),
                        onPressed: () =>
                            printClassTeacherReceipt(context, payment, name),
                      ),
                      if (canDelete)
                        IconButton(
                          tooltip: 'حذف الدفعة',
                          icon: const Icon(ClayIcons.delete),
                          onPressed: () async {
                            final ok = await showClayConfirm(
                              context,
                              title: 'حذف الدفعة',
                              message:
                                  'حذف دفعة ${Money.format(payment.amount)} '
                                  '(وصل ${payment.receiptNumber})؟ يعود المبلغ '
                                  'إلى رصيد الأستاذ، ولا يُعاد رقم الوصل.',
                              confirmLabel: 'حذف',
                              danger: true,
                            );
                            if (ok) {
                              await ref
                                  .read(classPayoutServiceProvider)
                                  .deletePayment(payment.id);
                            }
                          },
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ClassPayDialog extends ConsumerStatefulWidget {
  const _ClassPayDialog({
    required this.teacherId,
    required this.teacherName,
    required this.remaining,
    required this.month,
  });

  final String teacherId;
  final String teacherName;
  final int remaining;
  final String month;

  @override
  ConsumerState<_ClassPayDialog> createState() => _ClassPayDialogState();
}

class _ClassPayDialogState extends ConsumerState<_ClassPayDialog> {
  late final _amount = TextEditingController(text: '${widget.remaining}');
  final _note = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = Num.tryParse(_amount.text) ?? 0;
    final ok = await showClayConfirm(
      context,
      title: 'تأكيد الدفع',
      message:
          'دفع ${Money.format(amount)} للأستاذ ${widget.teacherName} عن حصص '
          'الأقسام، ثم طباعة الوصل؟',
      confirmLabel: 'دفع وطباعة الوصل',
    );
    if (!ok || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final payment = await ref
          .read(classPayoutServiceProvider)
          .pay(
            teacherId: widget.teacherId,
            amount: amount,
            note: _note.text,
            periodKey: widget.month,
          );
      if (mounted) Navigator.of(context).pop(payment);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.errors['amount'] ?? '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: 'الدفع لـ ${widget.teacherName}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClayTextField(
            key: const Key('class-teacher-amount'),
            controller: _amount,
            label: 'المبلغ (${Money.currency})',
            helper: 'الباقي له ${Money.format(widget.remaining)}',
            error: _error,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(controller: _note, label: 'ملاحظة (اختياري)'),
        ],
      ),
      actions: [
        ClayButton(
          label: 'دفع',
          loading: _saving,
          onPressed: _saving ? null : _submit,
        ),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// وصل دفع أستاذ القسم: المدرسة تدفع والأستاذ يوقّع.
Future<void> printClassTeacherReceipt(
  BuildContext context,
  ClassTeacherPaymentRow payment,
  String teacherName,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = await container.read(settingsServiceProvider).load();
  final logoFile = await container.read(logoServiceProvider).resolve();
  final payerName = await container
      .read(payoutServiceProvider)
      .userName(payment.paidBy);
  final month = payment.periodKey;
  final data = ReceiptData.teacher(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    schoolAddress: settings.schoolAddress,
    schoolPhone: settings.schoolPhone,
    receiptNumber: payment.receiptNumber,
    dateText: paymentDateText(payment.paidAt),
    teacherName: teacherName,
    description: month == null
        ? 'أجر حصص أقسام المدرسة'
        : 'أجر شهر ${DateKey.monthLabel(month)} — أقسام المدرسة',
    amount: payment.amount,
    remainingAfter: payment.dueBefore - payment.amount < 0
        ? 0
        : payment.dueBefore - payment.amount,
    paidByName: payerName,
    note: payment.note,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
  );
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await ReceiptPdf.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  );
  if (!context.mounted) return;
  await container
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'class-teacher-receipt-${payment.receiptNumber}.pdf',
        title: 'وصل ${payment.receiptNumber}',
      );
}

/// بطاقة «أجر الأستاذ في الأقسام» في ملفه: قواعده وزر قاعدة جديدة.
class TeacherPayRulesCard extends ConsumerWidget {
  const TeacherPayRulesCard({required this.teacherId, super.key});

  final String teacherId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(featureFlagsProvider).privateClasses ||
        !ref.can(PermissionModule.payouts, PermissionAction.view)) {
      return const SizedBox.shrink();
    }
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.payouts, PermissionAction.edit);
    final rules =
        ref.watch(_rulesProvider(teacherId)).value ??
        const <TeacherPayRuleRow>[];
    final classes = {
      for (final item
          in ref.watch(classesProvider).value ?? const <ClassItem>[])
        item.id: item.fullName,
    };
    final subjects = {
      for (final subject
          in ref.watch(subjectsProvider).value ?? const <SubjectItem>[])
        subject.id: subject.name,
    };
    final account = ref.watch(classTeacherAccountProvider(teacherId)).value;
    Future<void> edit([TeacherPayRuleRow? rule]) => showDialog<void>(
      context: context,
      builder: (_) => PayRuleDialog(teacherId: teacherId, initial: rule),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'أجر الأستاذ في الأقسام',
                    style: text.titleMedium,
                  ),
                ),
                if (canEdit)
                  TextButton.icon(
                    key: const Key('add-pay-rule'),
                    icon: const Icon(ClayIcons.add),
                    label: const Text('قاعدة أجر'),
                    onPressed: edit,
                  ),
              ],
            ),
            if (account != null && account.earned + account.paid > 0)
              Text(
                'يستحق ${Money.format(account.earned)} · دُفع له '
                '${Money.format(account.paid)} · الباقي '
                '${Money.format(account.remaining)}',
                style: text.bodySmall!.copyWith(color: p.textMuted),
              ),
            if (rules.isEmpty)
              Text(
                'لا قاعدة أجر: حصصه في الأقسام لا تُحسب له حتى تضيف قاعدة',
                style: text.bodySmall!.copyWith(color: p.textMuted),
              ),
            for (final rule in rules) ...[
              const Divider(height: ClaySpacing.lg),
              InkWell(
                onTap: canEdit ? () => edit(rule) : null,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(payRuleSummary(rule), style: text.titleSmall),
                          Text(
                            [
                              rule.classId == null
                                  ? 'كل الأقسام'
                                  : classes[rule.classId] ?? 'قسم',
                              if (rule.subjectId != null)
                                subjects[rule.subjectId] ?? 'مادة',
                              rule.validTo == null
                                  ? 'من ${rule.validFrom}'
                                  : 'من ${rule.validFrom} إلى ${rule.validTo}',
                            ].join(' · '),
                            style: text.bodySmall!.copyWith(color: p.textMuted),
                          ),
                        ],
                      ),
                    ),
                    if (canEdit)
                      IconButton(
                        tooltip: 'حذف القاعدة',
                        icon: const Icon(ClayIcons.delete),
                        onPressed: () async {
                          final ok = await showClayConfirm(
                            context,
                            title: 'حذف قاعدة الأجر',
                            message:
                                'حذف «${payRuleSummary(rule)}»؟ يُعاد حساب '
                                'ما يستحقه الأستاذ بدونها، والدفعات تبقى.',
                            confirmLabel: 'حذف',
                            danger: true,
                          );
                          if (ok) {
                            await ref
                                .read(classPayoutServiceProvider)
                                .deleteRule(rule.id);
                          }
                        },
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// «600 دج للساعة + 20000 دج شهرياً».
String payRuleSummary(TeacherPayRuleRow rule) {
  final model = TeacherPayModel.of(rule.model);
  final main = switch (model) {
    TeacherPayModel.monthlySalary => 'راتب ${Money.format(rule.baseAmount)}',
    TeacherPayModel.perHour => '${Money.format(rule.rate)} للساعة',
    TeacherPayModel.perSession => '${Money.format(rule.rate)} للحصة',
    TeacherPayModel.perStudentPerSession =>
      '${Money.format(rule.rate)} لكل تلميذ في الحصة',
    TeacherPayModel.perSessionByCount => 'للحصة حسب عدد التلاميذ',
    TeacherPayModel.perStudentPerMonth =>
      '${Money.format(rule.rate)} لكل تلميذ في الشهر',
    TeacherPayModel.percentOfFees => '${rule.percent ?? 0}% من الرسوم',
  };
  final base = model != TeacherPayModel.monthlySalary && rule.baseAmount > 0
      ? ' + ${Money.format(rule.baseAmount)} شهرياً'
      : '';
  return '$main$base';
}

/// نموذج قاعدة الأجر: الحقول تتغيّر حسب النموذج، ومحاكاة هذا الشهر قبل الحفظ.
class PayRuleDialog extends ConsumerStatefulWidget {
  const PayRuleDialog({required this.teacherId, this.initial, super.key});

  final String teacherId;
  final TeacherPayRuleRow? initial;

  @override
  ConsumerState<PayRuleDialog> createState() => _PayRuleDialogState();
}

class _TierRow {
  _TierRow({String to = '', String amount = ''})
    : to = TextEditingController(text: to),
      amount = TextEditingController(text: amount);

  final TextEditingController to;
  final TextEditingController amount;

  void dispose() {
    to.dispose();
    amount.dispose();
  }
}

class _PayRuleDialogState extends ConsumerState<PayRuleDialog> {
  late final TeacherPayRuleRow? _initial = widget.initial;
  late TeacherPayModel _model = _initial == null
      ? TeacherPayModel.perSession
      : TeacherPayModel.of(_initial.model);
  late String? _classId = _initial?.classId;
  late String? _subjectId = _initial?.subjectId;
  late String _countBasis = _initial?.countBasis ?? 'present';
  late bool _weightByHours = _initial?.weightByHours ?? true;
  late String _validFrom =
      _initial?.validFrom ?? '${DateKey.of(DateTime.now()).substring(0, 7)}-01';
  late final _rate = TextEditingController(text: _num(_initial?.rate));
  late final _base = TextEditingController(text: _num(_initial?.baseAmount));
  late final _percent = TextEditingController(text: _num(_initial?.percent));
  late final _absence = TextEditingController(
    text: _num(_initial?.absenceDeduction),
  );
  late final _late = TextEditingController(
    text: _num(_initial?.lateDeductionPerMinute),
  );
  late final List<_TierRow> _tiers = [
    for (final tier in PayTier.parse(_initial?.tiersJson))
      _TierRow(to: tier.to?.toString() ?? '', amount: '${tier.amount}'),
  ];
  Map<String, String> _errors = const {};
  String? _simulation;
  bool _saving = false;

  static String _num(int? value) => value == null || value == 0 ? '' : '$value';

  @override
  void dispose() {
    for (final controller in [_rate, _base, _percent, _absence, _late]) {
      controller.dispose();
    }
    for (final tier in _tiers) {
      tier.dispose();
    }
    super.dispose();
  }

  int _int(TextEditingController controller) =>
      Num.tryParse(controller.text) ?? 0;

  List<PayTier> _readTiers() {
    final result = <PayTier>[];
    var from = 1;
    for (final row in _tiers) {
      final to = Num.tryParse(row.to.text);
      result.add(PayTier(from: from, to: to, amount: _int(row.amount)));
      if (to == null) break;
      from = to + 1;
    }
    return result;
  }

  TeacherPayRuleRow _draft() => TeacherPayRuleRow(
    id: _initial?.id ?? 'draft',
    createdAt: 0,
    updatedAt: 0,
    teacherId: widget.teacherId,
    classId: _classId,
    subjectId: _subjectId,
    model: _model.code,
    rate: _int(_rate),
    countBasis: _countBasis,
    tiersJson: _model == TeacherPayModel.perSessionByCount
        ? PayTier.encode(_readTiers())
        : null,
    percent: _model == TeacherPayModel.percentOfFees ? _int(_percent) : null,
    baseAmount: _int(_base),
    absenceDeduction: _int(_absence),
    lateDeductionPerMinute: _int(_late),
    weightByHours: _weightByHours,
    validFrom: _validFrom,
    note: '',
  );

  Future<void> _simulate() async {
    final now = DateTime.now();
    final month = DateKey.of(now).substring(0, 7);
    final statement = await ref
        .read(classPayoutServiceProvider)
        .statement(
          widget.teacherId,
          from: '$month-01',
          to: DateKey.of(now),
          draft: _draft(),
        );
    if (mounted) {
      setState(
        () => _simulation =
            'مستحقه في ${DateKey.monthLabel(month)} إلى اليوم بهذه القاعدة: '
            '${Money.format(statement.total)}',
      );
    }
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _errors = const {};
    });
    try {
      await ref
          .read(classPayoutServiceProvider)
          .saveRule(
            id: _initial?.id,
            teacherId: widget.teacherId,
            classId: _classId,
            subjectId: _subjectId,
            model: _model,
            rate: _int(_rate),
            countBasis: _countBasis,
            tiers: _readTiers(),
            percent: _model == TeacherPayModel.percentOfFees
                ? _int(_percent)
                : null,
            baseAmount: _int(_base),
            absenceDeduction: _int(_absence),
            lateDeductionPerMinute: _int(_late),
            weightByHours: _weightByHours,
            validFrom: _validFrom,
            validTo: _initial?.validTo,
          );
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _money(
    TextEditingController controller,
    String label, {
    String? error,
    String? helper,
    Key? key,
  }) => Padding(
    padding: const EdgeInsets.only(top: ClaySpacing.md),
    child: ClayTextField(
      key: key,
      controller: controller,
      label: label,
      helper: helper,
      error: error,
      keyboardType: TextInputType.number,
      textDirection: TextDirection.ltr,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final classes = ref.watch(classesProvider).value ?? const <ClassItem>[];
    final subjects = ref.watch(subjectsProvider).value ?? const <SubjectItem>[];
    final rateLabel = switch (_model) {
      TeacherPayModel.perHour => 'المبلغ للساعة',
      TeacherPayModel.perSession => 'المبلغ للحصة',
      TeacherPayModel.perStudentPerSession => 'المبلغ لكل تلميذ في الحصة',
      TeacherPayModel.perStudentPerMonth => 'المبلغ لكل تلميذ في الشهر',
      _ => null,
    };
    var tierFrom = 1;
    return ClayDialog(
      title: _initial == null ? 'قاعدة أجر جديدة' : 'تعديل قاعدة الأجر',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayDropdown<TeacherPayModel>(
            key: const Key('pay-rule-model'),
            label: 'طريقة الحساب',
            value: _model,
            searchable: false,
            options: [
              for (final model in TeacherPayModel.values)
                ClayOption(value: model, label: model.label),
            ],
            onChanged: (value) => setState(() {
              _model = value ?? _model;
              _simulation = null;
            }),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String?>(
            label: 'القسم',
            value: _classId,
            options: [
              const ClayOption(value: null, label: 'كل الأقسام'),
              for (final item in classes)
                ClayOption(value: item.id, label: item.fullName),
            ],
            onChanged: (value) => setState(() => _classId = value),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String?>(
            label: 'المادة',
            value: _subjectId,
            options: [
              const ClayOption(value: null, label: 'كل المواد'),
              for (final subject in subjects)
                ClayOption(value: subject.id, label: subject.name),
            ],
            onChanged: (value) => setState(() => _subjectId = value),
          ),
          if (rateLabel != null)
            _money(
              _rate,
              rateLabel,
              error: _errors['rate'],
              key: const Key('pay-rule-rate'),
            ),
          if (_model == TeacherPayModel.percentOfFees)
            _money(
              _percent,
              'النسبة % من الرسوم المحصّلة',
              error: _errors['percent'],
            ),
          if (_model.usesCount) ...[
            const SizedBox(height: ClaySpacing.md),
            ClayDropdown<String>(
              label: 'عدد التلاميذ المعتمد',
              value: _countBasis,
              searchable: false,
              options: const [
                ClayOption(value: 'present', label: 'الحاضرون في الحصة'),
                ClayOption(value: 'enrolled', label: 'المنتسبون للقسم'),
              ],
              onChanged: (value) =>
                  setState(() => _countBasis = value ?? _countBasis),
            ),
          ],
          if (_model == TeacherPayModel.perSessionByCount) ...[
            const SizedBox(height: ClaySpacing.md),
            Text('الشرائح', style: text.titleSmall),
            for (final (index, row) in _tiers.indexed)
              Builder(
                builder: (context) {
                  final from = tierFrom;
                  final to = Num.tryParse(row.to.text);
                  if (to != null) tierFrom = to + 1;
                  return Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.sm),
                    child: Row(
                      children: [
                        Text('من $from', style: text.bodyMedium),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: ClayTextField(
                            controller: row.to,
                            label: 'إلى (فارغ = فأكثر)',
                            keyboardType: TextInputType.number,
                            textDirection: TextDirection.ltr,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: ClayTextField(
                            controller: row.amount,
                            label: 'المبلغ',
                            keyboardType: TextInputType.number,
                            textDirection: TextDirection.ltr,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'حذف الشريحة',
                          icon: const Icon(ClayIcons.delete),
                          onPressed: () =>
                              setState(() => _tiers.removeAt(index).dispose()),
                        ),
                      ],
                    ),
                  );
                },
              ),
            TextButton.icon(
              key: const Key('pay-rule-add-tier'),
              icon: const Icon(ClayIcons.add),
              label: const Text('شريحة'),
              onPressed: () => setState(() => _tiers.add(_TierRow())),
            ),
            if (_errors['tiers'] != null)
              Text(
                _errors['tiers']!,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
          ],
          _money(
            _base,
            _model == TeacherPayModel.monthlySalary
                ? 'الراتب الشهري'
                : 'أساس شهري ثابت (اختياري)',
            error: _errors['baseAmount'],
            helper: 'يُقسَّم بأيام الدراسة إن بدأت القاعدة وسط الشهر',
            key: const Key('pay-rule-base'),
          ),
          if (_model == TeacherPayModel.perStudentPerMonth ||
              _model == TeacherPayModel.percentOfFees)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.md),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'توزيع بنسبة ساعاته من ساعات القسم',
                      style: text.bodyMedium,
                    ),
                  ),
                  ClayToggle(
                    value: _weightByHours,
                    semanticLabel: 'توزيع بنسبة الساعات',
                    onChanged: (value) =>
                        setState(() => _weightByHours = value),
                  ),
                ],
              ),
            ),
          _money(
            _absence,
            'خصم عن كل حصة غياب بلا رخصة (اختياري)',
            error: _errors['deduction'],
          ),
          _money(_late, 'خصم عن كل دقيقة تأخر (اختياري)'),
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            key: const Key('pay-rule-from'),
            label: 'تسري من $_validFrom',
            kind: ClayButtonKind.secondary,
            onPressed: () async {
              final picked = await showClayDatePicker(
                context,
                title: 'تسري القاعدة من',
                initial: DateKey.parse(_validFrom),
              );
              if (picked != null) {
                setState(() => _validFrom = DateKey.of(picked));
              }
            },
          ),
          if (_errors['validFrom'] != null)
            Text(
              _errors['validFrom']!,
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          const SizedBox(height: ClaySpacing.sm),
          TextButton(
            key: const Key('pay-rule-simulate'),
            onPressed: _simulate,
            child: const Text('محاكاة هذا الشهر'),
          ),
          if (_simulation != null)
            Semantics(
              liveRegion: true,
              child: Text(_simulation!, style: text.bodyMedium),
            ),
        ],
      ),
      actions: [
        ClayButton(
          key: const Key('pay-rule-save'),
          label: 'حفظ',
          loading: _saving,
          onPressed: _saving ? null : _submit,
        ),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
