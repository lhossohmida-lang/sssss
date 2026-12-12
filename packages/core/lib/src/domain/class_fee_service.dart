import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'date_key.dart';
import 'enums.dart';
import 'payment_service.dart';
import 'pricing.dart';
import 'sms_event_service.dart';

/// جدول رسوم القسم: شهري أو فصلي (ثلاثة أشهر) أو سنوي بأقساط.
enum ClassFeeSchedule {
  monthly('monthly', 'شهري'),
  trimester('trimester', 'كل ثلاثة أشهر'),
  yearly('yearly', 'سنوي بأقساط');

  const ClassFeeSchedule(this.code, this.label);

  /// القيمة المخزَّنة في `school_classes.fee_schedule`.
  final String code;
  final String label;

  /// القيمة المجهولة تُقرأ شهرية.
  static ClassFeeSchedule fromCode(String code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return monthly;
  }
}

/// تخفيض على فترة رسوم: إخوة أو يتيم أو إعفاء.
class ClassFeeDiscount {
  const ClassFeeDiscount(this.type, [this.value = 0]);

  static const ClassFeeDiscount none = ClassFeeDiscount(DiscountType.none);

  final DiscountType type;

  /// النسبة (0 إلى 100) أو المبلغ بالدينار بحسب [type].
  final int value;

  /// يرمي [ValidationException] إن كانت القيمة لا تناسب النوع.
  void check() {
    switch (type) {
      case DiscountType.percent:
        if (value <= 0 || value > 100) {
          throw ValidationException.field(
            'discount',
            'نسبة التخفيض بين 1 و100',
          );
        }
      case DiscountType.fixed:
        if (value <= 0) {
          throw ValidationException.field('discount', 'اكتب مبلغ التخفيض');
        }
      case DiscountType.none:
      case DiscountType.exempt:
        break;
    }
  }

  /// ما يجب دفعه من [amount] بعد التخفيض.
  int apply(int amount) {
    if (type == DiscountType.none) return amount;
    return Pricing.netPrice(
      price: amount,
      discountType: type,
      discountValue: value,
    );
  }

  /// «تخفيض 20%» أو «تخفيض 500 دج» أو «إعفاء كامل»، وفارغ دون تخفيض.
  String get label => switch (type) {
    DiscountType.none => '',
    DiscountType.percent => 'تخفيض $value%',
    DiscountType.fixed => 'تخفيض $value دج',
    DiscountType.exempt => 'إعفاء كامل',
  };
}

/// فترة يقترحها مولّد الرسوم: من، إلى، والمبلغ قبل التخفيض.
class ClassFeeSlot {
  const ClassFeeSlot({
    required this.fromDate,
    required this.toDate,
    required this.amount,
  });

  final String fromDate;
  final String toDate;
  final int amount;

  @override
  bool operator ==(Object other) =>
      other is ClassFeeSlot &&
      other.fromDate == fromDate &&
      other.toDate == toDate &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(fromDate, toDate, amount);

  @override
  String toString() => 'ClassFeeSlot($fromDate..$toDate: $amount)';
}

/// سطر في معاينة توليد الرسوم: تلميذ وفترة، وهل سيُتخطى.
class ClassFeePlanRow {
  const ClassFeePlanRow({
    required this.studentId,
    required this.studentName,
    required this.slot,
    required this.discount,
    this.skipReason,
  });

  final String studentId;
  final String studentName;
  final ClassFeeSlot slot;
  final ClassFeeDiscount discount;

  /// سبب التخطي (فترة مسجلة تتداخل معها)، أو `null` إن كانت ستُنشأ.
  final String? skipReason;

  bool get skipped => skipReason != null;
  int get due => discount.apply(slot.amount);
}

/// حال رسوم تلميذ في قسم.
enum ClassFeeState {
  /// لا رسوم مسجلة له بعد.
  none('بلا رسوم'),

  /// دفع كل ما عليه.
  paid('خالص'),

  /// دفع جزءاً، ولم تنقضِ المهلة.
  partial('دفع جزءاً'),

  /// لم يدفع، ولم تنقضِ المهلة.
  unpaid('لم يدفع'),

  /// انقضت مهلة الدفع وبقي عليه مبلغ.
  late('متأخر');

  const ClassFeeState(this.label);

  final String label;
}

/// فترة رسوم مع ما دُفع منها.
class ClassFeeItem {
  const ClassFeeItem({required this.fee, required this.paid});

  final ClassFeePeriodRow fee;
  final int paid;

  int get due => fee.dueAmount;
  int get remaining => due - paid > 0 ? due - paid : 0;

  /// آخر يوم للدفع قبل اعتبار التلميذ متأخراً.
  String deadline(int graceDays) {
    var key = fee.fromDate;
    for (var i = 0; i < graceDays; i++) {
      key = DateKey.next(key);
    }
    return key;
  }

  ClassFeeState state(String today, int graceDays) {
    if (remaining == 0) return ClassFeeState.paid;
    if (today.compareTo(deadline(graceDays)) > 0) return ClassFeeState.late;
    return paid > 0 ? ClassFeeState.partial : ClassFeeState.unpaid;
  }
}

/// ملخص رسوم تلميذ في قسمه.
class ClassFeeStatus {
  const ClassFeeStatus({
    required this.state,
    required this.owed,
    this.lateSince,
  });

  final ClassFeeState state;

  /// كل ما بقي عليه في فترات بدأت حتى اليوم.
  final int owed;

  /// بداية أقدم فترة متأخرة.
  final String? lateSince;
}

/// تلميذ متأخر في رسوم قسمه.
class LateClassFee {
  const LateClassFee({
    required this.studentId,
    required this.studentName,
    required this.parentPhone,
    required this.classId,
    required this.className,
    required this.owed,
    required this.since,
  });

  final String studentId;
  final String studentName;
  final String parentPhone;
  final String classId;

  /// «1 متوسط - أ».
  final String className;
  final int owed;
  final String since;
}

/// رسوم أقسام المدرسة الخاصة: فترات تُسجَّل لكل تلميذ (شهر أو فصل أو سنة)
/// ودفعات بوصولات، ومتابعة المتأخرين بعد مهلة.
class ClassFeeService {
  ClassFeeService(
    this.db,
    this.writer, {
    DeviceInfoStore? device,
    DateTime Function()? clock,
  }) : device = device ?? DeviceInfoStore(db),
       _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final SyncWriter writer;
  final DeviceInfoStore device;
  final DateTime Function() _clock;

  String get today => DateKey.of(_clock());

  /// يسجّل فترة رسوم على تلميذ في قسمه ويعيد معرّفها.
  Future<String> addFeePeriod({
    required String classId,
    required String studentId,
    required String fromDate,
    required String toDate,
    required int amount,
    ClassFeeDiscount discount = ClassFeeDiscount.none,
    String note = '',
  }) async {
    if (amount <= 0) {
      throw ValidationException.field('amount', 'اكتب مبلغ الرسوم');
    }
    if (toDate.compareTo(fromDate) < 0) {
      throw ValidationException.field(
        'toDate',
        'نهاية الفترة يجب ألا تسبق بدايتها',
      );
    }
    discount.check();
    final overlap = await _overlap(classId, studentId, fromDate, toDate);
    if (overlap != null) {
      throw ValidationException.field('fromDate', overlap);
    }
    final id = writer.newId();
    await writer.runUndoGroup('تسجيل رسوم القسم', () async {
      await _saveFee(
        id: id,
        classId: classId,
        studentId: studentId,
        slot: ClassFeeSlot(fromDate: fromDate, toDate: toDate, amount: amount),
        discount: discount,
        note: note,
      );
    });
    return id;
  }

  /// يقسّم السنة من [fromDate] إلى [toDate] إلى فترات متجاورة بحسب
  /// [schedule]: شهرية أو كل ثلاثة أشهر (تبدأ كل فترة أول الشهر ما عدا الأولى)،
  /// أو [installments] قسطاً للسنوي يُقسم عليها [amount] (الباقي على الأخير).
  /// في الشهري والفصلي [amount] هو مبلغ كل فترة.
  static List<ClassFeeSlot> planSlots({
    required ClassFeeSchedule schedule,
    required String fromDate,
    required String toDate,
    required int amount,
    int installments = 1,
  }) {
    if (amount <= 0) {
      throw ValidationException.field('amount', 'اكتب مبلغ الرسوم');
    }
    if (toDate.compareTo(fromDate) < 0) {
      throw ValidationException.field(
        'toDate',
        'نهاية السنة يجب ألا تسبق بدايتها',
      );
    }
    final first = DateKey.parse(fromDate);
    final last = DateKey.parse(toDate);
    final months = (last.year - first.year) * 12 + last.month - first.month + 1;
    if (months > 24) {
      throw ValidationException.field('toDate', 'المدة أطول من سنتين');
    }
    final step = switch (schedule) {
      ClassFeeSchedule.monthly => 1,
      ClassFeeSchedule.trimester => 3,
      ClassFeeSchedule.yearly =>
        (months / installments.clamp(1, months)).ceil(),
    };
    final ranges = <(String, String)>[];
    var start = first;
    while (!start.isAfter(last)) {
      final nextStart = DateTime(start.year, start.month + step);
      final end = nextStart.subtract(const Duration(days: 1));
      ranges.add((
        DateKey.of(start),
        DateKey.of(end.isAfter(last) ? last : end),
      ));
      start = nextStart;
    }
    if (schedule != ClassFeeSchedule.yearly) {
      return [
        for (final (from, to) in ranges)
          ClassFeeSlot(fromDate: from, toDate: to, amount: amount),
      ];
    }
    final share = amount ~/ ranges.length;
    return [
      for (var i = 0; i < ranges.length; i++)
        ClassFeeSlot(
          fromDate: ranges[i].$1,
          toDate: ranges[i].$2,
          amount: i == ranges.length - 1
              ? amount - share * (ranges.length - 1)
              : share,
        ),
    ];
  }

  /// معاينة توليد رسوم القسم: كل تلميذ من [studentIds] مع كل فترة من [slots]،
  /// ويُعلَّم ما يتداخل مع رسوم مسجلة ليُتخطى. [discounts] تخفيض لكل تلميذ.
  Future<List<ClassFeePlanRow>> previewGeneration({
    required String classId,
    required List<String> studentIds,
    required List<ClassFeeSlot> slots,
    Map<String, ClassFeeDiscount> discounts = const {},
  }) async {
    for (final discount in discounts.values) {
      discount.check();
    }
    final names = <String, String>{};
    if (studentIds.isNotEmpty) {
      final rows = await (db.select(
        db.students,
      )..where((s) => s.id.isIn(studentIds))).get();
      for (final row in rows) {
        names[row.id] = '${row.firstName} ${row.lastName}';
      }
    }
    final plan = <ClassFeePlanRow>[];
    for (final studentId in studentIds) {
      for (final slot in slots) {
        plan.add(
          ClassFeePlanRow(
            studentId: studentId,
            studentName: names[studentId] ?? '',
            slot: slot,
            discount: discounts[studentId] ?? ClassFeeDiscount.none,
            skipReason: await _overlap(
              classId,
              studentId,
              slot.fromDate,
              slot.toDate,
            ),
          ),
        );
      }
    }
    return plan;
  }

  /// يحفظ أسطر المعاينة غير المتخطاة دفعة واحدة (تراجع واحد) ويعيد عددها.
  /// يُعاد فحص التداخل عند الحفظ فلا تتكرر فترة سُجلت بعد المعاينة.
  Future<int> generate(String classId, List<ClassFeePlanRow> plan) async {
    var created = 0;
    await writer.runUndoGroup('توليد رسوم القسم', () async {
      for (final row in plan) {
        if (row.skipped) continue;
        final overlap = await _overlap(
          classId,
          row.studentId,
          row.slot.fromDate,
          row.slot.toDate,
        );
        if (overlap != null) continue;
        await _saveFee(
          id: writer.newId(),
          classId: classId,
          studentId: row.studentId,
          slot: row.slot,
          discount: row.discount,
          note: '',
        );
        created++;
      }
    });
    return created;
  }

  Future<String?> _overlap(
    String classId,
    String studentId,
    String fromDate,
    String toDate,
  ) async {
    final overlap = await db
        .customSelect(
          'SELECT from_date, to_date FROM class_fee_periods '
          'WHERE class_id = ? AND student_id = ? AND deleted_at IS NULL '
          'AND from_date <= ? AND to_date >= ? LIMIT 1',
          variables: [
            Variable<String>(classId),
            Variable<String>(studentId),
            Variable<String>(toDate),
            Variable<String>(fromDate),
          ],
          readsFrom: {db.classFeePeriods},
        )
        .getSingleOrNull();
    if (overlap == null) return null;
    return 'للتلميذ رسوم مسجلة من ${overlap.read<String>('from_date')} '
        'إلى ${overlap.read<String>('to_date')} تتداخل مع هذه الفترة';
  }

  Future<void> _saveFee({
    required String id,
    required String classId,
    required String studentId,
    required ClassFeeSlot slot,
    required ClassFeeDiscount discount,
    required String note,
  }) {
    return writer.save(
      db.classFeePeriods,
      ClassFeePeriodsCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        classId: classId,
        studentId: studentId,
        fromDate: slot.fromDate,
        toDate: slot.toDate,
        amount: slot.amount,
        note: Value(note.trim()),
        discountType: Value(discount.type.code),
        discountValue: Value(discount.value),
        dueAmount: Value(discount.apply(slot.amount)),
      ),
      key: {'id': id},
    );
  }

  /// يحذف فترة رسوم لم يُدفع منها شيء.
  Future<void> deleteFeePeriod(String feeId) async {
    final paid = await _paidOf(feeId);
    if (paid > 0) {
      throw ValidationException.field(
        'fee',
        'دُفع من هذه الرسوم. احذف الدفعات أولاً',
      );
    }
    await writer.runUndoGroup('حذف رسوم القسم', () async {
      await writer.softDelete(db.classFeePeriods, key: {'id': feeId});
    });
  }

  /// فترات رسوم التلميذ في القسم، الأحدث أولاً.
  Stream<List<ClassFeeItem>> watchAccount(String classId, String studentId) {
    return db
        .customSelect(
          '${_feeSelect}WHERE f.class_id = ? AND f.student_id = ? '
          'AND f.deleted_at IS NULL ORDER BY f.from_date DESC',
          variables: [Variable<String>(classId), Variable<String>(studentId)],
          readsFrom: {db.classFeePeriods, db.classFeePayments},
        )
        .watch()
        .map((rows) => [for (final row in rows) _feeItem(row)]);
  }

  /// كل فترات رسوم التلميذ في كل أقسامه، الأحدث أولاً (تطبيق الوليّ).
  Stream<List<ClassFeeItem>> watchForStudent(String studentId) {
    return db
        .customSelect(
          '${_feeSelect}WHERE f.student_id = ? AND f.deleted_at IS NULL '
          'ORDER BY f.from_date DESC',
          variables: [Variable<String>(studentId)],
          readsFrom: {db.classFeePeriods, db.classFeePayments},
        )
        .watch()
        .map((rows) => [for (final row in rows) _feeItem(row)]);
  }

  /// ملخص حال فترات رسوم في يوم [on] (اليوم إن غاب) بمهلة [graceDays].
  ClassFeeStatus summarize(
    List<ClassFeeItem> items, {
    required int graceDays,
    String? on,
  }) => _status(items, graceDays, on: on);

  /// دفعات فترة رسوم.
  Stream<List<ClassFeePaymentRow>> watchPayments(String feeId) =>
      (db.select(db.classFeePayments)
            ..where((p) => p.feeId.equals(feeId) & p.deletedAt.isNull())
            ..orderBy([(p) => OrderingTerm.desc(p.paidAt)]))
          .watch();

  /// حال رسوم كل تلميذ في القسم، بمهلة [graceDays] يوماً بعد بداية الفترة.
  Stream<Map<String, ClassFeeStatus>> watchStatuses(
    String classId, {
    required int graceDays,
  }) {
    return db
        .customSelect(
          '${_feeSelect}WHERE f.class_id = ? AND f.deleted_at IS NULL',
          variables: [Variable<String>(classId)],
          readsFrom: {db.classFeePeriods, db.classFeePayments},
        )
        .watch()
        .map((rows) {
          final byStudent = <String, List<ClassFeeItem>>{};
          for (final row in rows) {
            final item = _feeItem(row);
            byStudent.putIfAbsent(item.fee.studentId, () => []).add(item);
          }
          return {
            for (final entry in byStudent.entries)
              entry.key: _status(entry.value, graceDays),
          };
        });
  }

  /// حال رسوم تلميذ في قسمه الآن (للماسح: «حاضر — عليه مستحقات»).
  Future<ClassFeeStatus> statusOf(
    String classId,
    String studentId, {
    required int graceDays,
    String? on,
  }) async {
    final rows = await db
        .customSelect(
          '${_feeSelect}WHERE f.class_id = ? AND f.student_id = ? '
          'AND f.deleted_at IS NULL',
          variables: [Variable<String>(classId), Variable<String>(studentId)],
          readsFrom: {db.classFeePeriods, db.classFeePayments},
        )
        .get();
    return _status([for (final row in rows) _feeItem(row)], graceDays, on: on);
  }

  /// كل التلاميذ المتأخرين في رسوم أقسامهم الحالية، الأقدم تأخراً أولاً.
  Stream<List<LateClassFee>> watchLate({required int graceDays}) {
    return db
        .customSelect(
          'SELECT f.*, COALESCE((SELECT SUM(p.amount) FROM class_fee_payments p '
          'WHERE p.fee_id = f.id AND p.deleted_at IS NULL), 0) AS paid, '
          'st.first_name, st.last_name, st.parent_phone, '
          'c.name AS class_name, l.name AS level_name '
          'FROM class_fee_periods f '
          'JOIN class_students cs ON cs.class_id = f.class_id '
          'AND cs.student_id = f.student_id AND cs.deleted_at IS NULL '
          'AND cs.left_at IS NULL '
          'JOIN students st ON st.id = f.student_id AND st.deleted_at IS NULL '
          'JOIN school_classes c ON c.id = f.class_id AND c.deleted_at IS NULL '
          'JOIN levels l ON l.id = c.level_id '
          'WHERE f.deleted_at IS NULL',
          readsFrom: {
            db.classFeePeriods,
            db.classFeePayments,
            db.classStudents,
            db.students,
            db.schoolClasses,
            db.levels,
          },
        )
        .watch()
        .map((rows) {
          final now = today;
          final late = <String, LateClassFee>{};
          for (final row in rows) {
            final item = _feeItem(row);
            if (item.state(now, graceDays) != ClassFeeState.late) continue;
            final key = item.fee.studentId;
            final previous = late[key];
            late[key] = LateClassFee(
              studentId: key,
              studentName:
                  '${row.read<String>('first_name')} '
                  '${row.read<String>('last_name')}',
              parentPhone: row.read<String>('parent_phone'),
              classId: item.fee.classId,
              className:
                  '${row.read<String>('level_name')} - '
                  '${row.read<String>('class_name')}',
              owed: (previous?.owed ?? 0) + item.remaining,
              since:
                  previous == null ||
                      item.fee.fromDate.compareTo(previous.since) < 0
                  ? item.fee.fromDate
                  : previous.since,
            );
          }
          return late.values.toList()
            ..sort((a, b) => a.since.compareTo(b.since));
        });
  }

  /// كل ما يلزم لكشف حساب التلميذ في القسم: فتراته (الأقدم أولاً) ودفعاتها
  /// (بترتيب الدفع).
  Future<({List<ClassFeeItem> fees, List<ClassFeePaymentRow> payments})>
  statement(String classId, String studentId) async {
    final fees = (await watchAccount(
      classId,
      studentId,
    ).first).reversed.toList();
    final ids = [for (final item in fees) item.fee.id];
    final payments = ids.isEmpty
        ? <ClassFeePaymentRow>[]
        : await (db.select(db.classFeePayments)
                ..where((p) => p.feeId.isIn(ids) & p.deletedAt.isNull())
                ..orderBy([(p) => OrderingTerm.asc(p.paidAt)]))
              .get();
    return (fees: fees, payments: payments);
  }

  /// يسجّل دفعة على فترة رسوم ويعيد رقم الوصل.
  Future<String> pay(String feeId, int amount, {String note = ''}) async {
    final fee =
        await (db.select(db.classFeePeriods)
              ..where((f) => f.id.equals(feeId) & f.deletedAt.isNull()))
            .getSingleOrNull();
    if (fee == null) {
      throw ValidationException.field('fee', 'الرسوم غير موجودة');
    }
    final remaining = fee.dueAmount - await _paidOf(feeId);
    if (amount <= 0) {
      throw ValidationException.field('amount', 'اكتب المبلغ المدفوع');
    }
    if (amount > remaining) {
      throw ValidationException.field(
        'amount',
        'المبلغ أكبر من الباقي ($remaining)',
      );
    }
    final receipt = await nextReceiptNumber();
    final id = writer.newId();
    await writer.runUndoGroup('دفع رسوم القسم $receipt', () async {
      await writer.save(
        db.classFeePayments,
        ClassFeePaymentsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          feeId: feeId,
          studentId: fee.studentId,
          amount: amount,
          receiptNumber: receipt,
          paidAt: writer.now(),
          paidBy: writer.actor().userId,
          note: Value(note.trim()),
        ),
        key: {'id': id},
      );
      final payment = await (db.select(
        db.classFeePayments,
      )..where((p) => p.id.equals(id))).getSingle();
      await SmsEventService(db, writer).classPaymentReceipt(payment);
    });
    return receipt;
  }

  /// يلغي دفعة (يبقى رقم وصلها محجوزاً فلا يُعاد استعماله).
  Future<void> deletePayment(String paymentId) async {
    await writer.runUndoGroup('حذف دفعة رسوم القسم', () async {
      await writer.softDelete(db.classFeePayments, key: {'id': paymentId});
    });
  }

  /// رقم الوصل التالي لرسوم الأقسام على هذا الجهاز: «ABC-C000001».
  /// الأرقام المحذوفة تبقى محسوبة فلا يتكرر رقم.
  Future<String> nextReceiptNumber() async {
    final prefix = '${await device.receiptPrefix()}-C';
    final row = await db
        .customSelect(
          'SELECT MAX(CAST(substr(receipt_number, ?) AS INTEGER)) AS last '
          'FROM class_fee_payments WHERE receipt_number LIKE ?',
          variables: [
            Variable<int>(prefix.length + 1),
            Variable<String>('$prefix%'),
          ],
          readsFrom: {db.classFeePayments},
        )
        .getSingle();
    final next = (row.read<int?>('last') ?? 0) + 1;
    return '$prefix${next.toString().padLeft(6, '0')}';
  }

  // --------------------------------------------------------------------------

  static const String _feeSelect =
      'SELECT f.*, COALESCE((SELECT SUM(p.amount) FROM class_fee_payments p '
      'WHERE p.fee_id = f.id AND p.deleted_at IS NULL), 0) AS paid '
      'FROM class_fee_periods f ';

  ClassFeeItem _feeItem(QueryRow row) => ClassFeeItem(
    fee: db.classFeePeriods.map(row.data),
    paid: row.read<int>('paid'),
  );

  ClassFeeStatus _status(
    List<ClassFeeItem> items,
    int graceDays, {
    String? on,
  }) {
    final now = on ?? today;
    final started = [
      for (final item in items)
        if (item.fee.fromDate.compareTo(now) <= 0) item,
    ];
    final owed = started.fold<int>(0, (sum, item) => sum + item.remaining);
    String? lateSince;
    var anyPaid = false;
    for (final item in started) {
      if (item.paid > 0) anyPaid = true;
      if (item.state(now, graceDays) == ClassFeeState.late &&
          (lateSince == null || item.fee.fromDate.compareTo(lateSince) < 0)) {
        lateSince = item.fee.fromDate;
      }
    }
    final state = lateSince != null
        ? ClassFeeState.late
        : started.isEmpty
        ? (items.isEmpty ? ClassFeeState.none : ClassFeeState.paid)
        : owed == 0
        ? ClassFeeState.paid
        : anyPaid
        ? ClassFeeState.partial
        : ClassFeeState.unpaid;
    return ClassFeeStatus(state: state, owed: owed, lateSince: lateSince);
  }

  Future<int> _paidOf(String feeId) async {
    final row = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount), 0) AS paid FROM class_fee_payments '
          'WHERE fee_id = ? AND deleted_at IS NULL',
          variables: [Variable<String>(feeId)],
          readsFrom: {db.classFeePayments},
        )
        .getSingle();
    return row.read<int>('paid');
  }
}
