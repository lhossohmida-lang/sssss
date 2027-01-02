import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'student_picker.dart';

// ---------------------------------------------------------------------------
// مزوّدات الشاشات
// ---------------------------------------------------------------------------

final _classProvider = StreamProvider.autoDispose.family<ClassItem?, String>(
  (ref, id) => ref.watch(classServiceProvider).watchOne(id),
);

final _periodsProvider = StreamProvider.autoDispose
    .family<List<ClassPeriodItem>, String>(
      (ref, id) => ref.watch(classServiceProvider).watchPeriods(id),
    );

final _studentsProvider = StreamProvider.autoDispose
    .family<List<ClassStudentItem>, String>(
      (ref, id) => ref.watch(classServiceProvider).watchStudents(id),
    );

final _absencesProvider = StreamProvider.autoDispose
    .family<Map<String, int>, String>(
      (ref, id) =>
          ref.watch(classAttendanceServiceProvider).watchAbsenceCounts(id),
    );

final _feeStatusProvider = StreamProvider.autoDispose
    .family<Map<String, ClassFeeStatus>, String>(
      (ref, id) => ref
          .watch(classFeeServiceProvider)
          .watchStatuses(id, graceDays: ref.watch(classFeeGraceDaysProvider)),
    );

typedef _AccountKey = ({String classId, String studentId});

final _accountProvider = StreamProvider.autoDispose
    .family<List<ClassFeeItem>, _AccountKey>(
      (ref, key) => ref
          .watch(classFeeServiceProvider)
          .watchAccount(key.classId, key.studentId),
    );

final _rosterProvider = StreamProvider.autoDispose
    .family<List<ClassAttendanceItem>, String>(
      (ref, sessionId) =>
          ref.watch(classAttendanceServiceProvider).watchRoster(sessionId),
    );

/// يعرض رسالة خطأ التحقق أو نجاح العملية أسفل الشاشة.
void _say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// ينفّذ [action] ويعرض رسالة الخطأ إن رفضه التحقق.
Future<bool> _run(
  BuildContext context,
  Future<Object?> Function() action,
) async {
  try {
    await action();
    return true;
  } on ValidationException catch (e) {
    if (context.mounted) _say(context, e.toString());
    return false;
  }
}

/// التخفيض المسجل على فترة رسوم (القيمة المجهولة تُقرأ «دون تخفيض»).
ClassFeeDiscount _discountOf(ClassFeePeriodRow fee) {
  for (final type in DiscountType.values) {
    if (type.code == fee.discountType) {
      return ClassFeeDiscount(type, fee.discountValue);
    }
  }
  return ClassFeeDiscount.none;
}

Future<Uint8List> _cairo() async {
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  return font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes);
}

/// وصل دفعة من رسوم القسم: يُعرض للمعاينة ومنها يُطبع (§4.12).
/// [payments] دفعات الفترة كلها، ليُحسب الباقي بعد هذه الدفعة.
Future<void> _printClassReceipt(
  BuildContext context,
  WidgetRef ref, {
  required ClassItem item,
  required String studentName,
  required ClassFeePeriodRow fee,
  required ClassFeePaymentRow payment,
  required List<ClassFeePaymentRow> payments,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = await container.read(settingsServiceProvider).load();
  final logoFile = await container.read(logoServiceProvider).resolve();
  final receivedBy = await container
      .read(payoutServiceProvider)
      .userName(payment.paidBy);
  final paidUntilNow = payments
      .where((p) => p.paidAt <= payment.paidAt)
      .fold<int>(0, (sum, p) => sum + p.amount);
  final remaining = fee.dueAmount - paidUntilNow;
  final discount = _discountOf(fee).label;
  final data = ReceiptData(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    schoolAddress: settings.schoolAddress,
    schoolPhone: settings.schoolPhone,
    receiptNumber: payment.receiptNumber,
    dateText: paymentDateText(payment.paidAt),
    studentName: studentName,
    description:
        'رسوم القسم ${item.fullName} من ${fee.fromDate} إلى ${fee.toDate}'
        '${discount.isEmpty ? '' : ' ($discount)'}',
    amount: payment.amount,
    remaining: remaining < 0 ? 0 : remaining,
    receivedByName: receivedBy,
    note: payment.note,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
  );
  final bytes = await ReceiptPdf.build(
    data,
    fontData: await _cairo(),
    layout: await container
        .read(printSettingsStoreProvider)
        .layout(PrintDocKind.studentReceipt),
  );
  if (!context.mounted) return;
  await presentPrintable(
    context,
    kind: PrintDocKind.studentReceipt,
    bytes: bytes,
    fileName: 'class-receipt-${payment.receiptNumber}.pdf',
    title: tr('وصل {0}', [payment.receiptNumber]),
  );
}

/// كشف حساب التلميذ في رسوم قسمه: كل الفترات والدفعات وما بقي (§4.12).
Future<void> _printStatement(
  BuildContext context,
  WidgetRef ref, {
  required ClassItem item,
  required String studentId,
  required String studentName,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = await container.read(settingsServiceProvider).load();
  final service = container.read(classFeeServiceProvider);
  final statement = await service.statement(item.id, studentId);
  final periodOf = {
    for (final f in statement.fees)
      f.fee.id: '${f.fee.fromDate} ← ${f.fee.toDate}',
  };
  final bytes = await ClassFeeStatementPdf.build(
    schoolName: settings.schoolName.isEmpty
        ? tr('المدرسة')
        : settings.schoolName,
    studentName: studentName,
    className: item.fullName,
    dateText: service.today,
    periods: [
      for (final f in statement.fees)
        (
          fromDate: f.fee.fromDate,
          toDate: f.fee.toDate,
          amount: f.fee.amount,
          discount: _discountOf(f.fee).label,
          due: f.due,
          paid: f.paid,
        ),
    ],
    payments: [
      for (final p in statement.payments)
        (
          receiptNumber: p.receiptNumber,
          dateText: paymentDateText(p.paidAt),
          period: periodOf[p.feeId] ?? '',
          amount: p.amount,
        ),
    ],
    fontData: await _cairo(),
  );
  if (!context.mounted) return;
  await container
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'class-statement-$studentId.pdf',
        title: tr('كشف حساب {0}', [studentName]),
      );
}

/// حقلا التخفيض: النوع، والنسبة أو المبلغ إن احتاجهما.
class _DiscountFields extends StatelessWidget {
  const _DiscountFields({
    required this.type,
    required this.value,
    required this.onType,
    this.error,
  });

  final DiscountType type;
  final TextEditingController value;
  final ValueChanged<DiscountType> onType;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final needsValue =
        type == DiscountType.percent || type == DiscountType.fixed;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClayDropdown<DiscountType>(
          key: const Key('class-fee-discount'),
          label: tr('التخفيض (إخوة، يتيم، إعفاء)'),
          value: type,
          searchable: false,
          error: needsValue ? null : error,
          options: [
            for (final t in DiscountType.values)
              ClayOption(value: t, label: t.label),
          ],
          onChanged: (t) => onType(t ?? DiscountType.none),
        ),
        if (needsValue) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            key: const Key('class-fee-discount-value'),
            controller: value,
            label: type == DiscountType.percent
                ? tr('النسبة (%)')
                : tr('مبلغ التخفيض ({0})', [Money.currency]),
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: error,
          ),
        ],
      ],
    );
  }
}

/// عنوان مبلغ الفترة بحسب جدول الرسوم.
String _feeLabel(ClassFeeSchedule schedule) => switch (schedule) {
  ClassFeeSchedule.monthly => tr('رسوم الشهر'),
  ClassFeeSchedule.trimester => tr('رسوم الأشهر الثلاثة'),
  ClassFeeSchedule.yearly => tr('رسوم السنة'),
};

ClayTone _feeTone(ClassFeeState state) => switch (state) {
  ClassFeeState.paid => ClayTone.success,
  ClassFeeState.partial => ClayTone.warning,
  ClassFeeState.unpaid => ClayTone.info,
  ClassFeeState.late => ClayTone.danger,
  ClassFeeState.none => ClayTone.neutral,
};

// ---------------------------------------------------------------------------
// قائمة الأقسام
// ---------------------------------------------------------------------------

/// أقسام المدرسة الخاصة: السنوات الدراسية وأقسام كل سنة.
class ClassesScreen extends ConsumerStatefulWidget {
  const ClassesScreen({super.key});

  @override
  ConsumerState<ClassesScreen> createState() => _ClassesScreenState();
}

class _ClassesScreenState extends ConsumerState<ClassesScreen> {
  String? _levelId;

  Future<void> _add(List<LevelRow> levels) async {
    if (levels.isEmpty) {
      _say(context, tr('أضف السنوات الدراسية أولاً من الإعدادات'));
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (_) => _ClassDialog(levels: levels, levelId: _levelId),
    );
    if (id != null && mounted) unawaited(context.push('/classes/$id'));
  }

  @override
  Widget build(BuildContext context) {
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final canPay = ref.can(PermissionModule.classes, PermissionAction.view);
    final late = ref.watch(lateClassFeesProvider).value?.length ?? 0;
    final data = ref
        .watch(classesProvider)
        .whenData(
          (items) => [
            for (final item in items)
              if (_levelId == null || item.row.levelId == _levelId) item,
          ],
        );
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('أقسام المدرسة'),
        showBack: true,
        actions: [
          if (canPay)
            IconButton(
              tooltip: late == 0
                  ? tr('المتأخرون في الرسوم')
                  : tr('المتأخرون في الرسوم ({0})', [late]),
              icon: Badge(
                isLabelVisible: late > 0,
                label: Text('$late'),
                child: const ClayIcon(Icons.money_off_outlined),
              ),
              onPressed: () => context.push('/classes/late'),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (levels.isNotEmpty)
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                  vertical: ClaySpacing.sm,
                ),
                children: [
                  ClayChip(
                    label: tr('كل السنوات'),
                    selected: _levelId == null,
                    onTap: () => setState(() => _levelId = null),
                  ),
                  for (final level in levels) ...[
                    const SizedBox(width: ClaySpacing.sm),
                    ClayChip(
                      label: level.name,
                      selected: _levelId == level.id,
                      onTap: () => setState(() => _levelId = level.id),
                    ),
                  ],
                ],
              ),
            ),
          Expanded(
            child: ClayListPage<ClassItem>(
              title: tr('أقسام المدرسة'),
              embedded: true,
              data: data,
              emptyTitle: tr('لا توجد أقسام بعد'),
              emptyMessage: tr(
                'أنشئ أقسام كل سنة دراسية، ثم برنامج دراستها الأسبوعي وتلاميذها',
              ),
              searchHint: tr('ابحث عن قسم'),
              matches: (item, query) => item.fullName.contains(query),
              onRetry: () => ref.invalidate(classesProvider),
              addLabel: tr('إضافة قسم'),
              addCoachId: 'classes.add',
              onAdd: canAdd ? () => _add(levels) : null,
              itemBuilder: (context, item) => ClayListTile(
                leading: const ClayIcon(Icons.class_outlined),
                title: item.fullName,
                subtitle: tr('{0} تلميذ · {1} حصة في الأسبوع{2}', [
                  item.studentCount,
                  item.periodCount,
                  item.roomName == null ? '' : ' · ${item.roomName}',
                ]),
                onTap: () => context.push('/classes/${item.id}'),
                trailing: const [ClayIcon(Icons.chevron_left_outlined)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// إضافة قسم أو تعديله.
class _ClassDialog extends ConsumerStatefulWidget {
  const _ClassDialog({required this.levels, this.levelId, this.initial});

  final List<LevelRow> levels;
  final String? levelId;
  final ClassItem? initial;

  @override
  ConsumerState<_ClassDialog> createState() => _ClassDialogState();
}

class _ClassDialogState extends ConsumerState<_ClassDialog> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _fee = TextEditingController(
    text: widget.initial == null ? '' : '${widget.initial!.row.monthlyFee}',
  );
  late String? _levelId =
      widget.initial?.row.levelId ??
      widget.levelId ??
      widget.levels.firstOrNull?.id;
  late final _registration = TextEditingController(
    text: widget.initial?.row.registrationFee?.toString() ?? '',
  );
  late String? _roomId = widget.initial?.row.roomId;
  late ClassFeeSchedule _schedule = ClassFeeSchedule.fromCode(
    widget.initial?.row.feeSchedule ?? 'monthly',
  );
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    _registration.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final fee = _fee.text.trim().isEmpty ? 0 : Num.tryParse(_fee.text);
    if (fee == null) {
      setState(() => _errors = {'monthlyFee': tr('أدخل رقماً صحيحاً')});
      return;
    }
    final registrationText = _registration.text.trim();
    final registration = registrationText.isEmpty
        ? null
        : Num.tryParse(registrationText);
    if (registrationText.isNotEmpty && registration == null) {
      setState(() => _errors = {'registrationFee': tr('أدخل رقماً صحيحاً')});
      return;
    }
    if (_levelId == null) {
      setState(() => _errors = {'level': tr('اختر السنة الدراسية')});
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(classServiceProvider);
    try {
      final initial = widget.initial;
      final id = initial == null
          ? await service.create(
              levelId: _levelId!,
              name: _name.text,
              roomId: _roomId,
              monthlyFee: fee,
              registrationFee: registration,
              feeSchedule: _schedule,
            )
          : await service
                .update(
                  initial.id,
                  name: _name.text,
                  roomId: _roomId,
                  monthlyFee: fee,
                  registrationFee: registration,
                  feeSchedule: _schedule,
                )
                .then((_) => initial.id);
      if (mounted) Navigator.of(context).pop(id);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = ref.watch(roomsProvider).value ?? const <RoomRow>[];
    return ClayDialog(
      title: widget.initial == null ? tr('إضافة قسم') : tr('تعديل القسم'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.initial == null) ...[
            ClayDropdown<String>(
              label: tr('السنة الدراسية'),
              value: _levelId,
              searchable: false,
              error: _errors['level'],
              options: [
                for (final level in widget.levels)
                  ClayOption(value: level.id, label: level.name),
              ],
              onChanged: (value) => setState(() => _levelId = value),
            ),
            const SizedBox(height: ClaySpacing.md),
          ],
          ClayTextField(
            key: const Key('class-name'),
            controller: _name,
            label: tr('اسم القسم'),
            hint: tr('مثل: أ، ب، 1'),
            autofocus: true,
            error: _errors['name'],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String?>(
            label: tr('قاعة القسم'),
            value: _roomId,
            options: [
              ClayOption(value: null, label: tr('بلا قاعة ثابتة')),
              for (final room in rooms)
                ClayOption(value: room.id, label: room.name),
            ],
            onChanged: (value) => setState(() => _roomId = value),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<ClassFeeSchedule>(
            key: const Key('class-fee-schedule'),
            label: tr('جدول الرسوم'),
            value: _schedule,
            searchable: false,
            options: [
              for (final schedule in ClassFeeSchedule.values)
                ClayOption(value: schedule, label: schedule.label),
            ],
            onChanged: (value) =>
                setState(() => _schedule = value ?? ClassFeeSchedule.monthly),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            key: const Key('class-fee'),
            controller: _fee,
            label: '${_feeLabel(_schedule)} (${Money.currency})',
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            helper: tr('المبلغ المقترح عند تسجيل رسوم تلميذ أو توليدها'),
            error: _errors['monthlyFee'],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            key: const Key('class-registration-fee'),
            controller: _registration,
            label: tr('حقوق التسجيل ({0})', [Money.currency]),
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            helper: tr('فارغ: مبلغ إعدادات المدرسة. صفر: بلا حقوق تسجيل'),
            error: _errors['registrationFee'],
            onSubmitted: (_) => _submit(),
          ),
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

// ---------------------------------------------------------------------------
// تفاصيل القسم: برنامج الدراسة والتلاميذ
// ---------------------------------------------------------------------------

class ClassDetailsScreen extends ConsumerWidget {
  const ClassDetailsScreen({required this.classId, super.key});

  final String classId;

  Future<void> _edit(BuildContext context, WidgetRef ref, ClassItem item) =>
      showDialog<String>(
        context: context,
        builder: (_) => _ClassDialog(
          levels: ref.read(levelsProvider).value ?? const [],
          initial: item,
        ),
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ClassItem item,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف القسم'),
      message: tr(
        'سيختفي القسم «{0}» وبرنامجه. يبقى حضور تلاميذه ورسومهم في السجل.',
        [item.fullName],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final done = await _run(
      context,
      () => ref.read(classServiceProvider).delete(item.id),
    );
    if (done && context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(_classProvider(classId));
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.classes,
      PermissionAction.delete,
    );
    return item.when(
      loading: () => const Scaffold(body: ClayLoadingView()),
      error: (_, _) => Scaffold(
        appBar: ClayAppBar(title: tr('القسم'), showBack: true),
        body: ClayErrorView(
          message: tr('تعذّرت قراءة القسم'),
          onRetry: () => ref.invalidate(_classProvider(classId)),
        ),
      ),
      data: (item) {
        if (item == null) {
          return Scaffold(
            appBar: ClayAppBar(title: tr('القسم'), showBack: true),
            body: ClayEmptyView(title: tr('القسم غير موجود')),
          );
        }
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: ClayAppBar(
              title: item.fullName,
              showBack: true,
              actions: [
                if (canEdit)
                  IconButton(
                    tooltip: tr('تعديل القسم'),
                    icon: const ClayIcon(ClayIcons.edit),
                    onPressed: () => _edit(context, ref, item),
                  ),
                if (canDelete)
                  IconButton(
                    tooltip: tr('حذف القسم'),
                    icon: const ClayIcon(ClayIcons.delete),
                    onPressed: () => _delete(context, ref, item),
                  ),
              ],
            ),
            body: Column(
              children: [
                TabBar(
                  tabs: [
                    Tab(text: tr('برنامج الدراسة')),
                    Tab(text: tr('التلاميذ')),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _TimetableTab(item: item),
                      _StudentsTab(item: item),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// برنامج الدراسة الأسبوعي: عمود لكل يوم من الأحد إلى الخميس.
class _TimetableTab extends ConsumerWidget {
  const _TimetableTab({required this.item});

  final ClassItem item;

  Future<void> _editPeriod(
    BuildContext context,
    WidgetRef ref, {
    ClassPeriodItem? period,
    int weekday = 7,
  }) => showDialog<void>(
    context: context,
    builder: (_) =>
        _PeriodDialog(item: item, initial: period, weekday: weekday),
  );

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    ClassPeriodItem period,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف الحصة'),
      message: tr('حذف حصة {0} يوم {1} {2}؟ يبقى الحضور المسجل فيها.', [
        period.subjectName,
        trWeekday(period.weekday),
        period.timeText,
      ]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok && context.mounted) {
      await _run(
        context,
        () => ref.read(classServiceProvider).removePeriod(period.id),
      );
    }
  }

  /// ما يُفعل بحصة ضُغط عليها في الرزنامة: الحضور، التعديل، الحذف.
  Future<void> _periodActions(
    BuildContext context,
    WidgetRef ref,
    ClassPeriodItem period, {
    required bool canEdit,
    required bool canAttend,
  }) async {
    final action = await showClayBottomSheet<String>(
      context,
      title:
          '${period.subjectName} · ${trWeekday(period.weekday)} '
          '${period.timeText}',
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              period.teacherName,
              period.roomName ?? item.roomName,
            ].whereType<String>().join(' · '),
            style: Theme.of(sheet).textTheme.bodyMedium,
          ),
          const SizedBox(height: ClaySpacing.md),
          if (canAttend)
            ClayListTile(
              title: tr('الحضور'),
              leading: const ClayIcon(Icons.fact_check_outlined),
              onTap: () => Navigator.of(sheet).pop('attend'),
            ),
          if (canEdit)
            ClayListTile(
              title: tr('تعديل الحصة'),
              leading: const ClayIcon(ClayIcons.edit),
              onTap: () => Navigator.of(sheet).pop('edit'),
            ),
          if (canEdit)
            ClayListTile(
              title: tr('حذف الحصة'),
              leading: const ClayIcon(ClayIcons.delete),
              onTap: () => Navigator.of(sheet).pop('delete'),
            ),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case 'attend':
        await context.push('/classes/${item.id}/period/${period.id}');
      case 'edit':
        await _editPeriod(context, ref, period: period);
      case 'delete':
        await _remove(context, ref, period);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final canAttend =
        ref.can(PermissionModule.attendance, PermissionAction.add) || canEdit;
    final periods = ref.watch(_periodsProvider(item.id));
    return periods.when(
      loading: () => const ClayLoadingView(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة برنامج الدراسة'),
        onRetry: () => ref.invalidate(_periodsProvider(item.id)),
      ),
      data: (periods) => ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          Text(
            tr('أيام الدراسة من الأحد إلى الخميس، وعطلة: الجمعة والسبت.'),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
          const SizedBox(height: ClaySpacing.md),
          _TimetableCalendar(
            item: item,
            periods: periods,
            canEdit: canEdit,
            onAdd: (day, start, end) => showDialog<void>(
              context: context,
              builder: (_) => _PeriodDialog(
                item: item,
                weekday: day,
                startMinutes: start,
                endMinutes: end,
              ),
            ),
            onOpen: (period) => _periodActions(
              context,
              ref,
              period,
              canEdit: canEdit,
              canAttend: canAttend,
            ),
          ),
          const SizedBox(height: ClaySpacing.lg),
          _SessionChanges(item: item, canEdit: canEdit),
        ],
      ),
    );
  }
}

/// برنامج القسم كرزنامة أسبوعية: صف لكل يوم (الأحد…الخميس) وعمود لكل توقيت حصة، وفي الخانة
/// المادة والأستاذ بلون المادة. خانة فارغة تضيف حصة في ذلك اليوم والتوقيت، وخانة حصة تفتح أفعالها.
/// (شكل الرزنامة قابل للتعديل حين تصل صورة النموذج من صاحب المشروع.)
class _TimetableCalendar extends StatelessWidget {
  const _TimetableCalendar({
    required this.item,
    required this.periods,
    required this.canEdit,
    required this.onAdd,
    required this.onOpen,
  });

  final ClassItem item;
  final List<ClassPeriodItem> periods;
  final bool canEdit;
  final void Function(int weekday, int start, int end) onAdd;
  final ValueChanged<ClassPeriodItem> onOpen;

  static const double _dayWidth = 64;
  static const double _rowHeight = 90;

  /// عرض دقيقة واحدة: الحصة ذات الساعة مربع عرضه 90، وذات الساعتين ضعفه.
  static const double pxPerMinute = 1.5;
  static const double _gap = 6;

  /// ألوان المواد: لون ثابت لكل مادة بترتيبها في البرنامج.
  static const List<Color> _subjectColors = [
    Color(0xFF12B981),
    Color(0xFFEF4444),
    Color(0xFF3B82F6),
    Color(0xFFF59E0B),
    Color(0xFF8B5CF6),
    Color(0xFF0EA5A4),
    Color(0xFFEC4899),
    Color(0xFF64748B),
    Color(0xFFD97706),
    Color(0xFF1D4ED8),
  ];

  /// بداية اليوم ونهايته في الرزنامة بساعات كاملة: من أول حصة إلى آخرها، أو 08:00–15:00 إن خلا البرنامج.
  static (int, int) rangeOf(List<ClassPeriodItem> periods) {
    if (periods.isEmpty) return (480, 900);
    var first = periods.first.startMinutes;
    var last = periods.first.endMinutes;
    for (final period in periods) {
      if (period.startMinutes < first) first = period.startMinutes;
      if (period.endMinutes > last) last = period.endMinutes;
    }
    final from = (first ~/ 60) * 60;
    final to = ((last + 59) ~/ 60) * 60;
    return (from, to < from + 60 ? from + 60 : to);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final (from, to) = rangeOf(periods);
    final width = (to - from) * pxPerMinute;
    double x(int minutes) => (minutes - from) * pxPerMinute;
    final colorOf = <String, Color>{};
    for (final period in periods) {
      colorOf.putIfAbsent(
        period.row.subjectId,
        () => _subjectColors[colorOf.length % _subjectColors.length],
      );
    }

    Widget square({
      required Key key,
      required double left,
      required double length,
      required Color color,
      required Widget child,
      VoidCallback? onTap,
    }) => PositionedDirectional(
      key: key,
      start: left + _gap / 2,
      top: _gap / 2,
      width: length - _gap,
      height: _rowHeight - _gap,
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ClayRadius.lg),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(ClaySpacing.xs),
            child: Center(child: child),
          ),
        ),
      ),
    );

    final header = Row(
      children: [
        const SizedBox(width: _dayWidth),
        SizedBox(
          width: width,
          height: 18,
          child: Stack(
            children: [
              for (var hour = from; hour < to; hour += 60)
                PositionedDirectional(
                  start: x(hour),
                  width: 60 * pxPerMinute,
                  child: Text(
                    DateKey.formatMinutes(hour),
                    textAlign: TextAlign.center,
                    style: text.labelSmall!.copyWith(color: p.textMuted),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    final rows = [
      for (final day in ClassService.studyWeekdays)
        Builder(
          builder: (context) {
            final ofDay = periods.where((x) => x.weekday == day).toList()
              ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
            final free = [
              for (var hour = from; hour < to; hour += 60)
                if (!ofDay.any(
                  (x) => x.startMinutes < hour + 60 && x.endMinutes > hour,
                ))
                  hour,
            ];
            return Row(
              children: [
                SizedBox(
                  width: _dayWidth,
                  height: _rowHeight,
                  child: Center(
                    child: Semantics(
                      header: true,
                      child: Text(trWeekday(day), style: text.titleSmall),
                    ),
                  ),
                ),
                SizedBox(
                  width: width,
                  height: _rowHeight,
                  child: Stack(
                    children: [
                      for (final hour in free)
                        square(
                          key: Key('timetable-empty-$day-$hour'),
                          left: x(hour),
                          length: 60 * pxPerMinute,
                          color: p.textMuted.withValues(alpha: 0.08),
                          onTap: canEdit
                              ? () => onAdd(day, hour, hour + 60)
                              : null,
                          child: canEdit
                              ? ClayIcon(
                                  ClayIcons.add,
                                  size: 18,
                                  color: p.textMuted.withValues(alpha: 0.45),
                                  semanticLabel: tr('إضافة حصة يوم {0} {1}', [
                                    trWeekday(day),
                                    DateKey.formatMinutes(hour),
                                  ]),
                                )
                              : const SizedBox.shrink(),
                        ),
                      for (final period in ofDay)
                        square(
                          key: Key('timetable-period-${period.id}'),
                          left: x(period.startMinutes),
                          length:
                              (period.endMinutes - period.startMinutes) *
                              pxPerMinute,
                          color: colorOf[period.row.subjectId]!,
                          onTap: () => onOpen(period),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                period.subjectName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: text.labelLarge!.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                period.teacherName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.labelSmall!.copyWith(
                                  color: Colors.white.withValues(alpha: 0.9),
                                ),
                              ),
                              Text(
                                '${DateKey.formatMinutes(period.startMinutes)}–'
                                '${DateKey.formatMinutes(period.endMinutes)}'
                                '${period.roomName == null ? '' : ' · ${period.roomName}'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.labelSmall!.copyWith(
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(tr('رزنامة الأسبوع'), style: text.titleSmall),
              ),
            ),
            if (canEdit)
              TextButton.icon(
                key: const Key('timetable-add'),
                icon: const ClayIcon(ClayIcons.add),
                label: Text(tr('إضافة حصة')),
                onPressed: () =>
                    onAdd(ClassService.studyWeekdays.first, 480, 540),
              ),
          ],
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayCard(
          flat: true,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(ClaySpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                const SizedBox(height: ClaySpacing.xs),
                ...rows,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// إضافة حصة أسبوعية أو تعديلها، مع رسالة التعارض إن وُجد.
/// الحصص التعويضية والملغاة القادمة للقسم، وإضافة حصة تعويضية.
class _SessionChanges extends ConsumerWidget {
  const _SessionChanges({required this.item, required this.canEdit});

  final ClassItem item;
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final from = DateKey.of(DateTime.now().subtract(const Duration(days: 7)));
    final changes =
        ref.watch(_changesProvider((classId: item.id, from: from))).value ??
        const <ClassSessionRow>[];
    final subjects = {
      for (final subject
          in ref.watch(subjectsProvider).value ?? const <SubjectItem>[])
        subject.id: subject.name,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(tr('حصص تعويضية وملغاة'), style: text.titleSmall),
              ),
            ),
            if (canEdit)
              TextButton.icon(
                key: const Key('class-add-makeup'),
                icon: const ClayIcon(ClayIcons.add),
                label: Text(tr('حصة تعويضية')),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      _PeriodDialog(item: item, weekday: 7, makeup: true),
                ),
              ),
          ],
        ),
        if (changes.isEmpty)
          Text(
            tr('إلغاء حصة يكون من شاشة حضورها، ويُخبَر الأولياء برسالة.'),
            style: text.bodySmall,
          ),
        for (final session in changes)
          Padding(
            padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
            child: ClayListTile(
              title:
                  '${session.date} · ${DateKey.formatMinutes(session.startMinutes)}'
                  '–${DateKey.formatMinutes(session.endMinutes)}',
              subtitle: subjects[session.subjectId],
              onTap: () =>
                  context.push('/classes/${item.id}/session/${session.id}'),
              trailing: [
                ClayBadge(
                  label: session.status == 'cancelled'
                      ? tr('ملغاة')
                      : tr('تعويضية'),
                  tone: session.status == 'cancelled'
                      ? ClayTone.danger
                      : ClayTone.info,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

final _changesProvider = StreamProvider.autoDispose
    .family<List<ClassSessionRow>, ({String classId, String from})>(
      (ref, key) => ref
          .watch(classAttendanceServiceProvider)
          .watchChanges(key.classId, key.from),
    );

final _sessionProvider = StreamProvider.autoDispose
    .family<ClassSessionRow?, String>(
      (ref, id) => ref.watch(classAttendanceServiceProvider).watchSession(id),
    );

class _PeriodDialog extends ConsumerStatefulWidget {
  const _PeriodDialog({
    required this.item,
    required this.weekday,
    this.initial,
    this.makeup = false,
    this.startMinutes = 480,
    this.endMinutes = 540,
  });

  final ClassItem item;
  final int weekday;

  /// وقت حصة جديدة (من خانة فارغة في الرزنامة)؛ الافتراضي 08:00–09:00.
  final int startMinutes;
  final int endMinutes;
  final ClassPeriodItem? initial;

  /// حصة تعويضية بتاريخ (لا خانة أسبوعية).
  final bool makeup;

  @override
  ConsumerState<_PeriodDialog> createState() => _PeriodDialogState();
}

class _PeriodDialogState extends ConsumerState<_PeriodDialog> {
  late int _weekday = widget.initial?.weekday ?? widget.weekday;
  late int _start = widget.initial?.startMinutes ?? widget.startMinutes;
  late int _end = widget.initial?.endMinutes ?? widget.endMinutes;
  late String? _subjectId = widget.initial?.row.subjectId;
  late String? _teacherId = widget.initial?.row.teacherId;
  late String? _roomId = widget.initial?.row.roomId;
  String _date = _nextStudyDay(DateKey.of(DateTime.now()));

  /// أقرب يوم دراسة (الجمعة والسبت عطلة).
  static String _nextStudyDay(String date) {
    var key = date;
    while (!ClassService.studyWeekdays.contains(DateKey.weekday(key))) {
      key = DateKey.next(key);
    }
    return key;
  }

  Map<String, String> _errors = const {};
  bool _saving = false;

  Future<void> _pickDate() async {
    final picked = await showClayDatePicker(
      context,
      title: tr('تاريخ الحصة التعويضية'),
      initial: DateKey.parse(_date),
    );
    if (picked != null) setState(() => _date = DateKey.of(picked));
  }

  Future<void> _pickTime({required bool start}) async {
    final picked = await showClayTimePicker(
      context,
      title: start ? tr('بداية الحصة') : tr('نهاية الحصة'),
      initial: start ? _start : _end,
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        final length = _end - _start;
        _start = picked;
        _end = (picked + (length > 0 ? length : 60)).clamp(0, 24 * 60);
      } else {
        _end = picked;
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(classServiceProvider);
    try {
      final initial = widget.initial;
      if (widget.makeup) {
        await ref
            .read(classAttendanceServiceProvider)
            .addMakeup(
              classId: widget.item.id,
              date: _date,
              startMinutes: _start,
              endMinutes: _end,
              subjectId: _subjectId ?? '',
              teacherId: _teacherId ?? '',
            );
      } else if (initial == null) {
        await service.addPeriod(
          classId: widget.item.id,
          weekday: _weekday,
          startMinutes: _start,
          endMinutes: _end,
          subjectId: _subjectId ?? '',
          teacherId: _teacherId ?? '',
          roomId: _roomId,
        );
      } else {
        await service.updatePeriod(
          initial.id,
          weekday: _weekday,
          startMinutes: _start,
          endMinutes: _end,
          subjectId: _subjectId ?? '',
          teacherId: _teacherId ?? '',
          roomId: _roomId,
        );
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
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final subjects = [
      for (final subject
          in ref.watch(subjectsProvider).value ?? const <SubjectItem>[])
        if (subject.subject.levelId == null ||
            subject.subject.levelId == widget.item.row.levelId)
          subject,
    ];
    // الأستاذ يُختار من أساتذة المادة المختارة فقط (ويبقى أستاذ الحصة المحفوظ ظاهراً عند تعديلها).
    final subjectId = _subjectId;
    final subjectTeachers = subjectId == null
        ? const <TeacherRow>[]
        : ref.watch(subjectTeachersProvider(subjectId)).value ??
              const <TeacherRow>[];
    final allTeachers =
        ref.watch(teachersProvider).value ?? const <TeacherItem>[];
    final teachers = [
      ...subjectTeachers,
      for (final teacher in allTeachers)
        if (teacher.id == _teacherId &&
            !subjectTeachers.any((t) => t.id == teacher.id))
          teacher.teacher,
    ];
    final rooms = ref.watch(roomsProvider).value ?? const <RoomRow>[];
    final timeError = _errors['time'];
    return ClayDialog(
      title: widget.makeup
          ? tr('حصة تعويضية')
          : widget.initial == null
          ? tr('إضافة حصة')
          : tr('تعديل الحصة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.makeup) ...[
            ClayButton(
              key: const Key('makeup-date'),
              label: '${trWeekday(DateKey.weekday(_date))} $_date',
              kind: ClayButtonKind.secondary,
              onPressed: _pickDate,
            ),
            if (_errors['date'] != null)
              Text(
                _errors['date']!,
                style: Theme.of(context).textTheme.bodySmall!
                    .copyWith(color: context.palette.status.danger),
              ),
          ] else
            ClayDropdown<int>(
              label: tr('اليوم'),
              value: _weekday,
              searchable: false,
              error: _errors['weekday'],
              options: [
                for (final day in ClassService.studyWeekdays)
                  ClayOption(value: day, label: trWeekday(day)),
              ],
              onChanged: (value) =>
                  setState(() => _weekday = value ?? _weekday),
            ),
          const SizedBox(height: ClaySpacing.md),
          Row(
            children: [
              Expanded(
                child: ClayButton(
                  key: const Key('period-start'),
                  label: tr('من {0}', [DateKey.formatMinutes(_start)]),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pickTime(start: true),
                ),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: ClayButton(
                  key: const Key('period-end'),
                  label: tr('إلى {0}', [DateKey.formatMinutes(_end)]),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pickTime(start: false),
                ),
              ),
            ],
          ),
          if (timeError != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  timeError,
                  style: text.bodySmall!.copyWith(color: p.status.danger),
                ),
              ),
            ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String>(
            label: tr('المادة'),
            value: _subjectId,
            error: _errors['subject'],
            options: [
              for (final subject in subjects)
                ClayOption(value: subject.id, label: subject.name),
            ],
            onChanged: (value) => setState(() {
              if (value != _subjectId) _teacherId = null;
              _subjectId = value;
            }),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String>(
            key: const Key('period-teacher'),
            label: tr('الأستاذ'),
            hint: subjectId == null
                ? tr('اختر المادة أولاً')
                : teachers.isEmpty
                ? tr('لا أستاذ يدرّس هذه المادة')
                : tr('اختر الأستاذ'),
            value: _teacherId,
            error: _errors['teacher'],
            options: [
              for (final teacher in teachers)
                ClayOption(value: teacher.id, label: teacher.name),
            ],
            onChanged: (value) => setState(() => _teacherId = value),
          ),
          if (!widget.makeup) ...[
            const SizedBox(height: ClaySpacing.md),
            ClayDropdown<String?>(
              label: tr('القاعة'),
              value: _roomId,
              options: [
                ClayOption(
                  value: null,
                  label: widget.item.roomName == null
                      ? tr('بلا قاعة')
                      : tr('قاعة القسم ({0})', [widget.item.roomName]),
                ),
                for (final room in rooms)
                  ClayOption(value: room.id, label: room.name),
              ],
              onChanged: (value) => setState(() => _roomId = value),
            ),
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

/// تلاميذ القسم مع غياباتهم وحال رسومهم.
class _StudentsTab extends ConsumerWidget {
  const _StudentsTab({required this.item});

  final ClassItem item;

  /// إضافة تلاميذ مسجَّلين إلى القسم: أي عدد دفعة واحدة، ببحث وسنة و«تحديد الكل».
  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final members = {
      for (final s in await ref.read(_studentsProvider(item.id).future))
        s.studentId,
    };
    if (!context.mounted) return;
    final picked = await pickExistingStudents(
      context,
      title: tr('إضافة تلميذ إلى {0}', [item.fullName]),
      exclude: members,
      emptyMessage: 'كل التلاميذ المسجَّلين في هذا القسم أصلاً',
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;
    try {
      final result = await withAddingProgress(
        context,
        picked.length,
        () => ref.read(classServiceProvider).addStudents(item.id, [
          for (final s in picked) s.id,
        ]),
      );
      if (context.mounted) _say(context, _addedMessage(result, picked));
    } on ValidationException catch (e) {
      if (context.mounted) _say(context, e.toString());
    }
  }

  static String _addedMessage(
    ExistingStudentsResult result,
    List<StudentListItem> picked,
  ) {
    final count = result.added.length;
    final added = switch (count) {
      0 => tr('لم يُضَف أحد'),
      1 => tr('أُضيف {0} إلى القسم', [
        picked.firstWhere((s) => s.id == result.added.single).fullName,
      ]),
      2 => tr('أُضيف تلميذان إلى القسم'),
      <= 10 => tr('أُضيف {0} تلاميذ إلى القسم', [count]),
      _ => tr('أُضيف {0} تلميذاً إلى القسم', [count]),
    };
    if (result.skipped.isEmpty) return added;
    return tr('{0}. تعذّرت إضافة: {1}', [
      added,
      skippedStudents(result, picked),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final absences = ref.watch(_absencesProvider(item.id)).value ?? const {};
    final fees = ref.watch(_feeStatusProvider(item.id)).value ?? const {};
    final students = ref.watch(_studentsProvider(item.id));
    final list = ClayListPage<ClassStudentItem>(
      title: tr('التلاميذ'),
      embedded: true,
      data: students,
      emptyTitle: tr('لا تلاميذ في القسم بعد'),
      emptyMessage: tr('أضف تلاميذ القسم ليظهروا في الحضور والرسوم'),
      searchHint: tr('ابحث عن تلميذ'),
      matches: (student, query) =>
          student.name.contains(query) || student.parentPhone.contains(query),
      onRetry: () => ref.invalidate(_studentsProvider(item.id)),
      addLabel: tr('إضافة تلميذ'),
      onAdd: canAdd ? () => _add(context, ref) : null,
      itemBuilder: (context, student) {
        final status = fees[student.studentId];
        final absent = absences[student.studentId] ?? 0;
        return ClayListTile(
          leading: ClayAvatar(name: student.name),
          title: student.name,
          subtitle: absent == 0
              ? tr('لا غيابات')
              : tr('الغيابات: {0}', [absent]),
          onTap: () => showClayBottomSheet<void>(
            context,
            title: student.name,
            builder: (_) => _StudentAccount(item: item, student: student),
          ),
          trailing: [
            ClayBadge(
              label: (status?.state ?? ClassFeeState.none).label,
              tone: _feeTone(status?.state ?? ClassFeeState.none),
            ),
          ],
        );
      },
    );
    final roster = students.value ?? const <ClassStudentItem>[];
    if (!canAdd || roster.isEmpty) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ClaySpacing.lg,
            ClaySpacing.md,
            ClaySpacing.lg,
            0,
          ),
          child: ClayButton(
            key: const Key('class-generate-fees'),
            label: tr('توليد رسوم القسم'),
            icon: ClayIcons.payments,
            kind: ClayButtonKind.secondary,
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _GenerateFeesDialog(item: item, students: roster),
            ),
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}

/// مولّد رسوم القسم (§4.12): يقسم السنة إلى فترات بحسب جدول القسم لكل تلميذ
/// محدد، مع تخفيض لكل تلميذ، ويعرض معاينة قبل الحفظ ويتخطى المسجل من قبل.
class _GenerateFeesDialog extends ConsumerStatefulWidget {
  const _GenerateFeesDialog({required this.item, required this.students});

  final ClassItem item;
  final List<ClassStudentItem> students;

  @override
  ConsumerState<_GenerateFeesDialog> createState() =>
      _GenerateFeesDialogState();
}

class _GenerateFeesDialogState extends ConsumerState<_GenerateFeesDialog> {
  late ClassFeeSchedule _schedule = ClassFeeSchedule.fromCode(
    widget.item.row.feeSchedule,
  );
  late final _amount = TextEditingController(
    text: widget.item.row.monthlyFee > 0 ? '${widget.item.row.monthlyFee}' : '',
  );
  final _installments = TextEditingController(text: '3');
  late String _from = _defaultFrom();
  late String _to = _defaultTo(_from);
  late final Set<String> _selected = {
    for (final s in widget.students) s.studentId,
  };
  final Map<String, ClassFeeDiscount> _discounts = {};
  List<ClassFeePlanRow>? _plan;
  Map<String, String> _errors = const {};
  bool _busy = false;

  static String _defaultFrom() {
    final now = DateTime.now();
    return DateKey.of(DateTime(now.year, now.month));
  }

  /// آخر جوان من السنة الدراسية التي تبدأ فيها الفترة.
  static String _defaultTo(String from) {
    final start = DateKey.parse(from);
    final year = start.month >= 7 ? start.year + 1 : start.year;
    return DateKey.of(DateTime(year, 6, 30));
  }

  @override
  void dispose() {
    _amount.dispose();
    _installments.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool from}) async {
    final picked = await showClayDatePicker(
      context,
      title: from ? tr('بداية السنة') : tr('نهاية السنة'),
      initial: DateKey.parse(from ? _from : _to),
    );
    if (picked == null) return;
    setState(() {
      _plan = null;
      if (from) {
        _from = DateKey.of(picked);
      } else {
        _to = DateKey.of(picked);
      }
    });
  }

  Future<void> _editDiscount(ClassStudentItem student) async {
    final current = _discounts[student.studentId] ?? ClassFeeDiscount.none;
    final picked = await showDialog<ClassFeeDiscount>(
      context: context,
      builder: (_) => _DiscountDialog(name: student.name, initial: current),
    );
    if (picked == null) return;
    setState(() {
      _plan = null;
      if (picked.type == DiscountType.none) {
        _discounts.remove(student.studentId);
      } else {
        _discounts[student.studentId] = picked;
      }
    });
  }

  Future<void> _preview() async {
    final amount = Num.tryParse(_amount.text);
    if (amount == null) {
      setState(() => _errors = {'amount': tr('أدخل المبلغ')});
      return;
    }
    if (_selected.isEmpty) {
      setState(
        () => _errors = {'students': tr('اختر تلميذاً واحداً على الأقل')},
      );
      return;
    }
    setState(() {
      _busy = true;
      _errors = const {};
    });
    try {
      final slots = ClassFeeService.planSlots(
        schedule: _schedule,
        fromDate: _from,
        toDate: _to,
        amount: amount,
        installments: Num.tryParse(_installments.text) ?? 1,
      );
      final plan = await ref
          .read(classFeeServiceProvider)
          .previewGeneration(
            classId: widget.item.id,
            studentIds: [
              for (final s in widget.students)
                if (_selected.contains(s.studentId)) s.studentId,
            ],
            slots: slots,
            discounts: _discounts,
          );
      if (mounted) setState(() => _plan = plan);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    setState(() => _busy = true);
    try {
      final created = await ref
          .read(classFeeServiceProvider)
          .generate(widget.item.id, plan);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('سُجّلت {0} فترة رسوم', [created]))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _studentRow(ClassStudentItem student) {
    return Row(
      children: [
        ClayCheckbox(
          value: _selected.contains(student.studentId),
          semanticLabel: student.name,
          onChanged: (on) => setState(() {
            _plan = null;
            on
                ? _selected.add(student.studentId)
                : _selected.remove(student.studentId);
          }),
        ),
        const SizedBox(width: ClaySpacing.sm),
        Expanded(child: Text(student.name)),
        TextButton(
          onPressed: () => _editDiscount(student),
          child: Text(_discounts[student.studentId]?.label ?? tr('تخفيض')),
        ),
      ],
    );
  }

  Widget _previewView(BuildContext context, List<ClassFeePlanRow> plan) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final created = plan.where((r) => !r.skipped).toList();
    final skipped = plan.length - created.length;
    final total = created.fold<int>(0, (sum, r) => sum + r.due);
    final slots = {for (final r in plan) r.slot};
    return Column(
      key: const Key('class-fee-preview'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('ستُسجَّل {0} فترة بمجموع {1}', [
            created.length,
            Money.format(total),
          ]),
          style: text.titleSmall,
        ),
        if (skipped > 0)
          Text(
            tr('تُتخطى {0} فترة مسجلة من قبل', [skipped]),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
        const SizedBox(height: ClaySpacing.sm),
        for (final slot in slots)
          Text(
            '${slot.fromDate} ← ${slot.toDate}: ${Money.format(slot.amount)}',
            style: text.bodySmall,
          ),
        if (_discounts.isNotEmpty) ...[
          const SizedBox(height: ClaySpacing.sm),
          for (final s in widget.students)
            if (_selected.contains(s.studentId) &&
                _discounts[s.studentId] != null)
              Text(
                '${s.name}: ${_discounts[s.studentId]!.label}',
                style: text.bodySmall,
              ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final plan = _plan;
    final dateError = _errors['fromDate'] ?? _errors['toDate'];
    return ClayDialog(
      title: tr('توليد رسوم {0}', [widget.item.fullName]),
      content: plan != null
          ? _previewView(context, plan)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClayDropdown<ClassFeeSchedule>(
                  label: tr('جدول الرسوم'),
                  value: _schedule,
                  searchable: false,
                  options: [
                    for (final schedule in ClassFeeSchedule.values)
                      ClayOption(value: schedule, label: schedule.label),
                  ],
                  onChanged: (value) => setState(
                    () => _schedule = value ?? ClassFeeSchedule.monthly,
                  ),
                ),
                const SizedBox(height: ClaySpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: ClayButton(
                        label: tr('من {0}', [_from]),
                        kind: ClayButtonKind.secondary,
                        onPressed: () => _pick(from: true),
                      ),
                    ),
                    const SizedBox(width: ClaySpacing.sm),
                    Expanded(
                      child: ClayButton(
                        label: tr('إلى {0}', [_to]),
                        kind: ClayButtonKind.secondary,
                        onPressed: () => _pick(from: false),
                      ),
                    ),
                  ],
                ),
                if (dateError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.sm),
                    child: Text(
                      dateError,
                      style: text.bodySmall!.copyWith(color: p.status.danger),
                    ),
                  ),
                const SizedBox(height: ClaySpacing.md),
                ClayTextField(
                  key: const Key('class-generate-amount'),
                  controller: _amount,
                  label: '${_feeLabel(_schedule)} (${Money.currency})',
                  keyboardType: TextInputType.number,
                  textDirection: TextDirection.ltr,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  error: _errors['amount'],
                ),
                if (_schedule == ClassFeeSchedule.yearly) ...[
                  const SizedBox(height: ClaySpacing.md),
                  ClayTextField(
                    controller: _installments,
                    label: tr('عدد الأقساط'),
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ],
                const SizedBox(height: ClaySpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('التلاميذ ({0} من {1})', [
                          _selected.length,
                          widget.students.length,
                        ]),
                        style: text.titleSmall,
                      ),
                    ),
                    TextButton(
                      key: const Key('class-generate-toggle-all'),
                      onPressed: () => setState(() {
                        _plan = null;
                        if (_selected.isEmpty) {
                          _selected.addAll([
                            for (final s in widget.students) s.studentId,
                          ]);
                        } else {
                          _selected.clear();
                        }
                      }),
                      child: Text(
                        _selected.isEmpty
                            ? tr('تحديد الكل')
                            : tr('إلغاء التحديد'),
                      ),
                    ),
                  ],
                ),
                if (_errors['students'] != null)
                  Text(
                    _errors['students']!,
                    style: text.bodySmall!.copyWith(color: p.status.danger),
                  ),
                BoundedList(
                  count: widget.students.length,
                  itemBuilder: (_, i) => _studentRow(widget.students[i]),
                ),
              ],
            ),
      actions: [
        if (plan == null)
          ClayButton(
            key: const Key('class-generate-preview'),
            label: tr('معاينة'),
            loading: _busy,
            onPressed: _preview,
          )
        else ...[
          ClayButton(
            key: const Key('class-generate-save'),
            label: tr('حفظ'),
            loading: _busy,
            onPressed: plan.any((r) => !r.skipped) ? _save : null,
          ),
          ClayButton(
            label: tr('رجوع'),
            kind: ClayButtonKind.secondary,
            onPressed: () => setState(() => _plan = null),
          ),
        ],
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// تخفيض تلميذ واحد عند التوليد.
class _DiscountDialog extends StatefulWidget {
  const _DiscountDialog({required this.name, required this.initial});

  final String name;
  final ClassFeeDiscount initial;

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  late DiscountType _type = widget.initial.type;
  late final _value = TextEditingController(
    text: widget.initial.value > 0 ? '${widget.initial.value}' : '',
  );
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _submit() {
    final discount = ClassFeeDiscount(_type, Num.tryParse(_value.text) ?? 0);
    try {
      discount.check();
      Navigator.of(context).pop(discount);
    } on ValidationException catch (e) {
      setState(() => _error = e.errors['discount']);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('تخفيض {0}', [widget.name]),
      content: _DiscountFields(
        type: _type,
        value: _value,
        error: _error,
        onType: (type) => setState(() => _type = type),
      ),
      actions: [
        ClayButton(label: tr('حفظ'), onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// حساب التلميذ في القسم: فترات الرسوم ودفعاتها، وإخراجه من القسم.
class _StudentAccount extends ConsumerWidget {
  const _StudentAccount({required this.item, required this.student});

  final ClassItem item;
  final ClassStudentItem student;

  _AccountKey get _key => (classId: item.id, studentId: student.studentId);

  Future<void> _addFee(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => _FeeDialog(item: item, studentId: student.studentId),
  );

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    ClassFeeItem fee,
  ) async {
    final amount = await showDialog<int>(
      context: context,
      builder: (_) => _PayDialog(remaining: fee.remaining),
    );
    if (amount == null || !context.mounted) return;
    final service = ref.read(classFeeServiceProvider);
    String? receipt;
    final done = await _run(context, () async {
      receipt = await service.pay(fee.fee.id, amount);
      return receipt;
    });
    if (!done || !context.mounted) return;
    _say(context, tr('سُجّل الدفع بالوصل {0}', [receipt]));
    final payments = await service.watchPayments(fee.fee.id).first;
    final payment = payments.where((p) => p.receiptNumber == receipt);
    if (payment.isEmpty || !context.mounted) return;
    await _printClassReceipt(
      context,
      ref,
      item: item,
      studentName: student.name,
      fee: fee.fee,
      payment: payment.first,
      payments: payments,
    );
  }

  Future<void> _showPayments(
    BuildContext context,
    WidgetRef ref,
    ClassFeeItem fee,
  ) async {
    final payments = await ref
        .read(classFeeServiceProvider)
        .watchPayments(fee.fee.id)
        .first;
    if (!context.mounted) return;
    await showClayBottomSheet<void>(
      context,
      title: tr('وصولات {0} ← {1}', [fee.fee.fromDate, fee.fee.toDate]),
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (payments.isEmpty) Text(tr('لا دفعات بعد')),
          for (final payment in payments)
            ClayListTile(
              title: payment.receiptNumber,
              subtitle:
                  '${Money.format(payment.amount)} · '
                  '${paymentDateText(payment.paidAt)}',
              trailing: [
                IconButton(
                  tooltip: tr('طباعة الوصل'),
                  icon: const ClayIcon(ClayIcons.print),
                  onPressed: () => _printClassReceipt(
                    sheetContext,
                    ref,
                    item: item,
                    studentName: student.name,
                    fee: fee.fee,
                    payment: payment,
                    payments: payments,
                  ),
                ),
                if (ref.can(PermissionModule.classes, PermissionAction.delete))
                  IconButton(
                    tooltip: tr('حذف الدفعة'),
                    icon: const ClayIcon(ClayIcons.delete),
                    onPressed: () => _deletePayment(sheetContext, ref, payment),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _deletePayment(
    BuildContext sheet,
    WidgetRef ref,
    ClassFeePaymentRow payment,
  ) async {
    final ok = await confirmWithPassword(
      sheet,
      title: tr('حذف الدفعة'),
      message: tr('حذف دفعة {0} ({1}، وصل {2})؟ يبقى رقم الوصل محجوزاً.', [
        student.name,
        Money.format(payment.amount),
        payment.receiptNumber,
      ]),
      confirmLabel: tr('حذف'),
    );
    if (!ok) return;
    await ref.read(classFeeServiceProvider).deletePayment(payment.id);
    if (sheet.mounted) Navigator.of(sheet).pop();
  }

  Future<void> _deleteFee(
    BuildContext context,
    WidgetRef ref,
    ClassFeeItem fee,
  ) async {
    final ok = await confirmWithPassword(
      context,
      title: tr('حذف الرسوم'),
      message: tr('رسوم {0} من {1} إلى {2}: {3}. لا يبقى منها شيء عليه.', [
        student.name,
        fee.fee.fromDate,
        fee.fee.toDate,
        Money.format(fee.due),
      ]),
      confirmLabel: tr('حذف'),
    );
    if (!ok || !context.mounted) return;
    await _run(
      context,
      () => ref.read(classFeeServiceProvider).deleteFeePeriod(fee.fee.id),
    );
  }

  Future<void> _removeFromClass(BuildContext context, WidgetRef ref) async {
    final ok = await showClayConfirm(
      context,
      title: tr('إخراج التلميذ من القسم'),
      message: tr('سيخرج {0} من {1}، ويبقى حضوره ورسومه في السجل.', [
        student.name,
        item.fullName,
      ]),
      confirmLabel: tr('إخراج'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await ref
        .read(classServiceProvider)
        .removeStudent(item.id, student.studentId);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.classes,
      PermissionAction.delete,
    );
    final grace = ref.watch(classFeeGraceDaysProvider);
    final today = ref.read(classFeeServiceProvider).today;
    final fees = ref.watch(_accountProvider(_key)).value ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('الرسوم'), style: text.titleSmall),
        const SizedBox(height: ClaySpacing.sm),
        if (fees.isEmpty)
          Text(
            tr('لا رسوم مسجلة بعد'),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
        for (final fee in fees)
          ClayListTile(
            title: '${fee.fee.fromDate} ← ${fee.fee.toDate}',
            subtitle: [
              Money.format(fee.due),
              if (_discountOf(fee.fee).label.isNotEmpty)
                _discountOf(fee.fee).label,
              tr('دُفع {0}', [Money.format(fee.paid)]),
            ].join(' · '),
            onTap: fee.paid > 0 ? () => _showPayments(context, ref, fee) : null,
            trailing: [
              ClayBadge(
                label: fee.state(today, grace).label,
                tone: _feeTone(fee.state(today, grace)),
              ),
              if (canAdd && fee.remaining > 0)
                IconButton(
                  tooltip: tr('دفع'),
                  icon: const ClayIcon(ClayIcons.payments),
                  onPressed: () => _pay(context, ref, fee),
                ),
              // ما دُفع منه تُحذف دفعاته أولاً من وصولاته.
              if (canDelete && fee.paid == 0)
                IconButton(
                  tooltip: tr('حذف الرسوم'),
                  icon: const ClayIcon(ClayIcons.delete),
                  onPressed: () => _deleteFee(context, ref, fee),
                ),
            ],
          ),
        const SizedBox(height: ClaySpacing.md),
        if (fees.isNotEmpty) ...[
          ClayButton(
            key: const Key('class-fee-statement'),
            label: tr('طباعة كشف الحساب'),
            icon: ClayIcons.print,
            kind: ClayButtonKind.secondary,
            onPressed: () => _printStatement(
              context,
              ref,
              item: item,
              studentId: student.studentId,
              studentName: student.name,
            ),
          ),
          const SizedBox(height: ClaySpacing.sm),
        ],
        if (canAdd)
          ClayButton(
            label: tr('تسجيل رسوم'),
            icon: ClayIcons.add,
            kind: ClayButtonKind.secondary,
            onPressed: () => _addFee(context),
          ),
        if (canEdit) ...[
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: tr('إخراج من القسم'),
            kind: ClayButtonKind.secondary,
            onPressed: () => _removeFromClass(context, ref),
          ),
        ],
      ],
    );
  }
}

/// مبلغ دفعة من رسوم القسم (الباقي افتراضياً).
class _PayDialog extends StatefulWidget {
  const _PayDialog({required this.remaining});

  final int remaining;

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  late final _controller = TextEditingController(text: '${widget.remaining}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('دفع الرسوم'),
      content: ClayTextField(
        key: const Key('class-fee-amount'),
        controller: _controller,
        label: tr('المبلغ ({0})', [Money.currency]),
        helper: tr('الباقي {0}', [Money.format(widget.remaining)]),
        autofocus: true,
        keyboardType: TextInputType.number,
        textDirection: TextDirection.ltr,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      ),
      actions: [
        ClayButton(
          label: tr('تسجيل الدفع وطباعة الوصل'),
          ownerOnly: true,
          onPressed: () =>
              Navigator.of(context).pop(Num.tryParse(_controller.text) ?? 0),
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

/// تسجيل فترة رسوم: شهر يبدأ اليوم افتراضياً، بمبلغ رسوم القسم.
class _FeeDialog extends ConsumerStatefulWidget {
  const _FeeDialog({required this.item, required this.studentId});

  final ClassItem item;
  final String studentId;

  @override
  ConsumerState<_FeeDialog> createState() => _FeeDialogState();
}

class _FeeDialogState extends ConsumerState<_FeeDialog> {
  late final _amount = TextEditingController(
    text: widget.item.row.monthlyFee > 0 ? '${widget.item.row.monthlyFee}' : '',
  );
  late String _from = DateKey.of(DateTime.now());
  late String _to = _monthEnd(_from);
  DiscountType _discountType = DiscountType.none;
  final _discountValue = TextEditingController();
  Map<String, String> _errors = const {};
  bool _saving = false;

  /// اليوم الذي يسبق اليوم نفسه من الشهر التالي.
  static String _monthEnd(String from) {
    final start = DateKey.parse(from);
    final next = DateTime(start.year, start.month + 1, start.day);
    return DateKey.of(next.subtract(const Duration(days: 1)));
  }

  @override
  void dispose() {
    _amount.dispose();
    _discountValue.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool from}) async {
    final picked = await showClayDatePicker(
      context,
      title: from ? tr('بداية الفترة') : tr('نهاية الفترة'),
      initial: DateKey.parse(from ? _from : _to),
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = DateKey.of(picked);
        _to = _monthEnd(_from);
      } else {
        _to = DateKey.of(picked);
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final amount = Num.tryParse(_amount.text);
    if (amount == null) {
      setState(() => _errors = {'amount': tr('أدخل المبلغ')});
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
    });
    try {
      await ref
          .read(classFeeServiceProvider)
          .addFeePeriod(
            classId: widget.item.id,
            studentId: widget.studentId,
            fromDate: _from,
            toDate: _to,
            amount: amount,
            discount: ClassFeeDiscount(
              _discountType,
              Num.tryParse(_discountValue.text) ?? 0,
            ),
          );
      if (mounted) Navigator.of(context).pop();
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
    final dateError = _errors['fromDate'] ?? _errors['toDate'];
    return ClayDialog(
      title: tr('تسجيل رسوم'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ClayButton(
                  label: tr('من {0}', [_from]),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pick(from: true),
                ),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: ClayButton(
                  label: tr('إلى {0}', [_to]),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pick(from: false),
                ),
              ),
            ],
          ),
          if (dateError != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(
                dateError,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
            ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _amount,
            label: tr('المبلغ ({0})', [Money.currency]),
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: _errors['amount'],
          ),
          const SizedBox(height: ClaySpacing.md),
          _DiscountFields(
            type: _discountType,
            value: _discountValue,
            error: _errors['discount'],
            onType: (type) => setState(() => _discountType = type),
          ),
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

// ---------------------------------------------------------------------------
// حضور حصة قسم
// ---------------------------------------------------------------------------

class ClassAttendanceScreen extends ConsumerStatefulWidget {
  const ClassAttendanceScreen({
    required this.classId,
    this.periodId,
    this.sessionId,
    super.key,
  }) : assert(periodId != null || sessionId != null);

  final String classId;

  /// خانة أسبوعية (يُتنقل بين أسابيعها)، أو [sessionId] حصة بعينها (تعويضية).
  final String? periodId;
  final String? sessionId;

  @override
  ConsumerState<ClassAttendanceScreen> createState() =>
      _ClassAttendanceScreenState();
}

class _ClassAttendanceScreenState extends ConsumerState<ClassAttendanceScreen> {
  String? _date;
  late String? _sessionId = widget.sessionId;
  String? _error;

  /// آخر يوم (اليوم أو قبله) يوافق يوم الحصة.
  static String _lastDateOf(int weekday) {
    var day = DateTime.now();
    while (day.weekday != weekday) {
      day = day.subtract(const Duration(days: 1));
    }
    return DateKey.of(day);
  }

  Future<void> _open(String date) async {
    setState(() {
      _date = date;
      _sessionId = null;
      _error = null;
    });
    try {
      final id = await ref
          .read(classAttendanceServiceProvider)
          .sessionFor(widget.periodId!, date);
      if (mounted && _date == date) setState(() => _sessionId = id);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _shift(int days) {
    final date = DateKey.parse(_date!).add(Duration(days: days));
    _open(DateKey.of(date));
  }

  Future<void> _toggleCancel(ClassSessionRow session) async {
    final service = ref.read(classAttendanceServiceProvider);
    if (session.status == 'cancelled') {
      await _run(context, () => service.restoreSession(session.id));
      return;
    }
    final ok = await showClayConfirm(
      context,
      title: tr('إلغاء الحصة'),
      message: tr(
        'إلغاء حصة يوم {0}؟ لا تُحسب في الحضور ولا في أجر الأستاذ، ويُخبَر أولياء تلاميذ القسم برسالة.',
        [session.date],
      ),
      confirmLabel: tr('إلغاء الحصة'),
      danger: true,
    );
    if (ok && mounted) {
      await _run(context, () => service.cancelSession(session.id));
    }
  }

  Widget _body(ClassSessionRow? session) {
    if (_error != null) return ClayErrorView(message: _error!);
    if (_sessionId == null || session == null) return const ClayLoadingView();
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    return Column(
      children: [
        if (canEdit && session.closedAt == null)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
            ),
            child: ClayButton(
              key: const Key('class-session-cancel'),
              label: session.status == 'cancelled'
                  ? tr('استعادة الحصة')
                  : tr('إلغاء الحصة'),
              kind: ClayButtonKind.secondary,
              expand: true,
              onPressed: () => _toggleCancel(session),
            ),
          ),
        if (session.status != 'cancelled')
          _TeacherStatusBar(session: session, canEdit: canEdit),
        const SizedBox(height: ClaySpacing.sm),
        Expanded(
          child: session.status == 'cancelled'
              ? ClayEmptyView(
                  title: tr('الحصة ملغاة'),
                  message: tr('لا يُسجَّل فيها حضور'),
                  icon: ClayIcons.close,
                )
              : _Roster(sessionId: _sessionId!),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _sessionId == null
        ? null
        : ref.watch(_sessionProvider(_sessionId!)).value;
    if (widget.periodId == null) {
      final item = ref.watch(_classProvider(widget.classId)).value;
      final subjects = {
        for (final subject
            in ref.watch(subjectsProvider).value ?? const <SubjectItem>[])
          subject.id: subject.name,
      };
      return Scaffold(
        appBar: ClayAppBar(
          title: session == null
              ? tr('الحضور')
              : tr('حضور {0}{1}', [
                  subjects[session.subjectId] ?? '',
                  item == null ? '' : ' · ${item.fullName}',
                ]),
          showBack: true,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (session != null)
              Padding(
                padding: const EdgeInsets.all(ClaySpacing.sm),
                child: Text(
                  tr('حصة تعويضية {0} · {1}–{2}', [
                    session.date,
                    DateKey.formatMinutes(session.startMinutes),
                    DateKey.formatMinutes(session.endMinutes),
                  ]),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            Expanded(child: _body(session)),
          ],
        ),
      );
    }
    final periods = ref.watch(_periodsProvider(widget.classId)).value;
    final period = periods?.where((p) => p.id == widget.periodId).firstOrNull;
    final item = ref.watch(_classProvider(widget.classId)).value;
    if (period != null && _date == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _date == null) _open(_lastDateOf(period.weekday));
      });
    }
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: ClayAppBar(
        title: period == null
            ? tr('الحضور')
            : tr('حضور {0}{1}', [
                period.subjectName,
                item == null ? '' : ' · ${item.fullName}',
              ]),
        showBack: true,
      ),
      body: period == null
          ? const ClayLoadingView()
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(ClaySpacing.sm),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: tr('الأسبوع السابق'),
                        icon: const ClayIcon(Icons.chevron_right_outlined),
                        onPressed: _date == null ? null : () => _shift(-7),
                      ),
                      Expanded(
                        child: Text(
                          _date == null
                              ? ''
                              : '${trWeekday(period.weekday)} '
                                    '$_date · ${period.timeText}',
                          textAlign: TextAlign.center,
                          style: text.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('الأسبوع التالي'),
                        icon: const ClayIcon(Icons.chevron_left_outlined),
                        onPressed: _date == null ? null : () => _shift(7),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _body(session)),
              ],
            ),
    );
  }
}

/// حالة أستاذ الحصة (حاضر، متأخر، غائب، معذور، مستخلف) و«انعقدت الحصة»:
/// تُحسب منها أجرته في الأقسام.
class _TeacherStatusBar extends ConsumerWidget {
  const _TeacherStatusBar({required this.session, required this.canEdit});

  final ClassSessionRow session;
  final bool canEdit;

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    ClassTeacherStatus status,
  ) async {
    final service = ref.read(classAttendanceServiceProvider);
    var minutes = 0;
    String? substitute;
    if (status == ClassTeacherStatus.late) {
      final value = await showDialog<int>(
        context: context,
        builder: (_) => const _LateMinutesDialog(),
      );
      if (value == null) return;
      minutes = value;
    }
    if (status == ClassTeacherStatus.substitute) {
      if (!context.mounted) return;
      substitute = await showDialog<String>(
        context: context,
        builder: (_) => _SubstituteDialog(excludeId: session.teacherId),
      );
      if (substitute == null) return;
    }
    if (!context.mounted) return;
    await _run(
      context,
      () => service.setTeacherStatus(
        session.id,
        status,
        lateMinutes: minutes,
        substituteId: substitute,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final status = ClassTeacherStatus.of(session.teacherStatus);
    final teachers =
        ref.watch(teacherOptionsProvider).value ?? const <TeacherRow>[];
    final substitute = teachers
        .where((t) => t.id == session.substituteTeacherId)
        .firstOrNull
        ?.name;
    final detail = switch (status) {
      ClassTeacherStatus.late => tr('تأخر {0} دقيقة', [
        session.teacherLateMinutes,
      ]),
      ClassTeacherStatus.substitute => tr('استخلفه {0}', [
        substitute ?? 'أستاذ',
      ]),
      _ => null,
    };
    final editable = canEdit && session.closedAt == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ClaySpacing.screenPadding,
        ClaySpacing.sm,
        ClaySpacing.screenPadding,
        0,
      ),
      child: ClayCard(
        flat: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClayDropdown<ClassTeacherStatus>(
              key: const Key('class-teacher-status'),
              label: tr('الأستاذ في هذه الحصة'),
              value: status,
              searchable: false,
              options: [
                for (final item in ClassTeacherStatus.values)
                  ClayOption(value: item, label: item.label),
              ],
              onChanged: editable
                  ? (value) {
                      if (value != null && value != status) {
                        _change(context, ref, value);
                      }
                    }
                  : null,
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(top: ClaySpacing.xs),
                child: Text(
                  detail,
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              ),
            if (session.heldAt == null &&
                status == ClassTeacherStatus.scheduled &&
                editable) ...[
              const SizedBox(height: ClaySpacing.sm),
              ClayButton(
                key: const Key('class-session-held'),
                label: tr('انعقدت الحصة'),
                kind: ClayButtonKind.secondary,
                expand: true,
                onPressed: () => _run(
                  context,
                  () => ref
                      .read(classAttendanceServiceProvider)
                      .markHeld(session.id),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LateMinutesDialog extends StatefulWidget {
  const _LateMinutesDialog();

  @override
  State<_LateMinutesDialog> createState() => _LateMinutesDialogState();
}

class _LateMinutesDialogState extends State<_LateMinutesDialog> {
  final _minutes = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: tr('تأخر الأستاذ'),
      content: ClayTextField(
        key: const Key('class-teacher-late'),
        controller: _minutes,
        label: tr('دقائق التأخر'),
        error: _error,
        keyboardType: TextInputType.number,
        textDirection: TextDirection.ltr,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      ),
      actions: [
        ClayButton(
          label: tr('حفظ'),
          onPressed: () {
            final value = Num.tryParse(_minutes.text) ?? 0;
            if (value <= 0) {
              setState(() => _error = tr('اكتب دقائق التأخر'));
              return;
            }
            Navigator.of(context).pop(value);
          },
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

class _SubstituteDialog extends ConsumerStatefulWidget {
  const _SubstituteDialog({required this.excludeId});

  final String excludeId;

  @override
  ConsumerState<_SubstituteDialog> createState() => _SubstituteDialogState();
}

class _SubstituteDialogState extends ConsumerState<_SubstituteDialog> {
  String? _teacherId;

  @override
  Widget build(BuildContext context) {
    final teachers =
        ref.watch(teacherOptionsProvider).value ?? const <TeacherRow>[];
    return ClayDialog(
      title: tr('الأستاذ المستخلف'),
      content: ClayDropdown<String?>(
        key: const Key('class-substitute'),
        label: tr('من درّس الحصة؟'),
        value: _teacherId,
        options: [
          for (final teacher in teachers)
            if (teacher.id != widget.excludeId)
              ClayOption(value: teacher.id, label: teacher.name),
        ],
        onChanged: (value) => setState(() => _teacherId = value),
      ),
      actions: [
        ClayButton(
          label: tr('حفظ'),
          onPressed: _teacherId == null
              ? null
              : () => Navigator.of(context).pop(_teacherId),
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

class _Roster extends ConsumerWidget {
  const _Roster({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(classAttendanceServiceProvider);
    final roster = ref.watch(_rosterProvider(sessionId));
    return roster.when(
      loading: () => const ClayLoadingView(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة قائمة الحضور'),
        onRetry: () => ref.invalidate(_rosterProvider(sessionId)),
      ),
      data: (items) {
        if (items.isEmpty) {
          return ClayEmptyView(
            title: tr('لا تلاميذ في القسم في هذا اليوم'),
            icon: ClayIcons.students,
          );
        }
        final rest = items.where((item) => item.status == null).length;
        return Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final item = items[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(item.name),
                          const SizedBox(height: ClaySpacing.sm),
                          Wrap(
                            spacing: ClaySpacing.sm,
                            children: [
                              for (final status in AttendanceStatus.values)
                                ClayChip(
                                  label: status.label,
                                  selected: item.status == status,
                                  onTap: () => item.status == status
                                      ? service.clear(sessionId, item.studentId)
                                      : service.mark(
                                          sessionId,
                                          item.studentId,
                                          status,
                                        ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (rest > 0)
              Padding(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                child: ClayButton(
                  label: tr('الباقون ({0}) حاضرون', [rest]),
                  expand: true,
                  onPressed: () =>
                      service.markRest(sessionId, AttendanceStatus.present),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// المتأخرون في الرسوم
// ---------------------------------------------------------------------------

class LateClassFeesScreen extends ConsumerWidget {
  const LateClassFeesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grace = ref.watch(classFeeGraceDaysProvider);
    final canSms = ref.can(PermissionModule.sms, PermissionAction.add);
    Future<void> remind(List<LateClassFee> items) async {
      if (items.isEmpty) return;
      final ok = await showClayConfirm(
        context,
        title: tr('تذكير الأولياء'),
        message: items.length == 1
            ? tr('تُرسل رسالة تذكير بالمستحقات إلى وليّ {0}.', [
                items.single.studentName,
              ])
            : tr('تُرسل رسالة تذكير بالمستحقات إلى أولياء {0} تلميذاً.', [
                items.length,
              ]),
        confirmLabel: tr('إرسال التذكير'),
      );
      if (!ok || !context.mounted) return;
      final runtime = ref.read(runtimeProvider);
      final queued = await SmsEventService(
        runtime.db,
        runtime.writer,
      ).classFeeReminders(items, date: DateKey.of(DateTime.now()));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              queued == 0
                  ? tr(
                      'لم تُضف رسائل: ذُكّروا اليوم أو أرقامهم غير صالحة أو التذكير موقوف',
                    )
                  : tr('أُضيفت {0} رسالة إلى طابور الإرسال', [queued]),
            ),
          ),
        );
      }
    }

    final all = ref.watch(lateClassFeesProvider).value ?? const [];
    return ClayListPage<LateClassFee>(
      title: tr('المتأخرون في رسوم الأقسام'),
      actions: [
        if (canSms && all.isNotEmpty)
          IconButton(
            key: const Key('class-late-remind-all'),
            tooltip: tr('تذكير الكل'),
            icon: const ClayIcon(ClayIcons.sms),
            onPressed: () => remind(all),
          ),
      ],
      data: ref.watch(lateClassFeesProvider),
      emptyTitle: tr('لا متأخرين'),
      emptyMessage: tr('يظهر هنا من مضت {0} أيام على بداية رسومه ولم يدفعها', [
        grace,
      ]),
      searchHint: tr('ابحث عن تلميذ أو قسم'),
      matches: (item, query) =>
          item.studentName.contains(query) || item.className.contains(query),
      onRetry: () => ref.invalidate(lateClassFeesProvider),
      itemBuilder: (context, item) => ClayListTile(
        leading: ClayAvatar(name: item.studentName),
        title: item.studentName,
        subtitle: tr('{0} · منذ {1}', [item.className, item.since]),
        onTap: () => context.push('/classes/${item.classId}'),
        trailing: [
          ClayBadge(label: Money.format(item.owed), tone: ClayTone.danger),
          if (canSms)
            IconButton(
              tooltip: tr('تذكير الولي'),
              icon: const ClayIcon(ClayIcons.sms),
              onPressed: () => remind([item]),
            ),
          if (item.parentPhone.trim().isNotEmpty)
            IconButton(
              tooltip: tr('اتصال بالولي'),
              icon: const ClayIcon(Icons.call_outlined),
              onPressed: () => unawaited(
                launchExternal(
                  Uri(scheme: 'tel', path: item.parentPhone.trim()),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
