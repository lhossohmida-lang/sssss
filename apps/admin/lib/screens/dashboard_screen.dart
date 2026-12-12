import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// بطاقة رقم في لوحة التحكم.
class _Kpi {
  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    required this.path,
    this.sub,
    this.tone = ClayTone.neutral,
    this.isTab = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String path;
  final String? sub;
  final ClayTone tone;

  /// هل المسار تبويب (يُنتقل إليه) لا صفحة (تُدفع)؟
  final bool isTab;
}

/// إجراء سريع.
class _Quick {
  const _Quick({
    required this.icon,
    required this.label,
    required this.path,
    this.isTab = false,
  });

  final IconData icon;
  final String label;
  final String path;

  /// هل المسار تبويب (يُنتقل إليه) لا صفحة (تُدفع)؟
  final bool isTab;
}

/// لوحة التحكم: أرقام اليوم (حصص وحضور ومقبوضات ومستحقات وخلاص وانتظار)
/// وإجراءات سريعة ورسم مقبوضات الأسبوع. لا يظهر لكل مستخدم إلا ما يملك
/// صلاحية عرضه؛ والعامل بلا صلاحيات يرى رسالة بدل الأرقام.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final session = ref.watch(sessionProvider.select((s) => s.value));
    final school = ref.watch(schoolNameProvider).value ?? '';
    final stats = ref.watch(dashboardProvider);
    final flags = ref.watch(featureFlagsProvider);
    if (session == null) return const ClayLoadingView();
    final policy = session.policy;
    bool can(PermissionModule m) => policy.canAnyOf(m);
    bool use(PermissionModule m, PermissionAction a) => policy.can(m, a);

    final today = DateTime.now();
    final header = Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ضغطة مطوّلة على الترحيب تفتح واجهة المطوّر (بكلمة سره).
          GestureDetector(
            onLongPress: () => context.push('/developer'),
            child: Text(
              'أهلاً ${session.displayName}',
              style: text.headlineSmall,
            ),
          ),
          Text(
            [
              if (school.isNotEmpty) school,
              '${GroupService.weekdayName(today.weekday)} ${DateKey.of(today)}',
              // رقم الإصدار المثبَّت (للبناء العام فقط): يعرف المدير به أي نسخة يشغّل.
              if (UpdateBuildConfig.release.isNotEmpty)
                'الإصدار ${UpdateBuildConfig.release}',
            ].join(' · '),
            style: text.bodyMedium!.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );

    final quick = <_Quick>[
      if (use(PermissionModule.students, PermissionAction.add))
        const _Quick(
          icon: ClayIcons.add,
          label: 'تسجيل تلميذ',
          path: '/students/new',
        ),
      if (use(PermissionModule.receiveMoney, PermissionAction.use))
        const _Quick(
          icon: ClayIcons.payments,
          label: 'تسجيل دفعة',
          path: '/payments/new',
        ),
      // الماسح (وماسح الهاتف) لا يظهران هنا (NEXT_PLAN البند 3): يُفتح الماسح من «المزيد»، والقارئ الخارجي يعمل
      // في كل الشاشات (GlobalScanHost).
      if (flags.privateClasses && can(PermissionModule.classes))
        const _Quick(
          icon: Icons.class_outlined,
          label: 'الأقسام',
          path: '/classes',
          isTab: true,
        ),
      if (can(PermissionModule.attendance))
        const _Quick(
          icon: ClayIcons.attendance,
          label: 'الحضور',
          path: '/attendance',
        ),
      if (can(PermissionModule.workers))
        const _Quick(
          icon: ClayIcons.workers,
          label: 'العمال',
          path: '/workers',
        ),
      if (can(PermissionModule.teachers))
        const _Quick(
          icon: ClayIcons.teachers,
          label: 'الأساتذة',
          path: '/teachers',
        ),
    ];

    Widget body(DashboardStats s) {
      final kpis = <_Kpi>[
        if (can(PermissionModule.attendance))
          _Kpi(
            icon: ClayIcons.attendance,
            label: 'حصص اليوم',
            value: '${s.todaySessions}',
            sub: 'حاضرون ${s.todayPresent}',
            path: '/attendance',
          ),
        if (can(PermissionModule.students))
          _Kpi(
            icon: ClayIcons.students,
            label: 'التلاميذ',
            value: '${s.students}',
            sub: '${s.activeGroups} فوج نشط',
            path: '/students',
            isTab: true,
          ),
        if (can(PermissionModule.teachers))
          _Kpi(
            icon: ClayIcons.teachers,
            label: 'عدد الأساتذة',
            value: '${s.teachers}',
            sub: 'حضر اليوم ${s.teachersPresent}',
            path: '/teachers',
          ),
        if (can(PermissionModule.workers))
          _Kpi(
            icon: ClayIcons.workers,
            label: 'عدد العمال',
            value: '${s.workers}',
            sub:
                'في العمل الآن ${s.workersInside} · حضر اليوم ${s.workersPresent}',
            path: '/workers',
          ),
        if (can(PermissionModule.payments))
          _Kpi(
            icon: ClayIcons.payments,
            label: 'استُلم اليوم',
            value: Money.format(s.receivedToday),
            sub: 'الشهر ${Money.format(s.receivedMonth)}',
            path: '/payments',
            isTab: true,
            tone: ClayTone.success,
          ),
        if (can(PermissionModule.payments))
          _Kpi(
            icon: ClayIcons.dues,
            label: 'المستحقات',
            value: Money.format(s.duesTotal),
            sub: '${s.duesStudents} تلميذ',
            path: '/dues',
            tone: s.duesTotal > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.payouts))
          _Kpi(
            icon: ClayIcons.payments,
            label: 'خلاص الأساتذة',
            value: Money.format(s.payoutsUnpaid),
            sub: '${s.payoutsUnpaidCount} ينتظر التسليم',
            path: '/payouts',
            tone: s.payoutsUnpaid > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.waiting))
          _Kpi(
            icon: ClayIcons.waiting,
            label: 'انتظار بلغ حدّه',
            value: '${s.waitingReady}',
            sub: 'يمكن فتح فوج',
            path: '/waiting',
            tone: s.waitingReady > 0 ? ClayTone.info : ClayTone.neutral,
          ),
        if (can(PermissionModule.groups) && s.waitingGroups > 0)
          _Kpi(
            icon: ClayIcons.groups,
            label: 'أفواج منتظِرة',
            value: '${s.waitingGroupsReady}',
            sub: 'اكتمل عددها من ${s.waitingGroups} · حدّد تاريخ أول حصة',
            path: '/groups',
            isTab: true,
            tone: s.waitingGroupsReady > 0 ? ClayTone.info : ClayTone.neutral,
          ),
        if (can(PermissionModule.requests))
          _Kpi(
            icon: ClayIcons.schedule,
            label: 'طلبات الأساتذة',
            value: '${s.pendingRequests}',
            sub: 'معلّقة تنتظر قرارك',
            path: '/requests',
            tone: s.pendingRequests > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.teachers))
          _Kpi(
            icon: ClayIcons.teachers,
            label: 'حصص لم يحضرها أستاذها',
            value: '${s.missedSessions}',
            sub: 'آخر ${DashboardQueries.windowDays} أيام',
            path: '/teacher-attendance',
            tone: s.missedSessions > 0 ? ClayTone.danger : ClayTone.neutral,
          ),
      ];
      if (kpis.isEmpty && quick.isEmpty) {
        return const ClayEmptyView(
          title: 'لا توجد بيانات متاحة',
          message: 'اطلب من الإدارة تفعيل الصلاحيات لحسابك',
          icon: ClayIcons.settings,
        );
      }
      return LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 900
              ? 4
              : box.maxWidth >= 600
              ? 3
              : 2;
          const gap = ClaySpacing.md;
          final width =
              (box.maxWidth -
                  ClaySpacing.screenPadding * 2 -
                  gap * (columns - 1)) /
              columns;
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              header,
              if (use(PermissionModule.settings, PermissionAction.edit))
                const _SchoolKindPrompt(),
              if (quick.isNotEmpty) ...[
                Wrap(
                  spacing: ClaySpacing.sm,
                  runSpacing: ClaySpacing.sm,
                  children: [
                    for (final q in quick)
                      ClayButton(
                        label: q.label,
                        icon: q.icon,
                        kind: ClayButtonKind.secondary,
                        onPressed: () =>
                            q.isTab ? context.go(q.path) : context.push(q.path),
                      ),
                  ],
                ),
                const SizedBox(height: ClaySpacing.lg),
              ],
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final k in kpis)
                    SizedBox(
                      width: width,
                      child: _KpiCard(
                        kpi: k,
                        onTap: () =>
                            k.isTab ? context.go(k.path) : context.push(k.path),
                      ),
                    ),
                ],
              ),
              if (can(PermissionModule.payments)) ...[
                const SizedBox(height: ClaySpacing.lg),
                _WeekChart(stats: s),
              ],
            ],
          );
        },
      );
    }

    return stats.when(
      loading: () => const ClaySkeletonList(count: 4, itemExtent: 120),
      error: (_, _) => ClayErrorView(
        message: 'تعذّر حساب أرقام اللوحة',
        onRetry: () => ref.invalidate(dashboardProvider),
      ),
      data: body,
    );
  }
}

/// سؤال أول تشغيل: ماذا تقدّم المدرسة؟ يظهر لمن يعدّل الإعدادات ما دام لم يُختر بعد ولا أفواج
/// ولا أقسام في المدرسة. المدرسة القائمة بأفواجها لا تُسأل: يُكتب اختيارها بصمت (أفواج الدعم وحدها،
/// كما كانت) فلا يظهر السؤال لاحقاً حتى لو حُذفت أفواجها كلها. بطاقة في اللوحة لا حوار يحجبها، كي
/// يبقى التطبيق قابلاً للتصفح قبل الاختيار.
class _SchoolKindPrompt extends ConsumerStatefulWidget {
  const _SchoolKindPrompt();

  @override
  ConsumerState<_SchoolKindPrompt> createState() => _SchoolKindPromptState();
}

class _SchoolKindPromptState extends ConsumerState<_SchoolKindPrompt> {
  bool _saving = false;
  bool _wroteDefault = false;

  /// مدرسة قائمة (فيها أفواج أو أقسام) لم يُسجَّل اختيارها: يُحفظ ما هي عليه الآن بلا سؤال.
  Future<void> _keepCurrent() async {
    if (_wroteDefault) return;
    _wroteDefault = true;
    final service = ref.read(settingsServiceProvider);
    final current = await service.load();
    if (current.featuresChosen) return;
    await service.save(current.copyWith(featuresChosen: true));
  }

  Future<void> _choose({required bool support, required bool classes}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final service = ref.read(settingsServiceProvider);
      final current = await service.load();
      await service.save(
        current.copyWith(
          supportGroupsEnabled: support,
          privateClassesEnabled: classes,
          featuresChosen: true,
        ),
      );
    } on SettingsValidationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.errors.values.join('، '))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(schoolSettingsProvider).value;
    final groups = ref.watch(groupsProvider).value;
    final classes = ref.watch(classesProvider).value;
    if (settings == null ||
        settings.featuresChosen ||
        groups == null ||
        classes == null) {
      return const SizedBox.shrink();
    }
    if (groups.isNotEmpty || classes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_keepCurrent());
      });
      return const SizedBox.shrink();
    }
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('ماذا تقدّم مدرستك؟', style: text.titleMedium),
            const SizedBox(height: ClaySpacing.xs),
            Text(
              'نُظهر لك الشاشات التي تحتاجها فقط. يمكنك تغيير اختيارك متى شئت '
              'من الإعدادات.',
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: ClaySpacing.md),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                ClayButton(
                  key: const Key('kind-support'),
                  label: 'دروس دعم بالأفواج',
                  kind: ClayButtonKind.secondary,
                  onPressed: _saving
                      ? null
                      : () => _choose(support: true, classes: false),
                ),
                ClayButton(
                  key: const Key('kind-classes'),
                  label: 'مدرسة خاصة بأقسام',
                  kind: ClayButtonKind.secondary,
                  onPressed: _saving
                      ? null
                      : () => _choose(support: false, classes: true),
                ),
                ClayButton(
                  key: const Key('kind-both'),
                  label: 'الاثنان معاً',
                  kind: ClayButtonKind.secondary,
                  onPressed: _saving
                      ? null
                      : () => _choose(support: true, classes: true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.kpi, required this.onTap});

  final _Kpi kpi;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final color = switch (kpi.tone) {
      ClayTone.success => p.status.success,
      ClayTone.warning => p.status.warning,
      ClayTone.danger => p.status.danger,
      ClayTone.info => p.status.info,
      ClayTone.excused => p.status.excused,
      ClayTone.neutral => p.accent,
    };
    return ClayCard(
      onTap: onTap,
      semanticLabel:
          '${kpi.label}: ${kpi.value}'
          '${kpi.sub == null ? '' : '، ${kpi.sub}'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(kpi.icon, color: color),
          const SizedBox(height: ClaySpacing.sm),
          Text(
            kpi.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.headlineSmall,
          ),
          Text(kpi.label, style: text.titleSmall),
          if (kpi.sub != null)
            Text(kpi.sub!, style: text.bodySmall!.copyWith(color: p.textMuted)),
        ],
      ),
    );
  }
}

/// أعمدة مقبوضات آخر 7 أيام، اليوم آخرها.
class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.stats});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final max = stats.weekReceipts.fold<int>(
      0,
      (m, d) => d.amount > m ? d.amount : m,
    );
    return ClayChartCard(
      title: 'مقبوضات آخر ${DashboardQueries.windowDays} أيام',
      subtitle: 'المجموع ${Money.format(stats.weekTotal)}',
      isEmpty: stats.weekTotal == 0,
      height: 160,
      chart: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final day in stats.weekReceipts)
            Expanded(
              child: Semantics(
                label:
                    '${GroupService.weekdayName(DateKey.weekday(day.date))}: '
                    '${Money.format(day.amount)}',
                excludeSemantics: true,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          heightFactor: max == 0
                              ? 0.02
                              : (day.amount / max).clamp(0.02, 1.0),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: p.accent,
                              borderRadius: BorderRadius.circular(
                                ClayRadius.sm,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      '${int.parse(day.date.substring(8))}',
                      style: text.labelSmall,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
