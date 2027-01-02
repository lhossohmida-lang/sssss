import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_ui/school_ui.dart';

import 'sms_auto_sender.dart';

final Provider<SmsTemplateService> smsTemplateServiceProvider =
    Provider<SmsTemplateService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SmsTemplateService(runtime.db, runtime.writer);
    });

final Provider<SmsBroadcastService> smsBroadcastServiceProvider =
    Provider<SmsBroadcastService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SmsBroadcastService(
        runtime.db,
        ref.watch(smsQueueServiceProvider),
      );
    });

final smsQueueRowsProvider = StreamProvider.autoDispose
    .family<List<SmsQueueRow>, int>(
      (ref, limit) =>
          ref.watch(smsQueueServiceProvider).watchQueue(limit: limit),
    );

final smsQueueCountsProvider = StreamProvider.autoDispose<Map<String, int>>(
  (ref) => ref.watch(smsQueueServiceProvider).watchStatusCounts(),
);

final smsTemplateViewsProvider =
    FutureProvider.autoDispose<List<SmsTemplateView>>(
      (ref) => ref.watch(smsTemplateServiceProvider).load(),
    );

/// أنواع الرسائل التي أوقفها المدير، وتتحدث عند تغييرها من أي جهاز.
final smsDisabledKindsProvider = StreamProvider.autoDispose<Set<String>>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return SmsKindPolicy(runtime.db, runtime.writer).watchDisabled();
});

/// مركز رسائل الإدارة: الطابور، الإرسال الجماعي، القوالب، وتشغيل أنواع الرسائل وإيقافها.
class SmsCenterScreen extends ConsumerWidget {
  const SmsCenterScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = <({String title, Widget page})>[];
    if (ref.can(PermissionModule.sms, PermissionAction.view)) {
      tabs.add((title: tr('الطابور'), page: const _SmsQueueTab()));
    }
    if (ref.can(PermissionModule.sms, PermissionAction.add)) {
      tabs.add((title: tr('رسالة جماعية'), page: const _SmsBroadcastTab()));
    }
    if (ref.can(PermissionModule.sms, PermissionAction.edit)) {
      tabs.add((title: tr('القوالب'), page: const _SmsTemplatesTab()));
      tabs.add((title: tr('الأنواع'), page: const _SmsKindsTab()));
    }
    if (tabs.isEmpty) {
      return ClayEmptyView(
        title: tr('لا توجد صلاحية للرسائل'),
        message: tr('اطلب من الإدارة تفعيل صلاحية مناسبة لحسابك'),
      );
    }

    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: ClayAppBar(title: tr('مركز الرسائل القصيرة'), showBack: true),
        body: Column(
          children: [
            // أربعة عناوين: على الهاتف تأخذ عرض نصوصها وتُمرَّر، فلا يُقصّ عنوان بالفرنسية.
            TabBar(
              isScrollable: MediaQuery.sizeOf(context).width < 600,
              tabAlignment: MediaQuery.sizeOf(context).width < 600
                  ? TabAlignment.start
                  : null,
              tabs: [for (final tab in tabs) Tab(text: tab.title)],
            ),
            Expanded(
              child: TabBarView(children: [for (final tab in tabs) tab.page]),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmsQueueTab extends ConsumerStatefulWidget {
  const _SmsQueueTab();

  @override
  ConsumerState<_SmsQueueTab> createState() => _SmsQueueTabState();
}

class _SmsQueueTabState extends ConsumerState<_SmsQueueTab> {
  int _limit = 100;

  Future<void> _retry(SmsQueueRow row) async {
    final changed = await ref.read(smsQueueServiceProvider).retry(row.id);
    if (mounted) {
      _notify(
        context,
        changed
            ? tr('أُعيدت الرسالة إلى الطابور')
            : tr('تعذّرت إعادة المحاولة'),
      );
    }
  }

  Future<void> _delete(SmsQueueRow row) async {
    final sent = row.status == SmsStatus.sent.code;
    final confirmed = await showClayConfirm(
      context,
      title: tr('حذف الرسالة'),
      message: sent
          ? tr('تختفي من القائمة. وصلت صاحبها من قبل فلا تُسترجع منه.')
          : tr('لن تُرسل إلى {0}، ولا يمكن التراجع.', [row.phone]),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (!confirmed) return;
    final deleted = await ref.read(smsQueueServiceProvider).delete(row.id);
    if (mounted) {
      _notify(
        context,
        deleted ? tr('حُذفت الرسالة') : tr('بدأ إرسالها فلم تُحذف'),
      );
    }
  }

  Future<void> _deleteAll(SmsStatus status, int count) async {
    final confirmed = await showClayConfirm(
      context,
      title: status == SmsStatus.pending
          ? tr('حذف كل الرسائل المنتظرة؟')
          : tr('حذف كل الرسائل الفاشلة؟'),
      message: tr('عددها {0}. لن تُرسل إلى أحد، ولا يمكن التراجع.', [count]),
      confirmLabel: tr('حذف الكل'),
      danger: true,
    );
    if (!confirmed) return;
    final deleted = await ref.read(smsQueueServiceProvider).deleteAll(status);
    if (mounted) _notify(context, tr('الرسائل المحذوفة: {0}', [deleted]));
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(smsQueueRowsProvider(_limit));
    final counts = ref.watch(smsQueueCountsProvider).value ?? const {};
    final canRetry = ref.can(PermissionModule.sms, PermissionAction.edit);
    // الخادم يقبل تغيير الطابور ممن له «استعمال» أو «تعديل» الرسائل.
    final canDelete =
        ref.can(PermissionModule.sms, PermissionAction.delete) &&
        (canRetry || ref.can(PermissionModule.sms, PermissionAction.use));
    final pending = counts[SmsStatus.pending.code] ?? 0;
    final failed = counts[SmsStatus.failed.code] ?? 0;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: ClaySpacing.sm,
                  runSpacing: ClaySpacing.sm,
                  children: [
                    for (final status in SmsStatus.values)
                      ClayBadge(
                        label: '${status.label}: ${counts[status.code] ?? 0}',
                        tone: _tone(status),
                      ),
                  ],
                ),
                const SizedBox(height: ClaySpacing.md),
                const SmsHeldCard(),
                const SmsAutoStatusCard(),
                const SmsLimitsCard(),
                if (canDelete && pending + failed > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: ClaySpacing.sm),
                    child: Wrap(
                      spacing: ClaySpacing.sm,
                      children: [
                        for (final (status, count, label) in [
                          (SmsStatus.pending, pending, tr('حذف المنتظرة')),
                          (SmsStatus.failed, failed, tr('حذف الفاشلة')),
                        ])
                          if (count > 0)
                            TextButton.icon(
                              onPressed: () => _deleteAll(status, count),
                              icon: const ClayIcon(ClayIcons.delete),
                              label: Text('$label ($count)'),
                            ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        rows.when(
          loading: () => const SliverFillRemaining(child: ClaySkeletonList()),
          error: (_, _) => SliverFillRemaining(
            hasScrollBody: false,
            child: ClayErrorView(
              message: tr('تعذّر تحميل طابور الرسائل'),
              onRetry: () => ref.invalidate(smsQueueRowsProvider),
            ),
          ),
          data: (items) {
            if (items.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: ClayEmptyView(
                  title: tr('الطابور فارغ'),
                  message: tr('ستظهر هنا الرسائل الآلية والجماعية عند تجهيزها'),
                ),
              );
            }
            final canLoadMore = items.length == _limit;
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                ClaySpacing.screenPadding,
                0,
                ClaySpacing.screenPadding,
                ClaySpacing.screenPadding,
              ),
              sliver: SliverList.builder(
                itemCount: items.length + (canLoadMore ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == items.length) {
                    return Center(
                      child: TextButton(
                        onPressed: () => setState(() => _limit += 100),
                        child: Text(tr('تحميل رسائل أقدم')),
                      ),
                    );
                  }
                  final row = items[index];
                  return _SmsQueueTile(
                    row: row,
                    canRetry: canRetry,
                    onRetry: () => _retry(row),
                    onDelete: canDelete && row.status != SmsStatus.sending.code
                        ? () => _delete(row)
                        : null,
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SmsQueueTile extends StatelessWidget {
  const _SmsQueueTile({
    required this.row,
    required this.canRetry,
    required this.onRetry,
    required this.onDelete,
  });

  final SmsQueueRow row;
  final bool canRetry;
  final VoidCallback onRetry;

  /// `null` لمن لا يحذف، ولرسالة يجري إرسالها.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final status = SmsStatus.values.firstWhere(
      (value) => value.code == row.status,
      orElse: () => SmsStatus.failed,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayCard(
        flat: true,
        child: Padding(
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      row.phone,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  ClayBadge(label: status.label, tone: _tone(status)),
                ],
              ),
              const SizedBox(height: ClaySpacing.xs),
              // بيانات دخول في تجربة محلية: نصها كلمة سر.
              (row.kind == SmsTemplateKeys.accountCreated &&
                          row.message.isNotEmpty
                      ? HelpAccess.hidden
                      : HelpAccess.open)
                  .wrap(
                    Text(
                      row.message.isEmpty
                          ? row.status == SmsStatus.sent.code
                                ? tr('محتوى حساس أُخفي بعد نجاح الإرسال')
                                : tr(
                                    'بيانات دخول: لا يقرأ نصها إلا هاتف الإرسال',
                                  )
                          : row.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              if (row.lastError != null)
                Text(
                  row.lastError!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall!
                      .copyWith(color: context.palette.status.danger),
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('أُضيفت {0}', [
                        _displayTime(
                          DateTime.fromMillisecondsSinceEpoch(
                            row.createdAt,
                            isUtc: true,
                          ).toLocal(),
                        ),
                      ]),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  if (status == SmsStatus.failed && canRetry)
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const ClayIcon(Icons.refresh_outlined),
                      label: Text(tr('إعادة المحاولة')),
                    ),
                  if (onDelete != null)
                    IconButton(
                      tooltip: tr('حذف الرسالة'),
                      icon: const ClayIcon(ClayIcons.delete),
                      onPressed: onDelete,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmsBroadcastTab extends ConsumerStatefulWidget {
  const _SmsBroadcastTab();

  @override
  ConsumerState<_SmsBroadcastTab> createState() => _SmsBroadcastTabState();
}

class _SmsBroadcastTabState extends ConsumerState<_SmsBroadcastTab> {
  SmsBroadcastAudience _audience = SmsBroadcastAudience.parents;
  String? _classId;
  late Future<SmsBroadcastPreview> _preview;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _preview = ref.read(smsBroadcastServiceProvider).preview(_audience);
  }

  void _changeAudience(SmsBroadcastAudience? value) {
    if (value == null) return;
    setState(() {
      _audience = value;
      _preview = ref
          .read(smsBroadcastServiceProvider)
          .preview(value, classId: _classId);
    });
  }

  void _changeClass(String? classId) {
    setState(() {
      _classId = classId;
      _preview = ref
          .read(smsBroadcastServiceProvider)
          .preview(_audience, classId: classId);
    });
  }

  Future<void> _enqueue(SmsBroadcastPreview preview) async {
    if (preview.recipients.isEmpty) {
      _notify(context, tr('لا توجد أرقام صالحة لهذا الجمهور'));
      return;
    }
    final sample = ref
        .read(smsTemplateServiceProvider)
        .get(SmsTemplateKeys.broadcast);
    final view = await sample;
    if (!mounted) return;
    final school = ref.read(schoolNameProvider).value ?? '';
    final message = SmsTemplateRenderer.fill(view.body, {
      'school': school.isEmpty ? tr('المدرسة') : school,
      'name': preview.recipients.first.name,
    });
    final confirmed = await showClayConfirm(
      context,
      title: tr('تجهيز رسالة جماعية'),
      message: tr(
        'ستُضاف رسالة إلى طابور الإرسال لكل واحد من {0} {1}. تخرج رسالة كل 5 دقائق في حد اليوم، فتحتاج كلها نحو {2} من الإرسال بين 07:00 و21:00.\n\nمعاينة:\n{3}',
        [
          preview.recipients.length,
          preview.audience.label,
          smsSendingTime(
            preview.recipients.length,
            ref.read(smsLimitsProvider).value,
          ),
          message,
        ],
      ),
      confirmLabel: tr('إضافة إلى الطابور'),
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    try {
      final result = await ref
          .read(smsBroadcastServiceProvider)
          .enqueue(audience: _audience, schoolName: school, classId: _classId);
      if (mounted) {
        _notify(
          context,
          tr('أُضيفت {0} رسالة، تعذّر {1}، وتُجاهل {2} رقم غير صالح', [
            result.queued,
            result.failed,
            result.invalidContacts,
          ]),
        );
      }
    } on Object catch (error) {
      if (mounted) _notify(context, tr('تعذّر تجهيز الرسائل: {0}', [error]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final templates = ref.watch(smsTemplateViewsProvider);
    ref.watch(smsLimitsProvider);
    final school = ref.watch(schoolNameProvider).value ?? tr('المدرسة');
    final canAdd = ref.can(PermissionModule.sms, PermissionAction.add);
    final classesOn = ref.watch(featureFlagsProvider).privateClasses;

    return FutureBuilder<SmsBroadcastPreview>(
      future: _preview,
      builder: (context, snapshot) {
        final preview = snapshot.data;
        final broadcast = templates.value
            ?.where(
              (template) =>
                  template.definition.key == SmsTemplateKeys.broadcast,
            )
            .firstOrNull;
        final sample = broadcast == null
            ? ''
            : SmsTemplateRenderer.fill(broadcast.body, {
                'school': school.isEmpty ? tr('المدرسة') : school,
                'name': tr('أسماء التلاميذ'),
              });
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            ClayCard(
              child: Padding(
                padding: const EdgeInsets.all(ClaySpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('اختر المستهدفين'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayDropdown<SmsBroadcastAudience>(
                      label: tr('الجمهور'),
                      searchable: false,
                      value: _audience,
                      options: [
                        for (final audience in SmsBroadcastAudience.values)
                          if (!audience.forClasses || classesOn)
                            ClayOption(value: audience, label: audience.label),
                      ],
                      onChanged: _changeAudience,
                    ),
                    if (_audience == SmsBroadcastAudience.classParents) ...[
                      const SizedBox(height: ClaySpacing.md),
                      ClayDropdown<String>(
                        key: const Key('sms-broadcast-class'),
                        label: tr('القسم'),
                        value: _classId,
                        options: [
                          for (final item
                              in ref.watch(classesProvider).value ??
                                  const <ClassItem>[])
                            ClayOption(value: item.id, label: item.fullName),
                        ],
                        onChanged: _changeClass,
                      ),
                    ],
                    const SizedBox(height: ClaySpacing.md),
                    if (snapshot.connectionState == ConnectionState.waiting)
                      const LinearProgressIndicator(),
                    if (preview != null) ...[
                      Text(
                        tr('{0} مستلم برقم صالح · {1} رقم غير صالح سيُتجاهل', [
                          preview.recipients.length,
                          preview.invalidContacts,
                        ]),
                      ),
                      if (_audience == SmsBroadcastAudience.parents)
                        Text(
                          tr(
                            'تُرسل رسالة واحدة لكل هاتف وليّ، مع جمع أسماء أبنائه.',
                          ),
                        ),
                    ],
                    const SizedBox(height: ClaySpacing.lg),
                    Text(
                      tr('معاينة قالب الرسالة'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    if (templates.isLoading)
                      const LinearProgressIndicator()
                    else if (templates.hasError)
                      Text(tr('تعذّر تحميل قالب الرسالة الجماعية'))
                    else
                      Text(sample),
                    const SizedBox(height: ClaySpacing.lg),
                    ClayButton(
                      label: tr('إضافة الرسائل إلى الطابور'),
                      icon: ClayIcons.sms,
                      loading: _saving,
                      expand: true,
                      onPressed: canAdd && preview != null && !_saving
                          ? () => _enqueue(preview)
                          : null,
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    Text(
                      tr(
                        'تُجهّز الرسائل هنا فقط؛ يبدأ الإرسال من تبويب الطابور على هاتف Android.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// تشغيل كل نوع من الرسائل وإيقافه: النوع الموقوف لا تُوضع رسائله في الطابور ولا تُرسل، ويسري
/// الإيقاف على كل أجهزة الإدارة.
class _SmsKindsTab extends ConsumerWidget {
  const _SmsKindsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final disabled =
        ref.watch(smsDisabledKindsProvider).value ?? const <String>{};
    final runtime = ref.watch(runtimeProvider);
    final policy = SmsKindPolicy(runtime.db, runtime.writer);
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      children: [
        Text(
          tr(
            'أوقف أي نوع من الرسائل لا تريد إرساله: لا تُوضع رسائله في الطابور ولا تُرسل، ويسري الإيقاف على كل أجهزة الإدارة. أعد تشغيله متى شئت.',
          ),
          style: text.bodyMedium!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        for (final definition in SmsTemplateCatalog.definitions)
          Padding(
            padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
            child: ClayListTile(
              title: definition.title,
              subtitle: disabled.contains(definition.key)
                  ? tr('موقوف: لا تُرسل رسائل هذا النوع')
                  : definition.key == SmsTemplateKeys.attendancePresent
                  ? tr('في تطبيق الوليّ وحده، بلا SMS')
                  : _askedFirst.contains(definition.key)
                  ? tr('تختار لمن تُرسل من النافذة أعلى التطبيق')
                  : tr('يُرسل وحده'),
              trailing: [
                ClayToggle(
                  value: !disabled.contains(definition.key),
                  semanticLabel: tr('إرسال رسائل {0}', [definition.title]),
                  onChanged: (enabled) =>
                      policy.setEnabled(definition.key, enabled: enabled),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SmsTemplatesTab extends ConsumerStatefulWidget {
  const _SmsTemplatesTab();

  @override
  ConsumerState<_SmsTemplatesTab> createState() => _SmsTemplatesTabState();
}

class _SmsTemplatesTabState extends ConsumerState<_SmsTemplatesTab> {
  final _body = TextEditingController();
  String _selected = SmsTemplateKeys.broadcast;

  /// الصيغة التي في المحرّر؛ بعد آخرها: صيغة جديدة لم تُحفظ.
  int _index = 0;
  String? _loadedKey;
  String _draft = '';
  bool _saving = false;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _edit(SmsTemplateView view, int index) => setState(() {
    _selected = view.definition.key;
    _loadedKey = _selected;
    _index = index;
    _draft = index < view.wordings.length
        ? view.wordings[index].text
        : '{school}: ';
    _body.text = _draft;
  });

  Future<bool> _save(List<SmsWording> wordings) async {
    setState(() => _saving = true);
    try {
      await ref.read(smsTemplateServiceProvider).save(_selected, wordings);
      ref.invalidate(smsTemplateViewsProvider);
      if (mounted) _notify(context, tr('تم حفظ القالب ومزامنته'));
      return true;
    } on Object catch (error) {
      if (mounted) _notify(context, tr('تعذّر حفظ القالب: {0}', [error]));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset(List<SmsTemplateView> templates) async {
    final view = templates.firstWhere(
      (item) => item.definition.key == _selected,
    );
    final confirmed = await showClayConfirm(
      context,
      title: tr('استعادة القالب الافتراضي'),
      message: tr('ترجع صيغ التطبيق لـ «{0}»، وتُحذف صيغك.', [
        view.definition.title,
      ]),
      confirmLabel: tr('استعادة'),
    );
    if (!confirmed) return;
    setState(() => _saving = true);
    try {
      await ref.read(smsTemplateServiceProvider).reset(_selected);
      final updated = await ref.read(smsTemplateServiceProvider).get(_selected);
      if (!mounted) return;
      _edit(updated, 0);
      ref.invalidate(smsTemplateViewsProvider);
      _notify(context, tr('استُعيد القالب الافتراضي'));
    } on Object catch (error) {
      if (mounted) _notify(context, tr('تعذّرت استعادة القالب: {0}', [error]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _insertVariable(String variable) {
    final value = _body.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid
        ? value.selection.end
        : value.text.length;
    final token = '{$variable}';
    final text = value.text.replaceRange(start, end, token);
    _body.value = value.copyWith(
      text: text,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    setState(() => _draft = text);
  }

  @override
  Widget build(BuildContext context) {
    final templates = ref.watch(smsTemplateViewsProvider);
    final canEdit = ref.can(PermissionModule.sms, PermissionAction.edit);
    return templates.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّر تحميل قوالب الرسائل'),
        onRetry: () => ref.invalidate(smsTemplateViewsProvider),
      ),
      data: (items) {
        final selected = items.firstWhere(
          (item) => item.definition.key == _selected,
          orElse: () => items.first,
        );
        if (_loadedKey != selected.definition.key) {
          _loadedKey = selected.definition.key;
          _index = 0;
          _draft = selected.wordings.first.text;
          _body.text = _draft;
        }
        final wordings = selected.wordings;
        final isNew = _index >= wordings.length;
        final values = {
          for (final variable in selected.definition.variables)
            variable: _sampleVariable(variable),
        };
        final rendered = SmsTemplateRenderer.fill(_draft, values);
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            ClayCard(
              child: Padding(
                padding: const EdgeInsets.all(ClaySpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ClayDropdown<String>(
                      label: tr('القالب'),
                      value: selected.definition.key,
                      options: [
                        for (final template in items)
                          ClayOption(
                            value: template.definition.key,
                            label: template.definition.title,
                          ),
                      ],
                      onChanged: canEdit
                          ? (key) {
                              if (key == null) return;
                              _edit(
                                items.firstWhere(
                                  (item) => item.definition.key == key,
                                ),
                                0,
                              );
                            }
                          : null,
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    Text(
                      selected.definition.key ==
                              SmsTemplateKeys.attendancePresent
                          ? tr('في تطبيق الوليّ وحده، بلا SMS')
                          : tr(
                              'تتناوب الصيغ المشغّلة: كل رسالة بصيغة غير التي قبلها، والمعلومات نفسها.',
                            ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    for (final (i, wording) in wordings.indexed) ...[
                      Row(
                        children: [
                          ChoiceChip(
                            key: Key('sms-wording-$i'),
                            label: Text(tr('صيغة {0}', [i + 1])),
                            selected: i == _index,
                            onSelected: (_) => _edit(selected, i),
                          ),
                          const Spacer(),
                          ClayToggle(
                            value: wording.on,
                            semanticLabel: tr('استعمال الصيغة {0}', [i + 1]),
                            // تبقى صيغة واحدة مستعملة على الأقل.
                            onChanged:
                                !canEdit ||
                                    _saving ||
                                    (wording.on &&
                                        wordings.where((w) => w.on).length == 1)
                                ? null
                                : (on) => _save([
                                    for (final (j, w) in wordings.indexed)
                                      j == i ? SmsWording(w.text, on: on) : w,
                                  ]),
                          ),
                        ],
                      ),
                      Text(
                        SmsTemplateRenderer.fill(wording.text, values),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: ClaySpacing.sm),
                    ],
                    if (canEdit && !isNew)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () => _edit(selected, wordings.length),
                          icon: const ClayIcon(ClayIcons.add),
                          label: Text(tr('أضف صيغة')),
                        ),
                      ),
                    const SizedBox(height: ClaySpacing.md),
                    TextField(
                      controller: _body,
                      onChanged: (value) => setState(() => _draft = value),
                      readOnly: !canEdit,
                      minLines: 3,
                      maxLines: 7,
                      maxLength: 900,
                      decoration: InputDecoration(
                        labelText: isNew
                            ? tr('صيغة جديدة')
                            : tr('نص الصيغة {0}', [_index + 1]),
                        border: const OutlineInputBorder(),
                        alignLabelWithHint: true,
                      ),
                    ),
                    Text(
                      tr('المتغيرات المتاحة'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    Wrap(
                      spacing: ClaySpacing.xs,
                      runSpacing: ClaySpacing.xs,
                      children: [
                        for (final variable in selected.definition.variables)
                          ActionChip(
                            label: Text('{$variable}'),
                            onPressed: canEdit
                                ? () => _insertVariable(variable)
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: ClaySpacing.lg),
                    Text(
                      tr('المعاينة'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(rendered),
                    Text(
                      tr('{0} حرفاً، يحسبها المتعامل: {1} رسالة', [
                        rendered.length,
                        SmsWording.parts(rendered),
                      ]),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: ClaySpacing.lg),
                    Wrap(
                      spacing: ClaySpacing.sm,
                      runSpacing: ClaySpacing.sm,
                      children: [
                        ClayButton(
                          label: tr('حفظ القالب'),
                          icon: Icons.save_outlined,
                          loading: _saving,
                          onPressed: canEdit && !_saving
                              ? () => _save([
                                  for (final (i, w) in wordings.indexed)
                                    i == _index
                                        ? SmsWording(_draft, on: w.on)
                                        : w,
                                  if (isNew) SmsWording(_draft),
                                ])
                              : null,
                        ),
                        if (!isNew && wordings.length > 1)
                          ClayButton(
                            label: tr('حذف الصيغة'),
                            kind: ClayButtonKind.secondary,
                            icon: ClayIcons.delete,
                            onPressed: canEdit && !_saving
                                ? () async {
                                    final left = [...wordings]
                                      ..removeAt(_index);
                                    if (await _save(left) && mounted) {
                                      setState(() => _loadedKey = null);
                                    }
                                  }
                                : null,
                          ),
                        ClayButton(
                          label: tr('استعادة الافتراضي'),
                          kind: ClayButtonKind.secondary,
                          icon: Icons.restart_alt_outlined,
                          onPressed: canEdit && !_saving
                              ? () => _reset(items)
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// أنواع لا تخرج رسائلها حتى يختار المدير أصحابها.
const Set<String> _askedFirst = {
  SmsTemplateKeys.attendanceLate,
  SmsTemplateKeys.classLate,
};

String _sampleVariable(String key) => switch (key) {
  'school' => tr('مدرسة النجاح'),
  'name' => tr('سمير بن علي'),
  'phone' => '0550123456',
  'email' => '0550123456@school.local',
  'password' => '••••••••',
  'subject' => tr('الرياضيات'),
  'group' => tr('الفوج 1'),
  'schedule' || 'summary' => tr('الأحد 09:00'),
  'date' => '15/11/2026',
  'time' => '09:00',
  'minutes' => '12',
  'room' => '1',
  'receipt' => 'AAA-000001',
  'amount' => '2000',
  'item' => tr('الدورة 1'),
  'cycle' => '1',
  'count' => '5',
  'target' => '12',
  'request' => tr('تغيير موعد الحصة'),
  'note' => tr('يرجى التواصل مع الإدارة'),
  _ => key,
};

ClayTone _tone(SmsStatus status) => switch (status) {
  SmsStatus.pending => ClayTone.info,
  SmsStatus.review => ClayTone.warning,
  SmsStatus.sending => ClayTone.warning,
  SmsStatus.sent => ClayTone.success,
  SmsStatus.failed => ClayTone.danger,
  SmsStatus.cancelled => ClayTone.neutral,
};

String _displayTime(DateTime time) =>
    '${time.day}/${time.month} ${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

void _notify(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
  );
}
