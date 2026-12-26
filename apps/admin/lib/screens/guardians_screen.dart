import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'teachers_screens.dart' show showCredentialsDialog;

final Provider<GuardianService> guardianServiceProvider =
    Provider<GuardianService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return GuardianService(
        runtime.db,
        runtime.writer,
        ref.watch(accountServiceProvider),
      );
    });

final guardiansProvider = StreamProvider.autoDispose<List<GuardianItem>>(
  (ref) => ref.watch(guardianServiceProvider).watch(),
);

String _fullName(StudentRow s) => '${s.firstName} ${s.lastName}';

/// حسابات الأولياء: لكل وليّ دخوله الخاص وأبناؤه الذين يختارهم المدير.
class GuardiansScreen extends ConsumerWidget {
  const GuardiansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.students, PermissionAction.add);
    final canEdit = ref.can(PermissionModule.students, PermissionAction.edit);
    void open(GuardianItem? item) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GuardianFormScreen(item: item)),
    );
    return ClayListPage<GuardianItem>(
      title: tr('حسابات الأولياء'),
      data: ref.watch(guardiansProvider),
      emptyTitle: tr('لا حسابات أولياء بعد'),
      emptyMessage: tr('أنشئ حساباً للوليّ واختر أبناءه ليراهم في مكان واحد'),
      searchHint: tr('ابحث باسم الوليّ أو ابنه أو الهاتف'),
      matches: (item, query) =>
          item.parent.name.contains(query) ||
          item.parent.phone.contains(query) ||
          item.children.any((c) => _fullName(c).contains(query)),
      onRetry: () => ref.invalidate(guardiansProvider),
      addLabel: tr('إضافة وليّ'),
      onAdd: canAdd ? () => open(null) : null,
      itemExtent: 92,
      itemBuilder: (context, item) => ClayListTile(
        leading: const ClayIcon(ClayIcons.parents),
        title: item.parent.name,
        subtitle:
            '${item.parent.phone} · '
            '${item.children.isEmpty ? tr('لا أبناء') : item.children.map(_fullName).join(tr('، '))}',
        subtitleLines: 2,
        onTap: canEdit ? () => open(item) : null,
      ),
    );
  }
}

/// إنشاء حساب وليّ أو تعديله: اسمه وهاتفه وأبناؤه.
class GuardianFormScreen extends ConsumerStatefulWidget {
  const GuardianFormScreen({this.item, super.key});

  final GuardianItem? item;

  @override
  ConsumerState<GuardianFormScreen> createState() => _GuardianFormState();
}

class _GuardianFormState extends ConsumerState<GuardianFormScreen> {
  late final _name = TextEditingController(text: widget.item?.parent.name);
  late final _phone = TextEditingController(text: widget.item?.parent.phone);
  final _search = TextEditingController();
  late final Set<String> _selected = {
    for (final c in widget.item?.children ?? const <StudentRow>[]) c.id,
  };
  List<StudentRow> _students = const [];
  bool _busy = false;
  Map<String, String> _errors = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final students = await ref
        .read(guardianServiceProvider)
        .candidates(_phone.text);
    if (mounted) setState(() => _students = students);
  }

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errors = const {};
    });
    try {
      await action();
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() => _errors = e.errors);
        _snack(e.errors.values.join(tr('، ')));
      }
    } on AuthFailureException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    final service = ref.read(guardianServiceProvider);
    final item = widget.item;
    if (item == null) {
      final account = await service.create(
        name: _name.text,
        phone: _phone.text,
        studentIds: _selected,
      );
      if (!mounted) return;
      await showCredentialsDialog(
        context,
        account: account,
        ownerName: _name.text.trim(),
        phone: _phone.text.trim(),
      );
    } else {
      await service.update(item.id, name: _name.text, phone: _phone.text);
      await service.setChildren(item.id, _selected);
    }
    if (mounted) Navigator.of(context).pop();
  });

  Future<void> _resetPassword(UserAccountRow account) async {
    final ok = await showClayConfirm(
      context,
      title: tr('كلمة سر جديدة'),
      message: tr('تُلغى كلمة السر الحالية وتصل الوليَّ رسالة بالجديدة.'),
      confirmLabel: tr('إعادة التوليد'),
    );
    if (!ok || !mounted) return;
    await _run(() async {
      final result = await ref
          .read(accountServiceProvider)
          .resetPassword(account.id);
      if (!mounted) return;
      await showCredentialsDialog(
        context,
        account: result,
        ownerName: widget.item!.parent.name,
        phone: widget.item!.parent.phone,
      );
    });
  }

  Future<void> _delete() async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف حساب الوليّ'),
      message: tr(
        'لن يستطيع «{0}» الدخول بعد الآن. بيانات أبنائه وحساباتهم تبقى كما هي.',
        [widget.item!.parent.name],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      await ref.read(guardianServiceProvider).remove(widget.item!.id);
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final item = widget.item;
    final canDelete = ref.can(
      PermissionModule.students,
      PermissionAction.delete,
    );
    final query = _search.text.trim();
    final phone = PhoneNumbers.normalize(_phone.text);
    // المختارون أولاً، ثم أصحاب الهاتف نفسه، ثم البقية بترتيبهم.
    final shown = [
      for (final s in _students)
        if (query.isEmpty || _fullName(s).contains(query)) s,
    ];
    final ordered = [
      ...shown.where((s) => _selected.contains(s.id)),
      ...shown.where(
        (s) => !_selected.contains(s.id) && s.parentPhone == phone,
      ),
      ...shown.where(
        (s) => !_selected.contains(s.id) && s.parentPhone != phone,
      ),
    ];
    final account = item?.account;

    final header = <Widget>[
      ClayTextField(
        controller: _name,
        label: tr('اسم الوليّ (يدخل به)'),
        error: _errors[AccountService.fieldName],
      ),
      const SizedBox(height: ClaySpacing.md),
      ClayTextField(
        controller: _phone,
        label: tr('رقم الهاتف'),
        hint: '0550123456',
        error: _errors[AccountService.fieldPhone],
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: ClaySpacing.lg),
      Text(tr('أبناؤه ({0})', [_selected.length]), style: text.titleMedium),
      const SizedBox(height: ClaySpacing.xs),
      Text(
        tr(
          'من لهم الهاتف نفسه يظهرون أولاً. تأكد من كل اسم قبل اختياره: الوليّ يرى حضوره ومدفوعاته.',
        ),
      ),
      const SizedBox(height: ClaySpacing.sm),
      ClayTextField(
        controller: _search,
        hint: tr('ابحث باسم التلميذ'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: ClaySpacing.sm),
    ];
    final footer = <Widget>[
      const SizedBox(height: ClaySpacing.lg),
      ClayButton(
        label: item == null ? tr('إنشاء الحساب') : tr('حفظ'),
        expand: true,
        loading: _busy,
        onPressed: _save,
      ),
      if (account != null) ...[
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('كلمة سر جديدة'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy ? null : () => _resetPassword(account),
        ),
      ],
      if (item != null && canDelete) ...[
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('حذف حساب الوليّ'),
          kind: ClayButtonKind.danger,
          expand: true,
          onPressed: _busy ? null : _delete,
        ),
      ],
    ];

    return Scaffold(
      appBar: ClayAppBar(
        title: item == null ? tr('وليّ جديد') : item.parent.name,
        showBack: true,
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        itemCount: header.length + ordered.length + footer.length,
        itemBuilder: (context, i) {
          if (i < header.length) return header[i];
          if (i >= header.length + ordered.length) {
            return footer[i - header.length - ordered.length];
          }
          final student = ordered[i - header.length];
          return CheckboxListTile(
            key: ValueKey(student.id),
            value: _selected.contains(student.id),
            title: Text(_fullName(student)),
            subtitle: Text(
              student.parentPhone == phone
                  ? tr('الهاتف نفسه')
                  : student.parentPhone,
            ),
            onChanged: (checked) => setState(() {
              checked == true
                  ? _selected.add(student.id)
                  : _selected.remove(student.id);
            }),
          );
        },
      ),
    );
  }
}
