import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'staff_card_action.dart';
import 'staff_debts_card.dart';
import 'teachers_screens.dart' show showCredentialsDialog;
import 'worker_attendance_screens.dart' show WorkerSheetView;

/// قسم العمال (R17): قائمة العمال وحضورهم في مكان واحد، بتبويبين «القائمة» و«الحضور».
/// [initialTab] 1 يفتح على الحضور (الرابط القديم «حضور العمال» يصل إليه).
class WorkersScreen extends ConsumerWidget {
  const WorkersScreen({this.initialTab = 0, super.key});

  final int initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab,
      child: Scaffold(
        appBar: ClayAppBar(
          title: tr('العمال'),
          showBack: true,
          actions: [
            IconButton(
              tooltip: tr('تحديد للطباعة والرسائل'),
              icon: const ClayIcon(Icons.checklist_outlined),
              onPressed: () => context.push('/bulk/workers'),
            ),
          ],
        ),
        body: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: tr('القائمة')),
                Tab(text: tr('الحضور')),
              ],
            ),
            const Expanded(
              child: TabBarView(children: [_WorkersList(), WorkerSheetView()]),
            ),
          ],
        ),
      ),
    );
  }
}

/// صف العامل (أجره وصلاحياته وحسابه) لا يغيّره على الخادم إلا صاحب المدرسة.
bool _isOwner(WidgetRef ref) =>
    ref.watch(sessionProvider.select((s) => s.value?.role == UserRole.owner));

/// قائمة العمال: اسم وأجر اليوم ونصفه، وإضافة عامل.
class _WorkersList extends ConsumerWidget {
  const _WorkersList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = _isOwner(ref);
    return ClayListPage<WorkerItem>(
      title: tr('العمال'),
      embedded: true,
      data: ref.watch(workersProvider),
      emptyTitle: tr('لا يوجد عمال بعد'),
      emptyMessage: tr('أضف العامل بأجريه لتُنشأ حسابه وصلاحياته'),
      searchHint: tr('ابحث بالاسم أو الهاتف'),
      matches: (item, query) =>
          item.name.contains(query) || item.worker.phone.contains(query),
      onRetry: () => ref.invalidate(workersProvider),
      addLabel: tr('إضافة عامل'),
      onAdd: canAdd ? () => context.push('/workers/new') : null,
      itemExtent: 80,
      itemBuilder: (context, item) => ClayListTile(
        leading: ClayAvatar(name: item.name),
        title: item.name,
        subtitle: tr('يوم {0} · نصف يوم {1} · {2}', [
          Money.format(item.worker.fullDayWage),
          Money.format(item.worker.halfDayWage),
          item.worker.phone,
        ]),
        onTap: () => context.push('/workers/${item.id}'),
        trailing: const [ClayIcon(Icons.chevron_left_outlined)],
      ),
    );
  }
}

/// إضافة عامل أو تعديله: الاسم والهاتف وأجر اليوم الكامل ونصفه. لا ساعات ولا أيام
/// عمل محددة: يُحسب يوم العامل من وقت دخوله وخروجه حسب إعدادات المدرسة.
class WorkerFormScreen extends ConsumerStatefulWidget {
  const WorkerFormScreen({this.workerId, super.key});

  /// معرّف العامل عند التعديل؛ `null` للإضافة.
  final String? workerId;

  @override
  ConsumerState<WorkerFormScreen> createState() => _WorkerFormScreenState();
}

class _WorkerFormScreenState extends ConsumerState<WorkerFormScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _full = TextEditingController(text: '0');
  final _half = TextEditingController(text: '0');
  // لا وقت دخول وخروج محدد للعامل: يبقى العمودان القديمان كما هما (يتفقان مع الخادم) ولا يُعرضان.
  int _start = 480;
  int _end = 1020;
  bool _loaded = false;
  bool _saving = false;
  Map<String, String> _errors = const {};

  bool get _editing => widget.workerId != null;

  @override
  void initState() {
    super.initState();
    if (_editing) {
      _load();
    } else {
      _loaded = true;
    }
  }

  Future<void> _load() async {
    final db = ref.read(runtimeProvider).db;
    final worker = await (db.select(
      db.workers,
    )..where((w) => w.id.equals(widget.workerId!))).getSingleOrNull();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      if (worker == null) return;
      _name.text = worker.name;
      _phone.text = worker.phone;
      _full.text = '${worker.fullDayWage}';
      _half.text = '${worker.halfDayWage}';
      _start = worker.expectedStartMinutes;
      _end = worker.expectedEndMinutes;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _full.dispose();
    _half.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(workerServiceProvider);
    final full = Num.tryParse(_full.text) ?? 0;
    final half = Num.tryParse(_half.text) ?? 0;
    try {
      if (_editing) {
        await service.update(
          widget.workerId!,
          name: _name.text,
          phone: _phone.text,
          fullDayWage: full,
          halfDayWage: half,
          startMinutes: _start,
          endMinutes: _end,
        );
        if (mounted) context.pop();
      } else {
        final created = await service.add(
          name: _name.text,
          phone: _phone.text,
          fullDayWage: full,
          halfDayWage: half,
          startMinutes: _start,
          endMinutes: _end,
        );
        if (!mounted) return;
        // لا يبقى زر الحفظ في حالة «جارٍ» خلف نافذة بيانات الدخول.
        setState(() => _saving = false);
        await showCredentialsDialog(
          context,
          account: created.account,
          ownerName: created.worker.name,
          phone: created.worker.phone,
        );
        // العامل الجديد بلا صلاحيات: تُضبط من ملفه.
        if (mounted) context.pushReplacement('/workers/${created.worker.id}');
      }
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _errors = {'form': e.message});
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    const gap = SizedBox(height: ClaySpacing.md);
    return Scaffold(
      appBar: ClayAppBar(
        title: _editing ? tr('تعديل العامل') : tr('إضافة عامل'),
        showBack: true,
      ),
      body: !_loaded
          ? const ClayLoadingView()
          : ListView(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              children: [
                ClayTextField(
                  controller: _name,
                  label: tr('الاسم الكامل'),
                  autofocus: !_editing,
                  error: _errors[WorkerService.fieldName],
                ),
                gap,
                ClayTextField(
                  controller: _phone,
                  label: tr('الهاتف'),
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  helper: _editing
                      ? tr('بريد الدخول لا يتغير بتغيير الهاتف')
                      : tr('يُبنى منه بريد الدخول وتصله عليه كلمة السر'),
                  error: _errors[WorkerService.fieldPhone],
                ),
                gap,
                ClayTextField(
                  controller: _full,
                  label: tr('أجر اليوم الكامل ({0})', [Money.currency]),
                  keyboardType: TextInputType.number,
                  textDirection: TextDirection.ltr,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  error: _errors[WorkerService.fieldFullWage],
                ),
                gap,
                ClayTextField(
                  controller: _half,
                  label: tr('أجر نصف اليوم ({0})', [Money.currency]),
                  keyboardType: TextInputType.number,
                  textDirection: TextDirection.ltr,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  helper: tr('مبلغ مستقل يحدده المدير، لا خصم عند التأخر'),
                  error: _errors[WorkerService.fieldHalfWage],
                ),
                gap,
                // لا برنامج أسبوعي: يأتي العامل يوماً نصف يوم وبعد أسبوع يوماً كاملاً.
                Text(
                  tr(
                    'لا أيام ولا ساعات محددة للعامل: يُسجَّل وقت كل دخول وخروج يمسحه (ولو دخل وخرج أكثر من مرة في اليوم)، ويُحسب يومه من مجموع مدته (نصف يوم أو يوم كامل) حسب مدتيهما في الإعدادات.',
                  ),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
                if (_errors['form'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.md),
                    child: Text(
                      _errors['form']!,
                      style: text.bodySmall!.copyWith(color: p.status.danger),
                    ),
                  ),
                const SizedBox(height: ClaySpacing.xl),
                ClayButton(
                  label: _editing ? tr('حفظ التعديلات') : tr('إضافة العامل'),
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

/// «ساعتان و30 دقيقة» من عدد دقائق.
String durationText(int minutes) => trDuration(minutes);

/// شرح احتساب يوم العامل من الإعدادات.
String workerDayRuleText(SchoolSettings? settings) {
  final half =
      settings?.workerHalfDayMinutes ?? SchoolSettings.defaultWorkerHalfDay;
  final full =
      settings?.workerFullDayMinutes ?? SchoolSettings.defaultWorkerFullDay;
  return tr(
    'لا أيام عمل محددة. يُحسب يوم العامل من وقت دخوله وخروجه الممسوحين: نصف يوم إن أمضى {0} على الأقل، ويوماً كاملاً إن أمضى {1} على الأقل، وما دون ذلك لا يُحسب إلا بتعديل المدير. تُضبط المدتان من الإعدادات.',
    [durationText(half), durationText(full)],
  );
}

/// ملف العامل: بياناته وأجراه ورمزه وصلاحياته، وإجراءات التعديل
/// والصلاحيات وإعادة كلمة السر والحذف.
class WorkerProfileScreen extends ConsumerWidget {
  const WorkerProfileScreen({required this.workerId, super.key});

  final String workerId;

  Future<void> _reset(BuildContext context, WidgetRef ref, WorkerRow w) async {
    final ok = await showClayConfirm(
      context,
      title: tr('إعادة كلمة السر'),
      message: tr(
        'ستُولَّد كلمة سر جديدة وتُرسل لـ {0}، ولن تعمل كلمة السر القديمة.',
        [w.name],
      ),
      confirmLabel: tr('إعادة التوليد'),
    );
    if (!ok || !context.mounted) return;
    try {
      final account = await ref.read(workerServiceProvider).resetPassword(w.id);
      if (!context.mounted) return;
      await showCredentialsDialog(
        context,
        account: account,
        ownerName: w.name,
        phone: w.phone,
      );
    } on Object catch (e) {
      if (context.mounted) _showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, WorkerRow w) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف العامل'),
      message: tr(
        'سيُعطَّل حساب {0} ويختفي من القوائم، وتبقى سجلات حضوره وأجره.',
        [w.name],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await ref.read(workerServiceProvider).remove(w.id);
    if (context.mounted) context.pop();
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
    final workers = ref.watch(workersProvider);
    final canEdit = _isOwner(ref);
    final canDelete = canEdit;
    return Scaffold(
      appBar: ClayAppBar(title: tr('ملف العامل'), showBack: true),
      body: workers.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة العامل'),
          onRetry: () => ref.invalidate(workersProvider),
        ),
        data: (all) {
          final item = all.where((w) => w.id == workerId).firstOrNull;
          if (item == null) {
            return ClayEmptyView(title: tr('هذا العامل غير موجود'));
          }
          final w = item.worker;
          final permissions = item.permissions;
          Widget row(String label, String value, {bool ltr = false}) => Padding(
            padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
            child: Row(
              children: [
                Text(
                  label,
                  style: text.bodyMedium!.copyWith(color: p.textMuted),
                ),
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
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              ClayCard(
                child: Column(
                  children: [
                    ClayAvatar(name: w.name, size: 72),
                    const SizedBox(height: ClaySpacing.sm),
                    Text(w.name, style: text.titleLarge),
                    const SizedBox(height: ClaySpacing.md),
                    row(tr('الهاتف'), w.phone, ltr: true),
                    row(
                      LoginCredentials.isNameEmail(w.email)
                          ? tr('اسم الدخول')
                          : tr('رقم الدخول'),
                      LoginCredentials.displayLogin(w.email, name: w.name),
                      ltr: !LoginCredentials.isNameEmail(w.email),
                    ),
                    row(tr('أجر اليوم الكامل'), Money.format(w.fullDayWage)),
                    row(tr('أجر نصف اليوم'), Money.format(w.halfDayWage)),
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
              ClayCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('احتساب اليوم'), style: text.titleSmall),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      workerDayRuleText(
                        ref.watch(schoolSettingsProvider).value,
                      ),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
              StaffDebtsCard(
                kind: StaffKind.worker,
                staffId: w.id,
                staffName: w.name,
              ),
              const SizedBox(height: ClaySpacing.md),
              ClayCard(
                child: Column(
                  children: [
                    Text(tr('رمز الحضور'), style: text.titleSmall),
                    const SizedBox(height: ClaySpacing.sm),
                    ClayQrCode(data: w.qrCode, size: 160),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(w.qrCode, style: text.bodySmall),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('طباعة بطاقة العامل'),
                      icon: ClayIcons.print,
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: () => showStaffCard(
                        context,
                        ref,
                        id: w.id,
                        name: w.name,
                        role: 'عامل',
                        qrCode: w.qrCode,
                        phone: w.phone,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
              ClayCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('الصلاحيات'), style: text.titleSmall),
                    const SizedBox(height: ClaySpacing.xs),
                    if (permissions.isEmpty)
                      Text(
                        tr(
                          'بلا صلاحيات؛ لا يرى شيئاً في التطبيق حتى تُفعَّل له',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      )
                    else
                      Wrap(
                        spacing: ClaySpacing.xs,
                        children: [
                          for (final module in permissions.modules)
                            ClayChip(label: module.label),
                        ],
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
                  onPressed: () => context.push('/workers/${w.id}/edit'),
                ),
                const SizedBox(height: ClaySpacing.md),
                ClayButton(
                  label: tr('ضبط الصلاحيات'),
                  icon: ClayIcons.settings,
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => context.push('/workers/${w.id}/permissions'),
                ),
                const SizedBox(height: ClaySpacing.md),
                ClayButton(
                  label: tr('إعادة توليد كلمة السر'),
                  icon: ClayIcons.sms,
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => _reset(context, ref, w),
                ),
              ],
              if (canDelete) ...[
                const SizedBox(height: ClaySpacing.md),
                ClayButton(
                  label: tr('حذف العامل'),
                  icon: ClayIcons.delete,
                  kind: ClayButtonKind.danger,
                  expand: true,
                  onPressed: () => _delete(context, ref, w),
                ),
              ],
              const SizedBox(height: ClaySpacing.xl),
            ],
          );
        },
      ),
    );
  }
}

/// ضبط صلاحيات العامل: لكل وحدة أفعالها (عرض، إضافة، تعديل، حذف، استعمال)
/// تُفعَّل بالنقر، مع «الكل» لتفعيل الوحدة كلها. الحفظ يكتبها بصيغة الخادم.
class WorkerPermissionsScreen extends ConsumerStatefulWidget {
  const WorkerPermissionsScreen({required this.workerId, super.key});

  final String workerId;

  @override
  ConsumerState<WorkerPermissionsScreen> createState() =>
      _WorkerPermissionsScreenState();
}

class _WorkerPermissionsScreenState
    extends ConsumerState<WorkerPermissionsScreen> {
  WorkerPermissions? _permissions;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final workers = ref.watch(workersProvider);
    final item = workers.value
        ?.where((w) => w.id == widget.workerId)
        .firstOrNull;
    if (item != null) _permissions ??= item.permissions;
    final perms = _permissions;

    return Scaffold(
      appBar: ClayAppBar(title: tr('صلاحيات العامل'), showBack: true),
      body: item == null || perms == null
          ? (workers.isLoading
                ? const ClayLoadingView()
                : ClayEmptyView(title: tr('هذا العامل غير موجود')))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(item.name, style: text.titleMedium),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.screenPadding,
                    ),
                    itemCount: PermissionModule.values.length,
                    itemBuilder: (context, i) {
                      final module = PermissionModule.values[i];
                      final all = module.actions.every(
                        (a) => perms.can(module, a),
                      );
                      return Padding(
                        padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                        child: ClayCard(
                          flat: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(module.label, style: text.titleSmall),
                              Wrap(
                                spacing: ClaySpacing.xs,
                                children: [
                                  ClayChip(
                                    label: tr('الكل'),
                                    selected: all,
                                    onTap: () => setState(
                                      () => _permissions = perms.withModule(
                                        module,
                                        allowed: !all,
                                      ),
                                    ),
                                  ),
                                  for (final action in module.actions)
                                    ClayChip(
                                      label: action.label,
                                      selected: perms.can(module, action),
                                      onTap: () => setState(
                                        () => _permissions = perms.withAction(
                                          module,
                                          action,
                                          allowed: !perms.can(module, action),
                                        ),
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
                Padding(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  child: Column(
                    children: [
                      Text(
                        tr(
                          'تسري الصلاحيات الجديدة على العامل عند تجديد جلسته (دخوله من جديد)',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      const SizedBox(height: ClaySpacing.sm),
                      ClayButton(
                        label: tr('حفظ الصلاحيات'),
                        icon: ClayIcons.check,
                        expand: true,
                        loading: _saving,
                        onPressed: () async {
                          setState(() => _saving = true);
                          try {
                            await ref
                                .read(workerServiceProvider)
                                .setPermissions(item.id, perms);
                            if (context.mounted) context.pop();
                          } finally {
                            if (mounted) setState(() => _saving = false);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
