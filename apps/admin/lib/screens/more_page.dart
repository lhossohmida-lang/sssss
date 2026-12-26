import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'dashboard_screen.dart' show canShowClasses, showClasses;

/// مجموعة أقسام في قائمة «المزيد».
enum MoreSection {
  teaching('التعليم'),
  finance('المالية'),
  team('الفريق'),
  system('النظام');

  const MoreSection(this._title);

  final String _title;

  String get title => tr(_title);
}

/// قسم في قائمة «المزيد».
class MoreEntry {
  const MoreEntry({
    required this.label,
    required this.icon,
    required this.path,
    required this.section,
    this.requires,
    this.anyActions,
    this.requiredPermissions = const {},
    this.anyPermissions,
    this.ownerOnly = false,
    this.features = const {},
    this.isTab = false,
    this.wideOnly = false,
    this.phoneOnly = false,
  });

  final String label;
  final IconData icon;

  /// مسار صفحته (`AppPage`).
  final String path;

  /// المجموعة التي يُعرض تحت عنوانها.
  final MoreSection section;

  /// الوحدة التي يشترطها ظهور القسم.
  final PermissionModule? requires;

  /// أحد هذه الأفعال يكفي لإظهار هذا القسم.
  final Set<PermissionAction>? anyActions;

  /// صلاحيات إضافية مطلوبة لإظهار القسم عند جمعه بين وحدات.
  final Map<PermissionModule, PermissionAction> requiredPermissions;

  /// أحد هذه الأذونات يكفي لعرض قسم يجمع بيانات من وحدات متعددة.
  final Map<PermissionModule, PermissionAction>? anyPermissions;

  /// الأقسام السحابية الحساسة لصاحب المدرسة وحده.
  final bool ownerOnly;

  /// أنواع الدراسة التي يشترط ظهوره تفعيلها كلها.
  final Set<SchoolFeature> features;

  /// مساره تبويب لا مكان له في الشريط: يُفتح بالانتقال إليه لا فوق «المزيد».
  final bool isTab;

  /// يظهر على الشاشات العريضة فقط (على الهاتف له تبويب في الشريط).
  final bool wideOnly;

  /// يظهر على الهاتف فقط (على الحاسوب له مكان في القائمة الجانبية).
  final bool phoneOnly;
}

/// أقسام «المزيد» مجمّعة؛ كل مهمة لاحقة تضيف قسمها مع صفحته في `adminPages`.
List<MoreEntry> get moreEntries => [
  MoreEntry(
    label: tr('الحضور'),
    icon: ClayIcons.attendance,
    path: '/attendance',
    section: MoreSection.teaching,
    requires: PermissionModule.attendance,
  ),
  MoreEntry(
    label: tr('المتأخرون في رسوم الأقسام'),
    icon: Icons.schedule_send_outlined,
    path: '/classes/late',
    section: MoreSection.finance,
    requires: PermissionModule.classes,
    features: {SchoolFeature.privateClasses},
  ),
  MoreEntry(
    label: tr('الجدول الأسبوعي'),
    icon: ClayIcons.schedule,
    path: '/schedule',
    section: MoreSection.teaching,
    requires: PermissionModule.groups,
    features: {SchoolFeature.supportGroups},
  ),
  MoreEntry(
    label: tr('قوائم الانتظار'),
    icon: ClayIcons.waiting,
    path: '/waiting',
    section: MoreSection.teaching,
    requires: PermissionModule.waiting,
    features: {SchoolFeature.supportGroups},
  ),
  MoreEntry(
    label: tr('الماسح'),
    icon: ClayIcons.scan,
    path: '/scanner',
    section: MoreSection.teaching,
    requires: PermissionModule.scanner,
    // على الهاتف الماسح تبويب في الشريط، فلا يتكرر هنا.
    wideOnly: true,
  ),
  MoreEntry(
    label: tr('دليل الهواتف'),
    icon: Icons.contacts_outlined,
    path: '/contacts',
    section: MoreSection.teaching,
    requires: PermissionModule.students,
  ),
  MoreEntry(
    label: tr('المدفوعات'),
    icon: ClayIcons.payments,
    path: '/payments',
    section: MoreSection.finance,
    requires: PermissionModule.payments,
    // على الحاسوب المدفوعات في القائمة الجانبية، فلا تتكرر هنا.
    isTab: true,
    phoneOnly: true,
  ),
  MoreEntry(
    label: tr('المستحقات'),
    icon: ClayIcons.dues,
    path: '/dues',
    section: MoreSection.finance,
    requires: PermissionModule.payments,
  ),
  MoreEntry(
    label: tr('حقوق التسجيل'),
    icon: ClayIcons.payments,
    path: '/fees',
    section: MoreSection.finance,
    requires: PermissionModule.payments,
  ),
  MoreEntry(
    label: tr('المصاريف'),
    icon: ClayIcons.expenses,
    path: '/expenses',
    section: MoreSection.finance,
    requires: PermissionModule.expenses,
    anyActions: {
      PermissionAction.view,
      PermissionAction.add,
      PermissionAction.edit,
      PermissionAction.delete,
    },
  ),
  MoreEntry(
    label: tr('التقرير الشهري'),
    icon: ClayIcons.payments,
    path: '/monthly-report',
    section: MoreSection.finance,
    requires: PermissionModule.payments,
    anyActions: {PermissionAction.view},
    requiredPermissions: {
      PermissionModule.expenses: PermissionAction.view,
      PermissionModule.payouts: PermissionAction.view,
    },
  ),
  MoreEntry(
    label: tr('خلاص الأساتذة'),
    icon: ClayIcons.payments,
    path: '/payouts',
    section: MoreSection.finance,
    requires: PermissionModule.payouts,
  ),
  MoreEntry(
    label: tr('ديون الأساتذة والعمال'),
    icon: ClayIcons.dues,
    path: '/staff-debts',
    section: MoreSection.finance,
    requires: PermissionModule.payouts,
    ownerOnly: true,
  ),
  MoreEntry(
    label: tr('المحادثات'),
    icon: ClayIcons.chat,
    path: '/chat',
    section: MoreSection.team,
    requires: PermissionModule.chat,
    anyActions: {PermissionAction.view, PermissionAction.edit},
  ),
  MoreEntry(
    label: tr('طلبات التسجيل'),
    icon: ClayIcons.students,
    path: '/join-requests',
    section: MoreSection.team,
    requires: PermissionModule.requests,
  ),
  MoreEntry(
    label: tr('حسابات الأولياء'),
    icon: ClayIcons.parents,
    path: '/guardians',
    section: MoreSection.team,
    requires: PermissionModule.students,
  ),
  MoreEntry(
    label: tr('ملاحظات الأساتذة'),
    icon: ClayIcons.chat,
    path: '/notes',
    section: MoreSection.team,
    requires: PermissionModule.students,
  ),
  MoreEntry(
    label: tr('النشاطات والفعاليات'),
    icon: Icons.celebration_outlined,
    path: '/activities',
    section: MoreSection.team,
    anyPermissions: {
      PermissionModule.events: PermissionAction.view,
      PermissionModule.groups: PermissionAction.view,
    },
  ),
  MoreEntry(
    label: tr('طلبات الأساتذة'),
    icon: ClayIcons.schedule,
    path: '/requests',
    section: MoreSection.team,
    requires: PermissionModule.requests,
  ),
  MoreEntry(
    label: tr('الأساتذة'),
    icon: ClayIcons.teachers,
    path: '/teachers',
    section: MoreSection.team,
    requires: PermissionModule.teachers,
  ),
  MoreEntry(
    label: tr('حضور الأساتذة'),
    icon: ClayIcons.attendance,
    path: '/teacher-attendance',
    section: MoreSection.team,
    requires: PermissionModule.teachers,
  ),
  MoreEntry(
    label: tr('العمال وحضورهم'),
    icon: ClayIcons.workers,
    path: '/workers',
    section: MoreSection.team,
    requires: PermissionModule.workers,
  ),
  MoreEntry(
    label: tr('النقل'),
    icon: ClayIcons.transport,
    path: '/transport',
    section: MoreSection.team,
    requires: PermissionModule.transport,
    anyActions: {
      PermissionAction.view,
      PermissionAction.add,
      PermissionAction.edit,
      PermissionAction.delete,
    },
  ),
  MoreEntry(
    label: tr('الإحصائيات'),
    icon: Icons.query_stats_outlined,
    path: '/statistics',
    section: MoreSection.finance,
    anyPermissions: {
      PermissionModule.payments: PermissionAction.view,
      PermissionModule.expenses: PermissionAction.view,
      PermissionModule.payouts: PermissionAction.view,
      PermissionModule.attendance: PermissionAction.view,
      PermissionModule.students: PermissionAction.view,
      PermissionModule.groups: PermissionAction.view,
    },
  ),
  MoreEntry(
    label: tr('المواد'),
    icon: ClayIcons.subjects,
    path: '/subjects',
    section: MoreSection.system,
    requires: PermissionModule.subjects,
  ),
  MoreEntry(
    label: tr('القاعات'),
    icon: ClayIcons.rooms,
    path: '/rooms',
    section: MoreSection.system,
    requires: PermissionModule.rooms,
  ),
  MoreEntry(
    label: tr('الرسائل القصيرة'),
    icon: ClayIcons.sms,
    path: '/sms',
    section: MoreSection.system,
    requires: PermissionModule.sms,
  ),
  MoreEntry(
    label: tr('الإعدادات'),
    icon: ClayIcons.settings,
    path: '/settings',
    section: MoreSection.system,
    requires: PermissionModule.settings,
  ),
  MoreEntry(
    label: tr('سجل العمليات'),
    icon: ClayIcons.audit,
    path: '/audit',
    section: MoreSection.system,
    requires: PermissionModule.audit,
  ),
  const MoreEntry(
    label: 'Google Drive',
    icon: Icons.cloud_upload_outlined,
    path: '/drive',
    section: MoreSection.system,
    requires: PermissionModule.settings,
    ownerOnly: true,
  ),
];

/// عنصر في عرض «المزيد»: عنوان مجموعة أو قسم.
sealed class _Row {
  const _Row();
}

class _Header extends _Row {
  const _Header(this.title);

  final String title;
}

class _Entry extends _Row {
  const _Entry(this.entry);

  final MoreEntry entry;
}

/// بطاقة «حسابي» أعلى القائمة لكل مستخدم: اسمه ودوره، وفيها كلمة السر ورقم الدخول
/// والتحديث والخروج.
class _AccountRow extends _Row {
  const _AccountRow(this.name, this.role);

  final String name;
  final String role;
}

/// «دليل الاستخدام» بعد بطاقة «حسابي»: دروس قصيرة تعلّم استعمال التطبيق.
class _HelpRow extends _Row {
  const _HelpRow();
}

/// «الأقسام (غير مفعّلة)» أول «التعليم»: من يبحث عن خانة الأقسام في مدرسة عطّلتها يجدها هنا ويفعّلها.
class _ClassesOffRow extends _Row {
  const _ClassesOffRow();
}

/// قائمة «المزيد»: الأقسام التي لا يتسع لها الشريط السفلي مجمّعة بعناوين،
/// وتظهر لكل مستخدم ما يملك صلاحيته فقط، والمجموعة الفارغة تختفي بعنوانها.
/// وأعلاها بطاقة «حسابي» لكل مستخدم.
class MorePage extends ConsumerWidget {
  const MorePage({super.key});

  static Widget _accountTile(
    BuildContext context,
    _AccountRow row, {
    bool padded = true,
  }) {
    final tile = ClayListTile(
      leading: ClayIcon(
        Icons.account_circle_outlined,
        color: context.palette.accent,
      ),
      title: tr('حسابي'),
      subtitle: row.name.isEmpty ? row.role : '${row.name} · ${row.role}',
      onTap: () => context.push(AppRoutes.account),
      trailing: const [ClayIcon(Icons.chevron_left_outlined)],
    );
    return padded
        ? Padding(
            padding: const EdgeInsets.fromLTRB(
              ClaySpacing.screenPadding,
              ClaySpacing.screenPadding,
              ClaySpacing.screenPadding,
              0,
            ),
            child: tile,
          )
        : tile;
  }

  static Widget _helpTile(BuildContext context) => ClayListTile(
    leading: ClayIcon(ClayIcons.help, color: context.palette.accent),
    title: tr('دليل الاستخدام'),
    subtitle: tr('دروس قصيرة تعلّمك استعمال التطبيق'),
    onTap: () => context.push(HelpRoutes.list),
    trailing: const [ClayIcon(Icons.chevron_left_outlined)],
  );

  static Widget _classesOffTile(BuildContext context, WidgetRef ref) =>
      ClayListTile(
        leading: ClayIcon(
          Icons.class_outlined,
          color: context.palette.textMuted,
        ),
        title: tr('الأقسام (غير مفعّلة)'),
        subtitle: tr('اضغط لتظهر خانتها في التطبيق'),
        onTap: () async {
          final ok = await showClayConfirm(
            context,
            title: tr('تفعيل الأقسام'),
            message: tr(
              '«الأقسام» للمدرسة الخاصة: سنوات دراسية وأقسام ببرنامج أسبوعي. تفعيلها يُظهر خانتها على كل أجهزة المدرسة، ولا يغيّر الأفواج ولا أي بيانات. ويمكنك إيقافها متى شئت من الإعدادات.',
            ),
            confirmLabel: tr('تفعيل'),
          );
          if (ok && context.mounted) await showClasses(context, ref);
        },
        trailing: const [ClayIcon(Icons.chevron_left_outlined)],
      );

  /// الشكل المعروف: قائمة واحدة، سطر لكل قسم.
  static Widget _classic(
    BuildContext context,
    WidgetRef ref,
    List<_Row> rows,
    int pendingRequests,
  ) => ListView.builder(
    padding: const EdgeInsets.all(ClaySpacing.screenPadding),
    itemCount: rows.length,
    itemExtentBuilder: (i, _) =>
        ClayRows.scaled(context, rows[i] is _Header ? 48 : 84),
    itemBuilder: (context, i) => switch (rows[i]) {
      final _AccountRow row => _accountTile(context, row, padded: false),
      _HelpRow() => _helpTile(context),
      _ClassesOffRow() => _classesOffTile(context, ref),
      _Header(:final title) => Align(
        alignment: AlignmentDirectional.bottomStart,
        child: Padding(
          padding: const EdgeInsets.only(bottom: ClaySpacing.xs),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall!
                  .copyWith(color: context.palette.textMuted),
            ),
          ),
        ),
      ),
      _Entry(:final entry) => ClayListTile(
        leading: ClayIcon(entry.icon, color: context.palette.accent),
        title: entry.label,
        onTap: () =>
            entry.isTab ? context.go(entry.path) : context.push(entry.path),
        trailing: [
          if (entry.path == '/requests' && pendingRequests > 0)
            ClayBadge(
              label: tr('{0} معلّق', [pendingRequests]),
              tone: ClayTone.warning,
            ),
          const ClayIcon(Icons.chevron_left_outlined),
        ],
      ),
    },
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider.select((s) => s.value));
    final pendingRequests = ref.watch(pendingRequestsCountProvider).value ?? 0;
    final flags = ref.watch(featureFlagsProvider);
    final wide = MediaQuery.sizeOf(context).width >= ClayBreakpoints.desktop;
    final rows = <_Row>[
      if (session != null) ...[
        _AccountRow(session.displayName, session.role.label),
        const _HelpRow(),
      ],
    ];
    for (final section in MoreSection.values) {
      final visible = [
        for (final entry in moreEntries)
          if (entry.section == section &&
              session != null &&
              (!entry.wideOnly || wide) &&
              (!entry.phoneOnly || !wide) &&
              entry.features.every(flags.has) &&
              (!entry.ownerOnly || session.role == UserRole.owner) &&
              entry.requiredPermissions.entries.every(
                (requirement) =>
                    session.can(requirement.key, requirement.value),
              ) &&
              (entry.anyPermissions?.entries.any(
                    (requirement) =>
                        session.can(requirement.key, requirement.value),
                  ) ??
                  true) &&
              (entry.requires == null ||
                  (entry.anyActions?.any(
                        (action) => session.can(entry.requires!, action),
                      ) ??
                      session.policy.canAnyOf(entry.requires!))))
            entry,
      ];
      final classesOff =
          section == MoreSection.teaching &&
          !flags.privateClasses &&
          session != null &&
          canShowClasses(session);
      if (visible.isEmpty && !classesOff) continue;
      rows
        ..add(_Header(section.title))
        ..addAll([if (classesOff) const _ClassesOffRow()])
        ..addAll(visible.map(_Entry.new));
    }
    if (rows.whereType<_Entry>().isEmpty) {
      return Column(
        children: [
          if (rows.isNotEmpty) ...[
            _accountTile(context, rows.first as _AccountRow),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.screenPadding,
              ),
              child: _helpTile(context),
            ),
          ],
          Expanded(
            child: ClayEmptyView(
              title: tr('لا توجد أقسام متاحة'),
              message: tr('اطلب من الإدارة تفعيل الصلاحيات لحسابك'),
            ),
          ),
        ],
      );
    }
    if (context.palette.classic) {
      return _classic(context, ref, rows, pendingRequests);
    }
    // حسابه ودليله أولاً، ثم كل مجموعة بعنوانها وأقسامها جنباً إلى جنب: القائمة كلها في شاشة أو شاشتين.
    final head = [
      for (final row in rows)
        if (row is _AccountRow)
          _accountTile(context, row, padded: false)
        else if (row is _HelpRow)
          _helpTile(context),
    ];
    final groups = <(String, List<Widget>)>[];
    for (final row in rows) {
      switch (row) {
        case _Header():
          groups.add((row.title, []));
        case _ClassesOffRow():
          groups.last.$2.add(_classesOffTile(context, ref));
        case _Entry():
          groups.last.$2.add(
            _EntryTile(
              entry: row.entry,
              badge: row.entry.path == '/requests' && pendingRequests > 0
                  ? tr('{0} معلّق', [pendingRequests])
                  : null,
            ),
          );
        case _AccountRow() || _HelpRow():
          break;
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        final columns = (box.maxWidth / 260).floor().clamp(2, 4);
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            _Columns(columns: columns > 2 ? 2 : 1, children: head),
            for (final (title, tiles) in groups) ...[
              Padding(
                padding: const EdgeInsets.only(
                  top: ClaySpacing.xl,
                  bottom: ClaySpacing.sm,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall!
                        .copyWith(color: context.palette.textMuted),
                  ),
                ),
              ),
              _Columns(columns: columns, children: tiles),
            ],
          ],
        );
      },
    );
  }
}

/// أبناء متساوو العرض، وكل صف بارتفاع أطولهم (فلا يُقص نص كبّره صاحبه).
class _Columns extends StatelessWidget {
  const _Columns({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i += columns) ...[
        if (i > 0) const SizedBox(height: ClaySpacing.sm),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: ClaySpacing.sm),
                Expanded(
                  child: i + c < children.length
                      ? children[i + c]
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      ],
    ],
  );
}

/// قسم في «المزيد»: أيقونته واسمه.
class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, this.badge});

  final MoreEntry entry;
  final String? badge;

  @override
  Widget build(BuildContext context) => ClayCard(
    flat: true,
    onTap: () =>
        entry.isTab ? context.go(entry.path) : context.push(entry.path),
    padding: const EdgeInsets.symmetric(
      horizontal: ClaySpacing.md,
      vertical: ClaySpacing.lg,
    ),
    child: Row(
      children: [
        ClayIcon(entry.icon, color: context.palette.accent),
        const SizedBox(width: ClaySpacing.md),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(entry.label, style: Theme.of(context).textTheme.titleSmall),
              if (badge != null) ...[
                const SizedBox(height: ClaySpacing.xs),
                ClayBadge(label: badge!, tone: ClayTone.warning),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
