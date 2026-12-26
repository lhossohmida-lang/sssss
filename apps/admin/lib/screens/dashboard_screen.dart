import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'sms_auto_sender.dart';

/// رقم في لوحة التحكم.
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

/// لوحة التحكم على ترتيب أسئلة المدير: ماذا جرى اليوم (لوحة الحبر)، ثم ماذا ينتظرني (مستحقات وخلاص
/// وطلبات)، ثم المدرسة بالأرقام، ومعها إجراءات سريعة ورسم مقبوضات الأسبوع. لا يظهر لكل مستخدم إلا ما يملك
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
              tr('أهلاً {0}', [session.displayName]),
              style: text.headlineSmall,
            ),
          ),
          Text(
            [
              if (school.isNotEmpty) school,
              '${trWeekday(today.weekday)} ${DateKey.of(today)}',
              // رقم الإصدار المثبَّت (للبناء العام فقط): يعرف المدير به أي نسخة يشغّل.
              if (UpdateBuildConfig.release.isNotEmpty)
                tr('الإصدار {0}', [UpdateBuildConfig.release]),
            ].join(' · '),
            style: text.bodyMedium!.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );

    final quick = <_Quick>[
      if (use(PermissionModule.students, PermissionAction.add))
        _Quick(
          icon: ClayIcons.add,
          label: tr('تسجيل تلميذ'),
          path: '/students/new',
        ),
      if (use(PermissionModule.receiveMoney, PermissionAction.use))
        _Quick(
          icon: ClayIcons.payments,
          label: tr('تسجيل دفعة'),
          path: '/payments/new',
        ),
      // الماسح (وماسح الهاتف) لا يظهران هنا (NEXT_PLAN البند 3): يُفتح الماسح من «المزيد»، والقارئ الخارجي يعمل
      // في كل الشاشات (GlobalScanHost).
      if (flags.privateClasses && can(PermissionModule.classes))
        _Quick(
          icon: Icons.class_outlined,
          label: tr('الأقسام'),
          path: '/classes',
          isTab: true,
        ),
      if (can(PermissionModule.attendance))
        _Quick(
          icon: ClayIcons.attendance,
          label: tr('الحضور'),
          path: '/attendance',
        ),
      if (can(PermissionModule.workers))
        _Quick(icon: ClayIcons.workers, label: tr('العمال'), path: '/workers'),
      if (can(PermissionModule.teachers))
        _Quick(
          icon: ClayIcons.teachers,
          label: tr('الأساتذة'),
          path: '/teachers',
        ),
    ];

    Widget body(DashboardStats s) {
      final todayKpis = <_Kpi>[
        if (can(PermissionModule.payments))
          _Kpi(
            icon: ClayIcons.payments,
            label: tr('استُلم اليوم'),
            value: Money.format(s.receivedToday),
            sub: tr('الشهر {0}', [Money.format(s.receivedMonth)]),
            path: '/payments',
            isTab: true,
            tone: ClayTone.success,
          ),
        if (can(PermissionModule.attendance))
          _Kpi(
            icon: ClayIcons.attendance,
            label: tr('حصص اليوم'),
            value: '${s.todaySessions}',
            sub: tr('حاضرون {0}', [s.todayPresent]),
            path: '/attendance',
          ),
      ];
      final waitingKpis = <_Kpi>[
        if (can(PermissionModule.payments))
          _Kpi(
            icon: ClayIcons.dues,
            label: tr('المستحقات'),
            value: Money.format(s.duesTotal),
            sub: tr('{0} تلميذ', [s.duesStudents]),
            path: '/dues',
            tone: s.duesTotal > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.payouts))
          _Kpi(
            icon: ClayIcons.payments,
            label: tr('خلاص الأساتذة'),
            value: Money.format(s.payoutsUnpaid),
            sub: tr('{0} ينتظر التسليم', [s.payoutsUnpaidCount]),
            path: '/payouts',
            tone: s.payoutsUnpaid > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.requests))
          _Kpi(
            icon: ClayIcons.schedule,
            label: tr('طلبات الأساتذة'),
            value: '${s.pendingRequests}',
            sub: tr('معلّقة تنتظر قرارك'),
            path: '/requests',
            tone: s.pendingRequests > 0 ? ClayTone.warning : ClayTone.neutral,
          ),
        if (can(PermissionModule.teachers))
          _Kpi(
            icon: ClayIcons.teachers,
            label: tr('حصص لم يحضرها أستاذها'),
            value: '${s.missedSessions}',
            sub: tr('آخر {0} أيام', [DashboardQueries.windowDays]),
            path: '/teacher-attendance',
            tone: s.missedSessions > 0 ? ClayTone.danger : ClayTone.neutral,
          ),
        if (can(PermissionModule.waiting))
          _Kpi(
            icon: ClayIcons.waiting,
            label: tr('انتظار بلغ حدّه'),
            value: '${s.waitingReady}',
            sub: tr('يمكن فتح فوج'),
            path: '/waiting',
            tone: s.waitingReady > 0 ? ClayTone.info : ClayTone.neutral,
          ),
        if (can(PermissionModule.groups) && s.waitingGroups > 0)
          _Kpi(
            icon: ClayIcons.groups,
            label: tr('أفواج منتظِرة'),
            value: '${s.waitingGroupsReady}',
            sub: tr('اكتمل عددها من {0} · حدّد تاريخ أول حصة', [
              s.waitingGroups,
            ]),
            path: '/groups',
            isTab: true,
            tone: s.waitingGroupsReady > 0 ? ClayTone.info : ClayTone.neutral,
          ),
      ];
      final schoolKpis = <_Kpi>[
        if (can(PermissionModule.students))
          _Kpi(
            icon: ClayIcons.students,
            label: tr('التلاميذ'),
            value: '${s.students}',
            sub: tr('{0} فوج نشط', [s.activeGroups]),
            path: '/students',
            isTab: true,
          ),
        if (can(PermissionModule.teachers))
          _Kpi(
            icon: ClayIcons.teachers,
            label: tr('عدد الأساتذة'),
            value: '${s.teachers}',
            sub: tr('حضر اليوم {0}', [s.teachersPresent]),
            path: '/teachers',
          ),
        if (can(PermissionModule.workers))
          _Kpi(
            icon: ClayIcons.workers,
            label: tr('عدد العمال'),
            value: '${s.workers}',
            sub: tr('في العمل الآن {0} · حضر اليوم {1}', [
              s.workersInside,
              s.workersPresent,
            ]),
            path: '/workers',
          ),
      ];
      // ما فيه شيء ينتظر يسبق ما لا شيء فيه.
      final attention = [
        for (final k in waitingKpis)
          if (k.tone != ClayTone.neutral) k,
        for (final k in waitingKpis)
          if (k.tone == ClayTone.neutral) k,
      ];
      void open(_Kpi k) => k.isTab ? context.go(k.path) : context.push(k.path);
      if (todayKpis.isEmpty &&
          waitingKpis.isEmpty &&
          schoolKpis.isEmpty &&
          quick.isEmpty) {
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            const SmsSenderPrompts(),
            ClayEmptyView(
              title: tr('لا توجد بيانات متاحة'),
              message: tr('اطلب من الإدارة تفعيل الصلاحيات لحسابك'),
              icon: ClayIcons.settings,
            ),
          ],
        );
      }
      final quickActions = Wrap(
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
      );
      final main = [
        if (todayKpis.isNotEmpty) _TodayPanel(kpis: todayKpis, onOpen: open),
        if (quick.isNotEmpty) quickActions,
        if (attention.isNotEmpty) _AttentionList(kpis: attention, onOpen: open),
      ];
      final side = [
        if (schoolKpis.isNotEmpty)
          _SchoolCounts(kpis: schoolKpis, onOpen: open),
        if (can(PermissionModule.payments)) _WeekChart(stats: s),
      ];
      return LayoutBuilder(
        builder: (context, box) {
          final wide =
              box.maxWidth >= 900 && main.isNotEmpty && side.isNotEmpty;
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              header,
              const SmsSenderPrompts(),
              if (use(PermissionModule.settings, PermissionAction.edit))
                const _SchoolKindPrompt(),
              if (canShowClasses(session)) const _HiddenClassesCard(),
              if (context.palette.classic) ...[
                if (quick.isNotEmpty) ...[
                  quickActions,
                  const SizedBox(height: ClaySpacing.lg),
                ],
                _KpiGrid(
                  kpis: [...todayKpis, ...schoolKpis, ...waitingKpis],
                  onOpen: open,
                ),
                if (can(PermissionModule.payments)) ...[
                  const SizedBox(height: ClaySpacing.lg),
                  _WeekChart(stats: s),
                ],
              ] else if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: _Stack(main)),
                    const SizedBox(width: ClaySpacing.xl),
                    Expanded(flex: 2, child: _Stack(side)),
                  ],
                )
              else
                _Stack([...main, ...side]),
            ],
          );
        },
      );
    }

    return stats.when(
      loading: () => const ClaySkeletonList(count: 4, itemExtent: 120),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّر حساب أرقام اللوحة'),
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

  /// مدرسة قائمة (فيها أفواج أو أقسام) لم يُسجَّل اختيارها: يُحفظ ما هي عليه الآن بلا سؤال، ويُفعَّل
  /// ما فيه بيانات منهما فلا تختفي أقسام موجودة أو أفواج موجودة من التطبيق.
  Future<void> _keepCurrent({
    required bool hasGroups,
    required bool hasClasses,
  }) async {
    if (_wroteDefault) return;
    _wroteDefault = true;
    final service = ref.read(settingsServiceProvider);
    final current = await service.load();
    if (current.featuresChosen) return;
    await service.save(
      current.copyWith(
        featuresChosen: true,
        supportGroupsEnabled: current.supportGroupsEnabled || hasGroups,
        privateClassesEnabled: current.privateClassesEnabled || hasClasses,
      ),
      base: current,
    );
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
        base: current,
      );
    } on SettingsValidationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.errors.values.join(tr('، ')))));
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
        if (mounted) {
          unawaited(
            _keepCurrent(
              hasGroups: groups.isNotEmpty,
              hasClasses: classes.isNotEmpty,
            ),
          );
        }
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
            Text(tr('ماذا تقدّم مدرستك؟'), style: text.titleMedium),
            const SizedBox(height: ClaySpacing.xs),
            Text(
              tr(
                'نُظهر لك الشاشات التي تحتاجها فقط. يمكنك تغيير اختيارك متى شئت من الإعدادات.',
              ),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: ClaySpacing.md),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                ClayButton(
                  key: const Key('kind-support'),
                  label: tr('دروس دعم بالأفواج'),
                  kind: ClayButtonKind.secondary,
                  onPressed: _saving
                      ? null
                      : () => _choose(support: true, classes: false),
                ),
                ClayButton(
                  key: const Key('kind-classes'),
                  label: tr('مدرسة خاصة بأقسام'),
                  kind: ClayButtonKind.secondary,
                  onPressed: _saving
                      ? null
                      : () => _choose(support: false, classes: true),
                ),
                ClayButton(
                  key: const Key('kind-both'),
                  label: tr('الاثنان معاً'),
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

/// هل يستطيع صاحب الجلسة إظهار «الأقسام» إن كانت معطّلة؟ من يعدّل الإعدادات وله صلاحية الأقسام
/// (وإلا فعّلها ولم يرها).
bool canShowClasses(AuthSession session) =>
    session.can(PermissionModule.settings, PermissionAction.edit) &&
    session.policy.canAnyOf(PermissionModule.classes);

/// يفعّل أقسام المدرسة الخاصة على كل أجهزة المدرسة، ويقول أين ظهرت خانتها. يكتب مفتاحها وحده.
Future<void> showClasses(BuildContext context, WidgetRef ref) async {
  final wide = MediaQuery.sizeOf(context).width >= ClayBreakpoints.desktop;
  final messenger = ScaffoldMessenger.of(context);
  final service = ref.read(settingsServiceProvider);
  final current = await service.load();
  await service.save(
    current.copyWith(privateClassesEnabled: true),
    base: current,
  );
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          wide
              ? tr('ظهرت «الأقسام» في القائمة الجانبية.')
              : tr('ظهرت «الأقسام» في الشريط أسفل الشاشة.'),
        ),
      ),
    );
}

/// هل اختار صاحب هذا الجهاز «أبقها مخفية»؟ تفضيل محلي لا يُزامَن.
final _keepClassesHiddenProvider = StreamProvider.autoDispose<bool>(
  (ref) =>
      DevicePreferences(ref.watch(runtimeProvider).db)
          .watch(_HiddenClassesCard._keepHiddenKey)
          .map((value) => value != null),
);

/// في المدرسة أقسام وخانتها معطّلة: بطاقة تقول ذلك وتعيدها بضغطة. لا تُعاد بصمت، فقد يكون المدير
/// أطفأها عمداً؛ ومن أرادها مخفية أخفى البطاقة على جهازه، وتبقى له طريقها في «المزيد».
class _HiddenClassesCard extends ConsumerWidget {
  const _HiddenClassesCard();

  static const String _keepHiddenKey = 'keep_classes_hidden';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(schoolSettingsProvider).value;
    final keepHidden = ref.watch(_keepClassesHiddenProvider).value;
    // قبل اختيار نوع المدرسة يتولى الأمر [_SchoolKindPrompt].
    if (settings == null || keepHidden == null || !settings.featuresChosen) {
      return const SizedBox.shrink();
    }
    Future<void> remember(String? value) =>
        DevicePreferences(ref.read(runtimeProvider).db)
            .write(_keepHiddenKey, value);
    if (settings.privateClassesEnabled) {
      // ظهرت من جديد: يُنسى الإخفاء القديم، فإن أُطفئت لاحقاً دون علم صاحب الجهاز عادت البطاقة.
      if (keepHidden) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) unawaited(remember(null));
        });
      }
      return const SizedBox.shrink();
    }
    final count = ref.watch(classesProvider).value?.length ?? 0;
    if (keepHidden || count == 0) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('أقسام مخفية في مدرستك: {0}', [count]),
              style: text.titleMedium,
            ),
            const SizedBox(height: ClaySpacing.xs),
            Text(
              tr(
                'خانة «الأقسام» معطّلة في إعدادات المدرسة، فلا تظهر على أي جهاز. بيانات الأقسام كلها محفوظة.',
              ),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: ClaySpacing.md),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                ClayButton(
                  label: tr('إظهار الأقسام'),
                  onPressed: () => showClasses(context, ref),
                ),
                ClayButton(
                  label: tr('أبقها مخفية'),
                  kind: ClayButtonKind.secondary,
                  onPressed: () => remember('1'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// أرقام الشكل المعروف: بطاقة لكل رقم، اثنتان في الصف على الهاتف.
class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.kpis, required this.onOpen});

  final List<_Kpi> kpis;
  final void Function(_Kpi kpi) onOpen;

  /// ترتيب البطاقات كما عرفه المدير: من في المدرسة اليوم، ثم المال، ثم ما ينتظر.
  static const _order = [
    '/attendance',
    '/students',
    '/teachers',
    '/workers',
    '/payments',
    '/dues',
    '/payouts',
    '/waiting',
    '/groups',
    '/requests',
    '/teacher-attendance',
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 868
          ? 4
          : box.maxWidth >= 568
          ? 3
          : 2;
      const gap = ClaySpacing.md;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final path in _order)
            for (final k in kpis.where((k) => k.path == path))
              SizedBox(
                width: (box.maxWidth - gap * (columns - 1)) / columns,
                child: _KpiCard(kpi: k, onTap: () => onOpen(k)),
              ),
        ],
      );
    },
  );
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.kpi, required this.onTap});

  final _Kpi kpi;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return ClayCard(
      onTap: onTap,
      semanticLabel: _spoken(kpi),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClayIcon(
            kpi.icon,
            color: kpi.tone == ClayTone.neutral
                ? p.accent
                : ClayBadge.colorOf(p, kpi.tone),
          ),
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

/// أقسام الشاشة متباعدة تحت بعضها.
class _Stack extends StatelessWidget {
  const _Stack(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, child) in children.indexed) ...[
        if (i > 0) const SizedBox(height: ClaySpacing.xl),
        child,
      ],
    ],
  );
}

String _spoken(_Kpi k) =>
    '${k.label}: ${k.value}${k.sub == null ? '' : tr('، {0}', [k.sub])}';

/// أرقام اليوم على لوحة الحبر: أول ما تقع عليه عين المدير.
class _TodayPanel extends StatelessWidget {
  const _TodayPanel({required this.kpis, required this.onOpen});

  final List<_Kpi> kpis;
  final void Function(_Kpi kpi) onOpen;

  @override
  Widget build(BuildContext context) => ClayPanel(
    padding: const EdgeInsets.all(ClaySpacing.xs),
    child: Builder(
      builder: (context) {
        final text = Theme.of(context).textTheme;
        final p = context.palette;
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, k) in kpis.indexed)
                Expanded(
                  flex: i == 0 ? 3 : 2,
                  child: Semantics(
                    button: true,
                    label: _spoken(k),
                    excludeSemantics: true,
                    child: ClayPressable(
                      onTap: () => onOpen(k),
                      radius: ClayRadius.md,
                      builder: (context, state) => DecoratedBox(
                        decoration: BoxDecoration(
                          color: state.hovered || state.pressed
                              ? p.text.withValues(alpha: 0.08)
                              : null,
                          borderRadius: BorderRadius.circular(ClayRadius.md),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(ClaySpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                k.label,
                                style: text.bodyMedium!.copyWith(
                                  color: p.textMuted,
                                ),
                              ),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(k.value, style: text.displaySmall),
                              ),
                              if (k.sub != null)
                                Text(k.sub!, style: text.bodySmall),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// ما ينتظر المدير: صف لكل أمر برقمه، وما لا شيء فيه باهت في آخر القائمة.
class _AttentionList extends StatelessWidget {
  const _AttentionList({required this.kpis, required this.onOpen});

  final List<_Kpi> kpis;
  final void Function(_Kpi kpi) onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('يحتاج متابعتك'), style: text.titleMedium),
        const SizedBox(height: ClaySpacing.sm),
        ClayContainer.flat(
          radius: ClayRadius.lg,
          child: Column(
            children: [
              for (final (i, k) in kpis.indexed) ...[
                if (i > 0) Divider(height: 1, color: p.outline),
                Semantics(
                  button: true,
                  label: _spoken(k),
                  excludeSemantics: true,
                  child: ClayPressable(
                    onTap: () => onOpen(k),
                    radius: ClayRadius.md,
                    builder: (context, state) => ColoredBox(
                      color: state.hovered || state.pressed
                          ? p.accent.withValues(alpha: 0.05)
                          : Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ClaySpacing.lg,
                          vertical: ClaySpacing.md,
                        ),
                        child: Row(
                          children: [
                            ClayIcon(
                              k.icon,
                              size: 22,
                              color: ClayBadge.colorOf(p, k.tone),
                            ),
                            const SizedBox(width: ClaySpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(k.label, style: text.titleSmall),
                                  if (k.sub != null)
                                    Text(
                                      k.sub!,
                                      style: text.bodySmall!.copyWith(
                                        color: p.textMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: ClaySpacing.sm),
                            Text(
                              k.value,
                              style: text.titleLarge!.copyWith(
                                color: ClayBadge.colorOf(p, k.tone),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// المدرسة بالأرقام: من فيها، ومن حضر منهم اليوم.
class _SchoolCounts extends StatelessWidget {
  const _SchoolCounts({required this.kpis, required this.onOpen});

  final List<_Kpi> kpis;
  final void Function(_Kpi kpi) onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, k) in kpis.indexed) ...[
            if (i > 0) const SizedBox(width: ClaySpacing.sm),
            Expanded(
              child: ClayCard(
                flat: true,
                onTap: () => onOpen(k),
                semanticLabel: _spoken(k),
                padding: const EdgeInsets.all(ClaySpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k.value, style: text.headlineSmall),
                    Text(k.label, style: text.titleSmall),
                    if (k.sub != null)
                      Text(
                        k.sub!,
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                  ],
                ),
              ),
            ),
          ],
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
      title: tr('مقبوضات آخر {0} أيام', [DashboardQueries.windowDays]),
      subtitle: tr('المجموع {0}', [Money.format(stats.weekTotal)]),
      isEmpty: stats.weekTotal == 0,
      height: 160,
      chart: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final day in stats.weekReceipts)
            Expanded(
              child: Semantics(
                label:
                    '${trWeekday(DateKey.weekday(day.date))}: '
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
