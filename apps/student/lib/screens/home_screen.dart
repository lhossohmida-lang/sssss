import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'class_views.dart';
import 'events_screen.dart';

/// رئيسية الوليّ: مبدّل الأبناء، وملخص الابن المختار (اسمه ومستواه وما
/// بقي عليه)، وبطاقة لكل مادة ينتسب إليها بأستاذها وحضوره فيها. حساب الوليّ
/// المستقل بأكثر من ابن يبدأ بهم جميعاً في صفحة واحدة. وزر «المواد
/// والنشاطات» في كل حال.
class ParentHomeScreen extends ConsumerWidget {
  const ParentHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final children = ref.watch(childrenProvider);
    final child = ref.watch(selectedChildProvider);
    final guardian = ref.watch(isGuardianProvider);
    final chosen = ref.watch(selectedChildIdProvider);
    return children.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة بيانات أبنائك'),
        onRetry: () => ref.invalidate(childrenProvider),
      ),
      data: (list) {
        if (child == null) {
          return Column(
            children: [
              Expanded(
                child: ClayEmptyView(
                  title: tr('لا أبناء مرتبطون بحسابك'),
                  message: tr('تواصل مع المدرسة لربط أبنائك بحسابك'),
                  icon: ClayIcons.students,
                ),
              ),
              const Padding(
                padding: EdgeInsets.all(ClaySpacing.screenPadding),
                child: _ExploreButton(),
              ),
            ],
          );
        }
        final overview =
            guardian && list.length > 1 && !list.any((c) => c.id == chosen);
        return Column(
          children: [
            ChildSwitcher(showAll: guardian),
            Expanded(
              child: overview
                  ? _AllChildren(children: list)
                  : _ChildHome(studentId: child.id),
            ),
          ],
        );
      },
    );
  }
}

class _ChildHome extends ConsumerWidget {
  const _ChildHome({required this.studentId});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(studentProfileProvider(studentId));
    return profile.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة بيانات ابنك'),
        onRetry: () => ref.invalidate(studentProfileProvider),
      ),
      data: (data) {
        if (data == null) {
          return ClayEmptyView(title: tr('هذا التلميذ غير موجود'));
        }
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              sliver: SliverToBoxAdapter(child: _Summary(profile: data)),
            ),
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(
                ClaySpacing.screenPadding,
                0,
                ClaySpacing.screenPadding,
                ClaySpacing.md,
              ),
              sliver: SliverToBoxAdapter(child: _ExploreButton()),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(
                horizontal: ClaySpacing.screenPadding,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NotesEntry(studentId: studentId),
                    ClassTodayCard(studentId: studentId),
                  ],
                ),
              ),
            ),
            if (data.enrolments.isEmpty && !childHasClass(ref, studentId))
              SliverFillRemaining(
                hasScrollBody: false,
                child: ClayEmptyView(
                  title: tr('لا مواد بعد'),
                  message: tr('لم ينتسب بعد إلى أي فوج'),
                  icon: ClayIcons.subjects,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 520,
                    mainAxisExtent: _SubjectCard.heightOf(context),
                    crossAxisSpacing: ClaySpacing.md,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _SubjectCard(info: data.enrolments[i]),
                    childCount: data.enrolments.length,
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: ClaySpacing.xl)),
          ],
        );
      },
    );
  }
}

/// «المواد والنشاطات» و«الفعاليات» (بشارة عدد الفعاليات المفتوحة للتسجيل).
class _ExploreButton extends ConsumerWidget {
  const _ExploreButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openEventsCountProvider);
    final classic = context.palette.classic;
    final buttons = [
      ClayButton(
        label: tr('المواد والنشاطات'),
        icon: ClayIcons.subjects,
        kind: ClayButtonKind.secondary,
        expand: classic,
        onPressed: () => context.push('/explore'),
      ),
      Badge(
        isLabelVisible: open > 0,
        label: Text('$open'),
        child: ClayButton(
          key: const ValueKey('home-events'),
          label: tr('الفعاليات'),
          icon: Icons.celebration_outlined,
          kind: ClayButtonKind.secondary,
          expand: classic,
          onPressed: () => context.push('/events'),
        ),
      ),
    ];
    return classic
        ? Row(
            spacing: ClaySpacing.sm,
            children: [for (final b in buttons) Expanded(child: b)],
          )
        : Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: buttons,
          );
  }
}

/// كل أبناء الوليّ في مكان واحد: لكلٍّ مواده وما بقي عليه، والضغط يفتح تفاصيله.
class _AllChildren extends ConsumerWidget {
  const _AllChildren({required this.children});

  final List<StudentRow> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      children: [
        for (final child in children) _ChildOverview(student: child),
        const SizedBox(height: ClaySpacing.sm),
        const _ExploreButton(),
      ],
    );
  }
}

class _ChildOverview extends ConsumerWidget {
  const _ChildOverview({required this.student});

  final StudentRow student;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final profile = ref.watch(studentProfileProvider(student.id)).value;
    final name = '${student.firstName} ${student.lastName}';
    final subjects = [
      for (final e in profile?.enrolments ?? const <EnrolmentInfo>[])
        e.subjectName,
    ];
    final remaining = profile?.totalRemaining ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayCard(
        onTap: () =>
            ref.read(selectedChildIdProvider.notifier).select(student.id),
        semanticLabel: tr('تفاصيل {0}', [name]),
        child: Row(
          children: [
            ClayAvatar(
              name: name,
              image: localPhoto(student.photoLocalPath),
              size: 48,
            ),
            const SizedBox(width: ClaySpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: text.titleMedium),
                  Text(
                    [
                      ?profile?.levelName,
                      subjects.isEmpty
                          ? tr('لا مواد بعد')
                          : subjects.join(tr('، ')),
                    ].join(' · '),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                  if (remaining > 0)
                    Text(
                      tr('المتبقي: {0}', [Money.format(remaining)]),
                      style: text.bodyMedium!.copyWith(color: p.status.warning),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة الابن: اسمه وصورته ومستواه ومجموع ما بقي عليه.
class _Summary extends StatelessWidget {
  const _Summary({required this.profile});

  final StudentProfile profile;

  @override
  Widget build(BuildContext context) => context.palette.classic
      ? ClayCard(child: _content(context))
      : ClayPanel(child: Builder(builder: _content));

  Widget _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final remaining = profile.totalRemaining;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ClayAvatar(
              name: profile.fullName,
              image: localPhoto(profile.student.photoLocalPath),
              size: 56,
            ),
            const SizedBox(width: ClaySpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(profile.fullName, style: text.titleLarge),
                  if (profile.levelName != null)
                    Text(
                      profile.levelName!,
                      style: text.bodyMedium!.copyWith(color: p.textMuted),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: ClaySpacing.md),
        if (remaining > 0) ...[
          Text(tr('المتبقي عليه'), style: text.bodyMedium),
          Text(
            Money.format(remaining),
            style: text.headlineSmall!.copyWith(color: p.status.warning),
          ),
        ] else
          Row(
            children: [
              ClayIcon(ClayIcons.check, color: p.status.success, size: 20),
              const SizedBox(width: ClaySpacing.xs),
              Text(
                tr('لا مبالغ متبقية عليه'),
                style: text.bodyMedium!.copyWith(color: p.status.success),
              ),
            ],
          ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('رمز الدخول QR'),
          icon: ClayIcons.scan,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => context.push('/qr'),
        ),
        if (profile.waiting.isNotEmpty) ...[
          const SizedBox(height: ClaySpacing.sm),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.xs,
            children: [
              for (final w in profile.waiting)
                ClayBadge(
                  label: tr('ينتظر: {0}', [w.subjectName]),
                  tone: ClayTone.info,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// بطاقة مادة: المادة وأستاذها ومجموعتها، وحضوره فيها وما بقي من دفعها.
class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.info});

  /// ارتفاع البطاقة الثابت (قائمة بارتفاع ثابت للأداء)، ويكبر مع خط الجهاز.
  static double heightOf(BuildContext context) =>
      (context.palette.classic ? 66 : 50) +
      MediaQuery.textScalerOf(context).scale(82);

  final EnrolmentInfo info;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayCard(
        flat: true,
        padding: const EdgeInsets.all(ClaySpacing.md),
        onTap: () => context.push('/subjects/${info.groupId}'),
        semanticLabel: tr('{0}، الفوج {1}، الأستاذ {2}', [
          info.subjectName,
          info.groupNumber,
          info.teacherName,
        ]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              info.subjectName,
              style: text.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              tr('الفوج {0} · الأستاذ {1}', [
                info.groupNumber,
                info.teacherName,
              ]),
              style: text.bodySmall!.copyWith(color: p.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const Spacer(),
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.xs,
              children: [
                ClayBadge(
                  label: tr('حضر {0}', [info.present]),
                  tone: ClayTone.success,
                ),
                ClayBadge(
                  label: tr('غاب {0}', [info.absent]),
                  tone: ClayTone.danger,
                ),
                if (info.excused > 0)
                  ClayBadge(
                    label: tr('برخصة {0}', [info.excused]),
                    tone: ClayTone.excused,
                  ),
                if (info.remaining > 0)
                  ClayBadge(
                    label: tr('متبقٍ {0}', [Money.format(info.remaining)]),
                    tone: ClayTone.warning,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
