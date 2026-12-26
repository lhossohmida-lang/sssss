import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// إحصائيات السنة بحسب صلاحيات المشاهد.
class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  int _year = DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final scope = StatisticsScope(
      payments: ref.can(PermissionModule.payments, PermissionAction.view),
      expenses: ref.can(PermissionModule.expenses, PermissionAction.view),
      payouts: ref.can(PermissionModule.payouts, PermissionAction.view),
      attendance: ref.can(PermissionModule.attendance, PermissionAction.view),
      students: ref.can(PermissionModule.students, PermissionAction.view),
      groups: ref.can(PermissionModule.groups, PermissionAction.view),
    );
    if (!scope.hasAny) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('الإحصائيات'), showBack: true),
        body: ClayEmptyView(
          title: tr('الصلاحية غير متاحة'),
          message: tr('تحتاج إلى صلاحية عرض إحدى وحدات المدرسة'),
          icon: Icons.query_stats_outlined,
        ),
      );
    }
    final stats = ref.watch(
      statisticsProvider((
        year: _year,
        payments: scope.payments,
        expenses: scope.expenses,
        payouts: scope.payouts,
        attendance: scope.attendance,
        students: scope.students,
        groups: scope.groups,
      )),
    );
    return Scaffold(
      appBar: ClayAppBar(title: tr('الإحصائيات'), showBack: true),
      body: Column(
        children: [
          _YearPicker(
            year: _year,
            canGoNext: _year < DateTime.now().year,
            onPrevious: () => setState(() => _year--),
            onNext: () => setState(() => _year++),
          ),
          Expanded(
            child: stats.when(
              loading: () => const ClaySkeletonList(count: 3, itemExtent: 280),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة إحصائيات السنة'),
                onRetry: () => ref.invalidate(statisticsProvider),
              ),
              data: (data) => _StatisticsBody(snapshot: data),
            ),
          ),
        ],
      ),
    );
  }
}

class _YearPicker extends StatelessWidget {
  const _YearPicker({
    required this.year,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  final int year;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(
      ClaySpacing.screenPadding,
      ClaySpacing.sm,
      ClaySpacing.screenPadding,
      0,
    ),
    child: ClayCard(
      flat: true,
      child: Row(
        children: [
          IconButton(
            tooltip: tr('السنة السابقة'),
            onPressed: year <= 1 ? null : onPrevious,
            icon: const ClayIcon(Icons.chevron_right_outlined),
          ),
          Expanded(
            child: Text(
              tr('السنة {0}', [year]),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: tr('السنة التالية'),
            onPressed: canGoNext ? onNext : null,
            icon: const ClayIcon(Icons.chevron_left_outlined),
          ),
        ],
      ),
    ),
  );
}

class _StatisticsBody extends StatelessWidget {
  const _StatisticsBody({required this.snapshot});

  final StatisticsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final months = snapshot.months;
    final financeSeries = <ClayBarSeries>[
      if (snapshot.scope.payments)
        ClayBarSeries(
          label: tr('المقبوضات'),
          color: palette.status.success,
          values: [for (final month in months) month.receipts],
        ),
      if (snapshot.scope.expenses)
        ClayBarSeries(
          label: tr('المصاريف'),
          color: palette.status.warning,
          values: [for (final month in months) month.expenses],
        ),
      if (snapshot.scope.payouts)
        ClayBarSeries(
          label: tr('خلاص الأساتذة'),
          color: palette.status.info,
          values: [for (final month in months) month.payouts],
        ),
    ];
    final attendanceSeries = <ClayBarSeries>[
      ClayBarSeries(
        label: tr('حاضر'),
        color: palette.status.success,
        values: [for (final month in months) month.present],
      ),
      ClayBarSeries(
        label: tr('غائب'),
        color: palette.status.danger,
        values: [for (final month in months) month.absent],
      ),
      ClayBarSeries(
        label: tr('برخصة'),
        color: palette.status.excused,
        values: [for (final month in months) month.excused],
      ),
    ];
    final enrollmentSeries = <ClayBarSeries>[
      if (snapshot.scope.students)
        ClayBarSeries(
          label: tr('تلاميذ جدد'),
          color: palette.accent,
          values: [for (final month in months) month.newStudents],
        ),
      if (snapshot.scope.groups)
        ClayBarSeries(
          label: tr('أفواج جديدة'),
          color: palette.status.info,
          values: [for (final month in months) month.newGroups],
        ),
    ];
    final monthLabels = [
      tr('جانفي'),
      tr('فيفري'),
      tr('مارس'),
      tr('أفريل'),
      tr('ماي'),
      tr('جوان'),
      tr('جويلية'),
      tr('أوت'),
      tr('سبتمبر'),
      tr('أكتوبر'),
      tr('نوفمبر'),
      tr('ديسمبر'),
    ];
    final financeSummary = [
      if (snapshot.scope.payments)
        tr('المقبوضات {0}', [Money.format(snapshot.receivedTotal)]),
      if (snapshot.scope.expenses)
        tr('المصاريف {0}', [Money.format(snapshot.expenseTotal)]),
      if (snapshot.scope.payouts)
        tr('خلاص الأساتذة {0}', [Money.format(snapshot.payoutTotal)]),
    ].join(' · ');
    final enrollmentSummary = [
      if (snapshot.scope.students)
        tr('{0} تلميذ نشط', [snapshot.activeStudents]),
      if (snapshot.scope.groups) tr('{0} فوج نشط', [snapshot.activeGroups]),
    ].join(' · ');

    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      children: [
        if (snapshot.scope.hasEnrollment) ...[
          Row(
            children: [
              if (snapshot.scope.students)
                _TotalCard(
                  label: tr('التلاميذ النشطون'),
                  value: '${snapshot.activeStudents}',
                ),
              if (snapshot.scope.students && snapshot.scope.groups)
                const SizedBox(width: ClaySpacing.md),
              if (snapshot.scope.groups)
                _TotalCard(
                  label: tr('الأفواج النشطة'),
                  value: '${snapshot.activeGroups}',
                ),
            ],
          ),
          const SizedBox(height: ClaySpacing.lg),
        ],
        if (snapshot.scope.hasFinance) ...[
          ClayChartCard(
            title: tr('الحركة المالية الشهرية'),
            subtitle: financeSummary,
            legend: [
              for (final item in financeSeries)
                ClayLegendItem(label: item.label, color: item.color),
            ],
            chart: ClayBarChart(
              categories: monthLabels,
              series: financeSeries,
              valueLabel: Money.format,
            ),
            isEmpty: financeSeries.every(
              (item) => item.values.every((value) => value == 0),
            ),
          ),
          const SizedBox(height: ClaySpacing.lg),
        ],
        if (snapshot.scope.attendance) ...[
          ClayChartCard(
            title: tr('حضور التلاميذ حسب الشهر'),
            subtitle: tr('عدد حالات الحضور والغياب المسجّلة في الحصص'),
            legend: [
              for (final item in attendanceSeries)
                ClayLegendItem(label: item.label, color: item.color),
            ],
            chart: ClayBarChart(
              categories: monthLabels,
              series: attendanceSeries,
            ),
            isEmpty: snapshot.attendanceTotal == 0,
          ),
          const SizedBox(height: ClaySpacing.lg),
        ],
        if (snapshot.scope.hasEnrollment)
          ClayChartCard(
            title: tr('التسجيلات الشهرية'),
            subtitle: enrollmentSummary,
            legend: [
              for (final item in enrollmentSeries)
                ClayLegendItem(label: item.label, color: item.color),
            ],
            chart: ClayBarChart(
              categories: monthLabels,
              series: enrollmentSeries,
            ),
            isEmpty: enrollmentSeries.every(
              (item) => item.values.every((value) => value == 0),
            ),
          ),
      ],
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: ClayCard(
      flat: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: ClaySpacing.xs),
          Text(value, style: Theme.of(context).textTheme.headlineSmall),
        ],
      ),
    ),
  );
}
