import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

Map<String, String> get _auditActionLabels => {
  'create': tr('إضافة'),
  'update': tr('تعديل'),
  'delete': tr('حذف'),
  'receive_money': tr('استلام المال'),
  'pay_teacher': tr('خلاص أستاذ'),
  'cycle_complete': tr('إكمال الدورة'),
  'set_permissions': tr('تعديل الصلاحيات'),
  'reset_school': tr('إعادة تعيين المدرسة'),
};

Map<String, String> get _auditEntityLabels => {
  'school': tr('المدرسة'),
  'settings': tr('الإعدادات'),
  'levels': tr('المستويات'),
  'students': tr('التلاميذ'),
  'parents': tr('الأولياء'),
  'teachers': tr('الأساتذة'),
  'workers': tr('العمال'),
  'subjects': tr('المواد'),
  'rooms': tr('القاعات'),
  'transport_lines': tr('خطوط النقل'),
  'groups': tr('أفواج الدعم'),
  'group_students': tr('انتساب التلاميذ للأفواج'),
  'waiting_lists': tr('قوائم الانتظار'),
  'waiting_entries': tr('منتظرو الأفواج'),
  'sessions': tr('الحصص'),
  'attendance': tr('حضور التلاميذ'),
  'teacher_attendance': tr('حضور الأساتذة'),
  'worker_attendance': tr('حضور العمال'),
  'session_requests': tr('طلبات الحصص'),
  'payments': tr('المدفوعات'),
  'student_credits': tr('أرصدة التلاميذ'),
  'registration_fees': tr('حقوق التسجيل'),
  'teacher_payouts': tr('خلاص الأساتذة'),
  'staff_debts': tr('ديون الأساتذة والعمال'),
  'expense_categories': tr('أنواع المصاريف'),
  'expenses': tr('المصاريف'),
  'sms_templates': tr('قوالب الرسائل'),
  'chat_rooms': tr('غرف المحادثة'),
  'chat_members': tr('أعضاء المحادثة'),
  'chat_messages': tr('رسائل المحادثة'),
  'grades': tr('النتائج'),
  'group_files': tr('ملفات الأفواج'),
  'notifications': tr('الإشعارات'),
  'user_accounts': tr('حسابات المستخدمين'),
};

Map<String, String> get _auditFieldLabels => {
  'name': tr('الاسم'),
  'first_name': tr('الاسم الأول'),
  'last_name': tr('اللقب'),
  'phone': tr('الهاتف'),
  'parent_phone': tr('هاتف الوليّ'),
  'email': tr('البريد الإلكتروني'),
  'amount': tr('المبلغ'),
  'date': tr('التاريخ'),
  'status': tr('الحالة'),
  'note': tr('ملاحظة'),
  'title': tr('العنوان'),
  'description': tr('الوصف'),
  'monthly_price': tr('السعر الشهري'),
  'discount_value': tr('قيمة التخفيض'),
  'discount_type': tr('نوع التخفيض'),
  'receipt_number': tr('رقم الوصل'),
  'room_id': tr('معرّف القاعة'),
  'teacher_id': tr('معرّف الأستاذ'),
  'student_id': tr('معرّف التلميذ'),
  'group_id': tr('معرّف الفوج'),
  'must_change_password': tr('تغيير كلمة السر عند الدخول'),
};

/// سجل عمليات للقراءة فقط، محمي بصلاحية `audit.view`.
class AuditLogScreen extends ConsumerStatefulWidget {
  const AuditLogScreen({super.key});

  @override
  ConsumerState<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends ConsumerState<AuditLogScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String _action = '';
  int _page = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.can(PermissionModule.audit, PermissionAction.view)) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('سجل العمليات'), showBack: true),
        body: ClayEmptyView(
          title: tr('الصلاحية غير متاحة'),
          message: tr('يتطلب سجل العمليات صلاحية العرض'),
          icon: Icons.lock_outline,
        ),
      );
    }

    final key = (action: _action, query: _query, page: _page);
    final logs = ref.watch(auditLogProvider(key));
    return Scaffold(
      appBar: ClayAppBar(title: tr('سجل العمليات'), showBack: true),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              ClaySpacing.screenPadding,
              ClaySpacing.sm,
              ClaySpacing.screenPadding,
              0,
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _applySearch(),
                        decoration: InputDecoration(
                          labelText: tr('ابحث باسم المنفّذ أو معرّف السجل'),
                          prefixIcon: const Icon(Icons.search_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: ClaySpacing.xs),
                    IconButton.filledTonal(
                      tooltip: tr('بحث'),
                      onPressed: _applySearch,
                      icon: const Icon(Icons.search_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: ClaySpacing.sm),
                DropdownButtonFormField<String>(
                  initialValue: _action,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('نوع العملية')),
                  items: [
                    DropdownMenuItem(value: '', child: Text(tr('كل العمليات'))),
                    for (final entry in _auditActionLabels.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    _action = value ?? '';
                    _page = 0;
                  }),
                ),
              ],
            ),
          ),
          Expanded(
            child: logs.when(
              loading: () => const ClaySkeletonList(count: 5, itemExtent: 84),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة سجل العمليات'),
                onRetry: () => ref.invalidate(auditLogProvider),
              ),
              data: (data) => _AuditLogPageView(
                page: data,
                onPrevious: data.hasPrevious
                    ? () => setState(() => _page--)
                    : null,
                onNext: data.hasNext ? () => setState(() => _page++) : null,
                onSelect: (entry) => _showDetails(context, entry),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _applySearch() {
    final query = _search.text.trim();
    if (_query == query && _page == 0) return;
    setState(() {
      _query = query;
      _page = 0;
    });
  }

  Future<void> _showDetails(BuildContext context, AuditLogRow entry) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _AuditDetailsSheet(entry: entry),
      );
}

class _AuditLogPageView extends StatelessWidget {
  const _AuditLogPageView({
    required this.page,
    required this.onPrevious,
    required this.onNext,
    required this.onSelect,
  });

  final AuditLogPage page;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<AuditLogRow> onSelect;

  @override
  Widget build(BuildContext context) {
    if (page.entries.isEmpty) {
      return ClayEmptyView(
        title: tr('لا توجد عمليات مطابقة'),
        message: tr('ستظهر هنا التغييرات التي تُسجَّل في قاعدة المدرسة'),
        icon: Icons.history_rounded,
      );
    }
    final start = page.page * page.pageSize + 1;
    final end = start + page.entries.length - 1;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            itemCount: page.entries.length,
            itemExtent: 84,
            itemBuilder: (context, index) {
              final entry = page.entries[index];
              return ClayListTile(
                title:
                    '${_actionLabel(entry.action)} · ${_entityLabel(entry.entity)}',
                subtitle:
                    '${entry.userName.isEmpty ? entry.userId : entry.userName} · #${entry.entityId}',
                leading: Icon(
                  _actionIcon(entry.action),
                  color: context.palette.accent,
                ),
                trailing: [
                  Text(
                    _dateTimeLabel(entry.createdAt),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
                onTap: () => onSelect(entry),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            ClaySpacing.md,
            0,
            ClaySpacing.md,
            ClaySpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('{0}–{1} من {2} عملية', [start, end, page.totalCount]),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                tooltip: tr('الأحدث'),
                onPressed: onPrevious,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text('${page.page + 1}/${page.pageCount}'),
              IconButton(
                tooltip: tr('الأقدم'),
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AuditDetailsSheet extends StatelessWidget {
  const _AuditDetailsSheet({required this.entry});

  final AuditLogRow entry;

  @override
  Widget build(BuildContext context) {
    final changes = _changedFields(entry);
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.82,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            ClaySpacing.lg,
            0,
            ClaySpacing.lg,
            ClaySpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_actionLabel(entry.action)} · ${_entityLabel(entry.entity)}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: ClaySpacing.xs),
              Text(
                '${entry.userName.isEmpty ? entry.userId : entry.userName} · ${_dateTimeLabel(entry.createdAt)}',
              ),
              Text(tr('معرّف السجل: {0}', [entry.entityId])),
              const SizedBox(height: ClaySpacing.md),
              Text(
                tr('تفاصيل التغيير'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Divider(),
              Expanded(
                child: changes.isEmpty
                    ? Center(child: Text(tr('لا توجد تفاصيل إضافية مسجّلة')))
                    : ListView.builder(
                        itemCount: changes.length,
                        itemExtent: 84,
                        itemBuilder: (context, index) => changes[index],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuditFieldChange extends StatelessWidget {
  const _AuditFieldChange({
    required this.label,
    required this.keyName,
    required this.before,
    required this.after,
    required this.action,
  });

  final String label;
  final String keyName;
  final Object? before;
  final Object? after;
  final String action;

  @override
  Widget build(BuildContext context) {
    final oldValue = _safeValue(before, key: keyName);
    final newValue = _safeValue(after, key: keyName);
    final value = switch (action) {
      'create' => tr('القيمة: {0}', [newValue]),
      'delete' => tr('قبل الحذف: {0}', [oldValue]),
      _ => tr('قبل: {0}  ←  بعد: {1}', [oldValue, newValue]),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          Text(value, maxLines: 2, overflow: TextOverflow.ellipsis),
          const Divider(height: ClaySpacing.md),
        ],
      ),
    );
  }
}

List<Widget> _changedFields(AuditLogRow entry) {
  final before = _decodeSnapshot(entry.before);
  final after = _decodeSnapshot(entry.after);
  const ignored = {'id', 'created_at', 'updated_at', 'synced_at'};
  final fields = {...?before?.keys, ...?after?.keys}.toList()..sort();
  return [
    for (final key in fields)
      if (!ignored.contains(key) &&
          (entry.action == 'create' ||
              entry.action == 'delete' ||
              jsonEncode(before?[key]) != jsonEncode(after?[key])))
        _AuditFieldChange(
          label: _fieldLabel(key),
          keyName: key,
          before: before?[key],
          after: after?[key],
          action: entry.action,
        ),
  ];
}

Map<String, Object?>? _decodeSnapshot(String? value) {
  if (value == null) return null;
  try {
    final decoded = jsonDecode(value);
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } on Object catch (_) {
    return null;
  }
  return null;
}

String _safeValue(Object? value, {required String key}) {
  final safe = _redactSensitive(value, key: key);
  return switch (safe) {
    null => '—',
    bool() => safe ? tr('نعم') : tr('لا'),
    Map() || List() => jsonEncode(safe),
    _ => '$safe',
  };
}

Object? _redactSensitive(Object? value, {String? key}) {
  if (key != null && _isSensitiveKey(key)) return '••••••';
  if (value is Map) {
    return {
      for (final entry in value.entries)
        '${entry.key}': _redactSensitive(entry.value, key: '${entry.key}'),
    };
  }
  if (value is List) {
    return [for (final item in value) _redactSensitive(item)];
  }
  return value;
}

bool _isSensitiveKey(String value) {
  final key = value.toLowerCase();
  return key.contains('password') ||
      key.contains('token') ||
      key.contains('secret') ||
      key == 'qr' ||
      key == 'qr_code';
}

String _fieldLabel(String key) {
  if (_isSensitiveKey(key)) return tr('بيانات سرية');
  return _auditFieldLabels[key] ?? tr('حقل {0}', [key.replaceAll('_', ' ')]);
}

String _actionLabel(String action) =>
    _auditActionLabels[action] ?? action.replaceAll('_', ' ');

String _entityLabel(String entity) =>
    _auditEntityLabels[entity] ?? entity.replaceAll('_', ' ');

IconData _actionIcon(String action) => switch (action) {
  'create' => Icons.add_circle_outline_rounded,
  'update' || 'set_permissions' => Icons.edit_outlined,
  'delete' => Icons.delete_outline_rounded,
  'receive_money' || 'pay_teacher' => Icons.payments_outlined,
  _ => Icons.history_rounded,
};

String _dateTimeLabel(int milliseconds) {
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds).toLocal();
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '$day/$month/${date.year} $hour:$minute';
}
