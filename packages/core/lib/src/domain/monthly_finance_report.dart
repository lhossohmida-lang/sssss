import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../i18n/app_language.dart';
import 'date_key.dart';
import 'enums.dart';

/// المبالغ المقبوضة في الشهر حسب نوع الوصل.
class MonthlyPaymentTotal {
  const MonthlyPaymentTotal({
    required this.type,
    required this.amount,
    required this.count,
  });

  final PaymentType type;
  final int amount;
  final int count;
}

/// المصاريف في الشهر حسب النوع.
class MonthlyExpenseTotal {
  const MonthlyExpenseTotal({
    required this.categoryId,
    required this.categoryName,
    required this.isWages,
    required this.amount,
    required this.count,
  });

  final String categoryId;
  final String categoryName;
  final bool isWages;
  final int amount;
  final int count;
}

/// خلاصة الشهر المالي.
class MonthlyFinanceReport {
  MonthlyFinanceReport({
    required this.month,
    required List<MonthlyPaymentTotal> payments,
    required List<MonthlyExpenseTotal> expenses,
    required this.teacherPayoutAmount,
    required this.teacherPayoutCount,
    this.classFeeAmount = 0,
    this.classFeeCount = 0,
    this.classTeacherPayAmount = 0,
    this.classTeacherPayCount = 0,
    this.eventIncomeAmount = 0,
    this.eventIncomeCount = 0,
    this.eventExpenseAmount = 0,
    this.eventExpenseCount = 0,
  }) : payments = List.unmodifiable(payments),
       expenses = List.unmodifiable(expenses);

  /// الشهر بصيغة `YYYY-MM`.
  final String month;
  final List<MonthlyPaymentTotal> payments;
  final List<MonthlyExpenseTotal> expenses;
  final int teacherPayoutAmount;
  final int teacherPayoutCount;

  /// رسوم أقسام المدرسة المقبوضة (وصولات الأقسام، منفصلة عن وصولات الأفواج).
  final int classFeeAmount;
  final int classFeeCount;

  /// ما دُفع لأساتذة الأقسام من أجورهم.
  final int classTeacherPayAmount;
  final int classTeacherPayCount;

  /// حقوق الفعاليات المقبوضة (دفتر مستقل: لا تدخل في مجاميع المقبوضات والخارج).
  final int eventIncomeAmount;
  final int eventIncomeCount;

  /// مصاريف الفعاليات (دفتر مستقل كذلك).
  final int eventExpenseAmount;
  final int eventExpenseCount;

  /// وصولات أفواج الدعم وحدها.
  int get groupReceivedAmount =>
      payments.fold(0, (sum, item) => sum + item.amount);
  int get receivedAmount => groupReceivedAmount + classFeeAmount;
  int get receiptCount =>
      payments.fold(0, (sum, item) => sum + item.count) + classFeeCount;
  int get expenseAmount => expenses.fold(0, (sum, item) => sum + item.amount);
  int get expenseCount => expenses.fold(0, (sum, item) => sum + item.count);
  int get outgoingAmount =>
      expenseAmount + teacherPayoutAmount + classTeacherPayAmount;
  int get netAmount => receivedAmount - outgoingAmount;

  /// هل في الشهر مال للفعاليات؟
  bool get hasEvents => eventIncomeCount > 0 || eventExpenseCount > 0;

  /// ربح الفعاليات في الشهر (حقوقها ناقص مصاريفها).
  int get eventNetAmount => eventIncomeAmount - eventExpenseAmount;

  /// الصافي مضافاً إليه ربح الفعاليات.
  int get netWithEvents => netAmount + eventNetAmount;
}

/// التقرير المالي المحلي للشهر. المقبوضات حسب وقت تسجيل الوصل، والمصاريف
/// حسب تاريخها، وخلاص الأساتذة حسب وقت تسليم المال.
class MonthlyFinanceReports {
  MonthlyFinanceReports(this.db);

  final AppDatabase db;

  Stream<MonthlyFinanceReport> watch(String month) {
    final range = _monthRange(month);
    return db
        .customSelect(
          // نص خاص بهذا التقرير: drift يتشارك البث بين استعلامين بالنص نفسه، فلا يُعتدّ
          // حينها إلا بجداول أولهما.
          'SELECT 1 AS monthly_finance_report',
          readsFrom: {
            db.payments,
            db.expenses,
            db.expenseCategories,
            db.teacherPayouts,
            db.teacherPayments,
            db.classFeePayments,
            db.classTeacherPayments,
            db.eventPayments,
            db.eventExpenses,
          },
        )
        .watch()
        .asyncMap((_) => _load(month, range));
  }

  Future<MonthlyFinanceReport> load(String month) async {
    return _load(month, _monthRange(month));
  }

  Future<MonthlyFinanceReport> _load(
    String month,
    ({int from, int to, String start, String end}) range,
  ) async {
    final bounds = range;
    final paymentRows = await db
        .customSelect(
          'SELECT type, COUNT(*) AS count, COALESCE(SUM(amount), 0) AS amount '
          'FROM payments WHERE deleted_at IS NULL '
          'AND created_at >= ? AND created_at < ? GROUP BY type',
          variables: [Variable<int>(bounds.from), Variable<int>(bounds.to)],
          readsFrom: {db.payments},
        )
        .get();
    final payments = <MonthlyPaymentTotal>[];
    for (final row in paymentRows) {
      final PaymentType type;
      try {
        type = PaymentType.fromCode(row.read<String>('type'));
      } on ArgumentError {
        continue;
      }
      payments.add(
        MonthlyPaymentTotal(
          type: type,
          amount: row.read<int>('amount'),
          count: row.read<int>('count'),
        ),
      );
    }
    payments.sort((a, b) => a.type.index.compareTo(b.type.index));

    final expenseRows = await db
        .customSelect(
          'SELECT c.id AS category_id, c.name AS category_name, '
          'c.is_wages AS is_wages, COUNT(*) AS count, '
          'COALESCE(SUM(e.amount), 0) AS amount '
          'FROM expenses e JOIN expense_categories c ON c.id = e.category_id '
          'WHERE e.deleted_at IS NULL AND e.date >= ? AND e.date < ? '
          'GROUP BY c.id, c.name, c.is_wages '
          'ORDER BY amount DESC, c.name, c.id',
          variables: [
            Variable<String>(bounds.start),
            Variable<String>(bounds.end),
          ],
          readsFrom: {db.expenses, db.expenseCategories},
        )
        .get();
    final expenses = [
      for (final row in expenseRows)
        MonthlyExpenseTotal(
          categoryId: row.read<String>('category_id'),
          categoryName: row.read<String>('category_name'),
          isWages: row.read<bool>('is_wages'),
          amount: row.read<int>('amount'),
          count: row.read<int>('count'),
        ),
    ];

    final payoutRow = await db
        .customSelect(
          // ما سُلِّم للأساتذة فعلاً: خلاصات سلّمها «خلاص الأساتذة»، ودفعات «دفع الأستاذ» (R12).
          // الخلاصة التي غطّتها تلك الدفعات (`tp:`) لا تُعدّ مرة ثانية.
          'SELECT COUNT(*) AS count, COALESCE(SUM(amount), 0) AS amount FROM ('
          'SELECT amount FROM teacher_payouts WHERE deleted_at IS NULL '
          'AND paid_at >= ? AND paid_at < ? '
          "AND (paid_by IS NULL OR paid_by NOT LIKE 'tp:%') "
          'UNION ALL SELECT amount FROM teacher_payments '
          'WHERE deleted_at IS NULL AND paid_at >= ? AND paid_at < ?)',
          variables: [
            Variable<int>(bounds.from),
            Variable<int>(bounds.to),
            Variable<int>(bounds.from),
            Variable<int>(bounds.to),
          ],
          readsFrom: {db.teacherPayouts, db.teacherPayments},
        )
        .getSingle();

    final classRow = await db
        .customSelect(
          'SELECT '
          '(SELECT COUNT(*) FROM class_fee_payments WHERE deleted_at IS NULL '
          'AND paid_at >= ? AND paid_at < ?) AS fee_count, '
          '(SELECT COALESCE(SUM(amount), 0) FROM class_fee_payments '
          'WHERE deleted_at IS NULL AND paid_at >= ? AND paid_at < ?) '
          'AS fee_amount, '
          '(SELECT COUNT(*) FROM class_teacher_payments WHERE deleted_at IS NULL '
          'AND paid_at >= ? AND paid_at < ?) AS pay_count, '
          '(SELECT COALESCE(SUM(amount), 0) FROM class_teacher_payments '
          'WHERE deleted_at IS NULL AND paid_at >= ? AND paid_at < ?) '
          'AS pay_amount',
          variables: [
            for (var i = 0; i < 4; i++) ...[
              Variable<int>(bounds.from),
              Variable<int>(bounds.to),
            ],
          ],
          readsFrom: {db.classFeePayments, db.classTeacherPayments},
        )
        .getSingle();

    // مال الفعاليات: الدفعات بوقت قبضها، والمصاريف بتاريخها.
    final eventRow = await db
        .customSelect(
          'SELECT '
          '(SELECT COUNT(*) FROM event_payments WHERE deleted_at IS NULL '
          'AND paid_at >= ? AND paid_at < ?) AS income_count, '
          '(SELECT COALESCE(SUM(amount), 0) FROM event_payments '
          'WHERE deleted_at IS NULL AND paid_at >= ? AND paid_at < ?) '
          'AS income_amount, '
          '(SELECT COUNT(*) FROM event_expenses WHERE deleted_at IS NULL '
          'AND date >= ? AND date < ?) AS expense_count, '
          '(SELECT COALESCE(SUM(amount), 0) FROM event_expenses '
          'WHERE deleted_at IS NULL AND date >= ? AND date < ?) '
          'AS expense_amount',
          variables: [
            for (var i = 0; i < 2; i++) ...[
              Variable<int>(bounds.from),
              Variable<int>(bounds.to),
            ],
            for (var i = 0; i < 2; i++) ...[
              Variable<String>(bounds.start),
              Variable<String>(bounds.end),
            ],
          ],
          readsFrom: {db.eventPayments, db.eventExpenses},
        )
        .getSingle();

    return MonthlyFinanceReport(
      month: month,
      payments: payments,
      expenses: expenses,
      teacherPayoutAmount: payoutRow.read<int>('amount'),
      teacherPayoutCount: payoutRow.read<int>('count'),
      classFeeAmount: classRow.read<int>('fee_amount'),
      classFeeCount: classRow.read<int>('fee_count'),
      classTeacherPayAmount: classRow.read<int>('pay_amount'),
      classTeacherPayCount: classRow.read<int>('pay_count'),
      eventIncomeAmount: eventRow.read<int>('income_amount'),
      eventIncomeCount: eventRow.read<int>('income_count'),
      eventExpenseAmount: eventRow.read<int>('expense_amount'),
      eventExpenseCount: eventRow.read<int>('expense_count'),
    );
  }

  ({int from, int to, String start, String end}) _monthRange(String value) {
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(value)) {
      throw FormatException(tr('اكتب الشهر بصيغة YYYY-MM'));
    }
    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    if (year < 1 || year > 9998 || month < 1 || month > 12) {
      throw FormatException(tr('الشهر غير صالح'));
    }
    final startDate = DateTime(year, month);
    final start = DateKey.of(startDate);
    final next = DateKey.shiftMonth(start, 1);
    final endDate = DateTime(year, month + 1);
    return (
      from: startDate.millisecondsSinceEpoch,
      to: endDate.millisecondsSinceEpoch,
      start: start,
      end: next,
    );
  }
}
