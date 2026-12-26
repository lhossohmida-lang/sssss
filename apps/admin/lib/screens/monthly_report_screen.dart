import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// التقرير المالي الشهري: المقبوضات، المصاريف، وخلاص الأساتذة المسلّم.
class MonthlyReportScreen extends ConsumerStatefulWidget {
  const MonthlyReportScreen({super.key});

  @override
  ConsumerState<MonthlyReportScreen> createState() =>
      _MonthlyReportScreenState();
}

class _MonthlyReportScreenState extends ConsumerState<MonthlyReportScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _exporting = false;

  String get _monthKey =>
      '${_month.year.toString().padLeft(4, '0')}-'
      '${_month.month.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final canView =
        ref.can(PermissionModule.payments, PermissionAction.view) &&
        ref.can(PermissionModule.expenses, PermissionAction.view) &&
        ref.can(PermissionModule.payouts, PermissionAction.view);
    if (!canView) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('التقرير الشهري'), showBack: true),
        body: ClayEmptyView(
          title: tr('الصلاحية غير متاحة'),
          message: tr('يتطلب التقرير صلاحية عرض المدفوعات والمصاريف والخلاص'),
          icon: Icons.lock_outlined,
        ),
      );
    }

    final report = ref.watch(monthlyFinanceReportProvider(_monthKey));
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('التقرير الشهري'),
        showBack: true,
        actions: [
          IconButton(
            tooltip: tr('تصدير التقرير PDF'),
            onPressed: report.value == null || _exporting
                ? null
                : () => _export(report.value!),
            icon: _exporting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const ClayIcon(Icons.picture_as_pdf_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          _MonthPicker(
            month: _month,
            onPrevious: () => setState(
              () => _month = DateTime(_month.year, _month.month - 1),
            ),
            onNext: _isCurrentMonth
                ? null
                : () => setState(
                    () => _month = DateTime(_month.year, _month.month + 1),
                  ),
          ),
          Expanded(
            child: report.when(
              loading: () => const ClaySkeletonList(),
              error: (_, _) => ClayErrorView(
                message: tr('تعذّرت قراءة التقرير الشهري'),
                onRetry: () => ref.invalidate(monthlyFinanceReportProvider),
              ),
              data: (data) => _ReportBody(report: data),
            ),
          ),
        ],
      ),
    );
  }

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  Future<void> _export(MonthlyFinanceReport report) async {
    setState(() => _exporting = true);
    try {
      final font = await rootBundle.load(
        'packages/school_ui/assets/fonts/Cairo.ttf',
      );
      final settings = await ref.read(settingsServiceProvider).load();
      final bytes = await MonthlyFinanceReportPdf.build(
        MonthlyFinanceReportPdfData(
          report: report,
          schoolName: settings.schoolName,
          schoolAddress: settings.schoolAddress,
          schoolPhone: settings.schoolPhone,
          generatedAt: DateTime.now(),
        ),
        fontData: font.buffer.asUint8List(
          font.offsetInBytes,
          font.lengthInBytes,
        ),
      );
      if (!mounted) return;
      await ref
          .read(pdfPresenterProvider)
          .show(
            context,
            bytes: bytes,
            fileName: 'monthly-finance-${report.month}.pdf',
            title: tr('التقرير المالي {0}', [_monthLabel(_month)]),
          );
    } on Object catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('تعذّر إنشاء التقرير PDF'))));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

class _MonthPicker extends StatelessWidget {
  const _MonthPicker({
    required this.month,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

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
            tooltip: tr('الشهر السابق'),
            onPressed: onPrevious,
            icon: const ClayIcon(Icons.chevron_right_outlined),
          ),
          Expanded(
            child: Text(
              _monthLabel(month),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: tr('الشهر التالي'),
            onPressed: onNext,
            icon: const ClayIcon(Icons.chevron_left_outlined),
          ),
        ],
      ),
    ),
  );
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({required this.report});

  final MonthlyFinanceReport report;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(ClaySpacing.screenPadding),
    children: [
      _SummaryTile(
        title: tr('إجمالي المقبوضات'),
        amount: report.receivedAmount,
        subtitle: tr('{0} وصل', [report.receiptCount]),
        icon: Icons.south_west_outlined,
        tone: ClayTone.success,
      ),
      const SizedBox(height: ClaySpacing.sm),
      _SummaryTile(
        title: tr('إجمالي الخارج'),
        amount: report.outgoingAmount,
        subtitle: tr('{0} مصروف · {1} خلاص أستاذ{2}', [
          report.expenseCount,
          report.teacherPayoutCount,
          report.classTeacherPayCount > 0
              ? ' · ${report.classTeacherPayCount} أجر أستاذ قسم'
              : '',
        ]),
        icon: Icons.north_east_outlined,
        tone: ClayTone.danger,
      ),
      const SizedBox(height: ClaySpacing.sm),
      _SummaryTile(
        title: tr('الصافي'),
        amount: report.netAmount,
        subtitle: tr('المقبوضات ناقص الخارج'),
        icon: Icons.account_balance_wallet_outlined,
        tone: report.netAmount < 0 ? ClayTone.danger : ClayTone.info,
      ),
      const SizedBox(height: ClaySpacing.md),
      _BreakdownCard(
        title: tr('المقبوضات حسب نوع الدفع'),
        emptyText: tr('لا توجد وصولات في هذا الشهر'),
        rows: [
          for (final item in report.payments)
            _BreakdownRow(
              label: item.type.label,
              amount: item.amount,
              count: item.count,
            ),
          if (report.classFeeCount > 0)
            _BreakdownRow(
              label: tr('رسوم الأقسام المحصَّلة'),
              amount: report.classFeeAmount,
              count: report.classFeeCount,
            ),
        ],
        totalLabel: tr('المجموع'),
        total: report.receivedAmount,
      ),
      const SizedBox(height: ClaySpacing.sm),
      _BreakdownCard(
        title: tr('المصاريف حسب النوع'),
        emptyText: tr('لا توجد مصاريف في هذا الشهر'),
        rows: [
          for (final item in report.expenses)
            _BreakdownRow(
              label: item.categoryName,
              amount: item.amount,
              count: item.count,
            ),
        ],
        totalLabel: tr('المجموع'),
        total: report.expenseAmount,
      ),
      const SizedBox(height: ClaySpacing.sm),
      _BreakdownCard(
        title: tr('خلاص الأساتذة المسلّم'),
        emptyText: tr('لم يُسلَّم خلاص خلال هذا الشهر'),
        rows: [
          if (report.teacherPayoutCount > 0)
            _BreakdownRow(
              label: tr('عمليات التسليم'),
              amount: report.teacherPayoutAmount,
              count: report.teacherPayoutCount,
            ),
          if (report.classTeacherPayCount > 0)
            _BreakdownRow(
              label: tr('أجور أساتذة الأقسام'),
              amount: report.classTeacherPayAmount,
              count: report.classTeacherPayCount,
            ),
        ],
        totalLabel: tr('المجموع'),
        total: report.teacherPayoutAmount + report.classTeacherPayAmount,
      ),
      if (report.hasEvents) ...[
        const SizedBox(height: ClaySpacing.sm),
        _BreakdownCard(
          key: const ValueKey('report-events'),
          title: tr('الفعاليات'),
          emptyText: '',
          rows: [
            _BreakdownRow(
              label: tr('حقوق الفعاليات المحصَّلة'),
              amount: report.eventIncomeAmount,
              count: report.eventIncomeCount,
            ),
            _BreakdownRow(
              label: tr('مصاريف الفعاليات'),
              amount: report.eventExpenseAmount,
              count: report.eventExpenseCount,
            ),
          ],
          totalLabel: tr('ربح الفعاليات'),
          total: report.eventNetAmount,
        ),
        const SizedBox(height: ClaySpacing.sm),
        _SummaryTile(
          title: tr('الصافي مع الفعاليات'),
          amount: report.netWithEvents,
          subtitle: tr('مال الفعاليات دفتر مستقل خارج المجاميع أعلاه'),
          icon: Icons.celebration_outlined,
          tone: report.netWithEvents < 0 ? ClayTone.danger : ClayTone.info,
        ),
      ],
      const SizedBox(height: ClaySpacing.md),
      Text(
        tr(
          'يُحتسب الوصل بتاريخ قبضه، والمصروف بتاريخ تسجيله، وخلاص الأستاذ وأجر أستاذ القسم بتاريخ تسليم المال.',
        ),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: context.palette.textMuted),
      ),
    ],
  );
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.title,
    required this.amount,
    required this.subtitle,
    required this.icon,
    required this.tone,
  });

  final String title;
  final int amount;
  final String subtitle;
  final IconData icon;
  final ClayTone tone;

  @override
  Widget build(BuildContext context) => ClayCard(
    flat: true,
    child: Row(
      children: [
        ClayIcon(icon, color: context.palette.accent),
        const SizedBox(width: ClaySpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.bodyMedium),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        ClayBadge(label: Money.format(amount), tone: tone),
      ],
    ),
  );
}

class _BreakdownRow {
  const _BreakdownRow({
    required this.label,
    required this.amount,
    required this.count,
  });

  final String label;
  final int amount;
  final int count;
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    super.key,
    required this.title,
    required this.emptyText,
    required this.rows,
    required this.totalLabel,
    required this.total,
  });

  final String title;
  final String emptyText;
  final List<_BreakdownRow> rows;
  final String totalLabel;
  final int total;

  @override
  Widget build(BuildContext context) => ClayCard(
    flat: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: ClaySpacing.xs),
        if (rows.isEmpty)
          Text(emptyText, style: Theme.of(context).textTheme.bodySmall)
        else
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
              child: Row(
                children: [
                  Expanded(child: Text(row.label)),
                  Text('${row.count}'),
                  const SizedBox(width: ClaySpacing.md),
                  Text(Money.format(row.amount)),
                ],
              ),
            ),
        const Divider(height: ClaySpacing.md),
        Row(
          children: [
            Expanded(child: Text(totalLabel)),
            Text(
              Money.format(total),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ],
        ),
      ],
    ),
  );
}

String _monthLabel(DateTime month) {
  final names = [
    tr('يناير'),
    tr('فبراير'),
    tr('مارس'),
    tr('أبريل'),
    tr('مايو'),
    tr('يونيو'),
    tr('يوليو'),
    tr('أغسطس'),
    tr('سبتمبر'),
    tr('أكتوبر'),
    tr('نوفمبر'),
    tr('ديسمبر'),
  ];
  return '${names[month.month - 1]} ${month.year}';
}
