import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'class_service.dart';
import 'date_key.dart';
import 'money.dart';
import 'payment_service.dart';
import 'sms_event_service.dart';

/// نماذج أجر أستاذ القسم (§4.11.1).
enum TeacherPayModel {
  monthlySalary('monthlySalary', 'راتب شهري ثابت', monthly: true),
  perHour('perHour', 'بالساعة'),
  perSession('perSession', 'بالحصة'),
  perStudentPerSession('perStudentPerSession', 'على كل تلميذ في كل حصة'),
  perSessionByCount('perSessionByCount', 'بالحصة حسب عدد التلاميذ'),
  perStudentPerMonth(
    'perStudentPerMonth',
    'على كل تلميذ في الشهر',
    monthly: true,
  ),
  percentOfFees('percentOfFees', 'نسبة من الرسوم المحصّلة', monthly: true);

  const TeacherPayModel(this.code, this.label, {this.monthly = false});

  final String code;
  final String label;

  /// يُحسب مرة في الشهر لا لكل حصة.
  final bool monthly;

  /// يحتاج عدد التلاميذ (الحاضرين مع الغائبين دون رخصة، أو المنتسبين) في كل حصة.
  bool get usesCount =>
      this == perStudentPerSession || this == perSessionByCount;

  static TeacherPayModel of(String code) =>
      values.firstWhere((m) => m.code == code, orElse: () => perSession);
}

/// حالة أستاذ حصة القسم.
enum ClassTeacherStatus {
  scheduled('scheduled', 'لم يُسجَّل'),
  present('present', 'حاضر'),
  late('late', 'متأخر'),
  absent('absent', 'غائب'),
  excused('excused', 'غائب برخصة'),
  substitute('substitute', 'عوّضه أستاذ آخر');

  const ClassTeacherStatus(this.code, this.label);

  final String code;
  final String label;

  static ClassTeacherStatus of(String code) =>
      values.firstWhere((s) => s.code == code, orElse: () => scheduled);
}

/// شريحة عدد تلاميذ: من [from] إلى [to] (مفتوحة إن كانت `null`) بمبلغ [amount] للحصة.
class PayTier {
  const PayTier({required this.from, required this.to, required this.amount});

  final int from;
  final int? to;
  final int amount;

  bool contains(int count) => count >= from && (to == null || count <= to!);

  Map<String, Object?> toJson() => {'from': from, 'to': to, 'amount': amount};

  static List<PayTier> parse(String? json) {
    if (json == null || json.trim().isEmpty) return const [];
    try {
      final list = jsonDecode(json);
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map && item['from'] is int && item['amount'] is int)
            PayTier(
              from: item['from'] as int,
              to: item['to'] is int ? item['to'] as int : null,
              amount: item['amount'] as int,
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  static String encode(List<PayTier> tiers) =>
      jsonEncode([for (final tier in tiers) tier.toJson()]);

  /// خطأ الشرائح بالعربية، أو `null`: تبدأ من 1، متجاورة بلا فجوة ولا تداخل، والمفتوحة آخرها.
  static String? validate(List<PayTier> tiers) {
    if (tiers.isEmpty) return 'أضف شريحة واحدة على الأقل';
    if (tiers.first.from != 1) return 'الشريحة الأولى تبدأ من تلميذ واحد';
    for (var i = 0; i < tiers.length; i++) {
      final tier = tiers[i];
      if (tier.amount < 0) return 'مبلغ الشريحة لا يكون سالباً';
      final to = tier.to;
      if (to == null) {
        if (i != tiers.length - 1) return 'الشريحة المفتوحة تكون الأخيرة';
        continue;
      }
      if (to < tier.from) return 'نهاية الشريحة قبل بدايتها';
      if (i + 1 < tiers.length && tiers[i + 1].from != to + 1) {
        return 'الشريحة بعد ${tier.from}–$to تبدأ من ${to + 1}';
      }
    }
    return null;
  }

  /// مبلغ الشريحة التي يقع فيها [count]، وصفر خارجها.
  static int amountFor(List<PayTier> tiers, int count) {
    for (final tier in tiers) {
      if (tier.contains(count)) return tier.amount;
    }
    return 0;
  }
}

/// سطر من كشف أجر أستاذ الأقسام.
class ClassPayLine {
  const ClassPayLine({
    required this.month,
    required this.kind,
    required this.label,
    required this.amount,
    this.sessions = 0,
    this.minutes = 0,
    this.detail = '',
  });

  /// `YYYY-MM`.
  final String month;

  /// `sessions` حصص، `base` أساس/راتب شهري، `monthly` تلاميذ الشهر أو نسبة الرسوم،
  /// `absence` خصم غياب، `late` خصم تأخر، `unruled` حصص بلا قاعدة أجر.
  final String kind;

  /// القسم والمادة، أو وصف البند.
  final String label;
  final int amount;
  final int sessions;
  final int minutes;

  /// النموذج والعدد المعتمد مثلاً.
  final String detail;

  Map<String, Object?> toJson() => {
    'month': month,
    'kind': kind,
    'label': label,
    'amount': amount,
    'sessions': sessions,
    'minutes': minutes,
    'detail': detail,
  };

  static ClassPayLine fromJson(Map<String, Object?> json) => ClassPayLine(
    month: json['month'] as String? ?? '',
    kind: json['kind'] as String? ?? 'sessions',
    label: json['label'] as String? ?? '',
    amount: json['amount'] as int? ?? 0,
    sessions: json['sessions'] as int? ?? 0,
    minutes: json['minutes'] as int? ?? 0,
    detail: json['detail'] as String? ?? '',
  );
}

/// كشف أجر أستاذ الأقسام بين تاريخين.
class ClassPayStatement {
  const ClassPayStatement({
    required this.teacherId,
    required this.from,
    required this.to,
    required this.lines,
  });

  final String teacherId;
  final String from;
  final String to;
  final List<ClassPayLine> lines;

  int get total => lines.fold(0, (sum, line) => sum + line.amount);

  /// حصص منعقدة لم تجد قاعدة أجر تنطبق عليها.
  int get unruledSessions => lines
      .where((line) => line.kind == 'unruled')
      .fold(0, (sum, line) => sum + line.sessions);

  /// الشهر ← المستحق فيه.
  Map<String, int> get byMonth {
    final result = <String, int>{};
    for (final line in lines) {
      result[line.month] = (result[line.month] ?? 0) + line.amount;
    }
    return result;
  }

  String toJson() => jsonEncode({
    'from': from,
    'to': to,
    'lines': [for (final line in lines) line.toJson()],
  });
}

/// حساب أستاذ الأقسام: ما استحقه وما دُفع له.
class ClassTeacherAccount {
  const ClassTeacherAccount({
    required this.teacherId,
    required this.statement,
    required this.payments,
  });

  final String teacherId;

  /// كشفه منذ أول قاعدة أجر إلى اليوم.
  final ClassPayStatement statement;

  /// دفعاته، الأحدث أولاً.
  final List<ClassTeacherPaymentRow> payments;

  int get earned => statement.total;
  int get paid => payments.fold(0, (sum, p) => sum + p.amount);
  int get balance => earned - paid;
  int get remaining => balance > 0 ? balance : 0;
  Map<String, int> get byMonth => statement.byMonth;
}

/// أستاذ له حساب في الأقسام، لقائمة «خلاص الأساتذة».
class ClassTeacherBalance {
  const ClassTeacherBalance({
    required this.teacherId,
    required this.name,
    required this.account,
  });

  final String teacherId;
  final String name;
  final ClassTeacherAccount account;
}

/// قواعد أجر أساتذة الأقسام وحساب مستحقاتهم ودفعها بوصل (§4.11).
///
/// الحساب حتمي ولا يكتب شيئاً: يُعاد من الحصص المنعقدة فعلاً كلما طُلب.
class ClassPayoutService {
  ClassPayoutService(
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

  // --------------------------------------------------------------- القواعد

  Stream<List<TeacherPayRuleRow>> watchRules(String teacherId) =>
      (db.select(db.teacherPayRules)
            ..where((r) => r.teacherId.equals(teacherId) & r.deletedAt.isNull())
            ..orderBy([
              (r) => OrderingTerm.desc(r.validFrom),
              (r) => OrderingTerm.asc(r.createdAt),
            ]))
          .watch();

  Future<List<TeacherPayRuleRow>> _rules(String teacherId) => (db.select(
    db.teacherPayRules,
  )..where((r) => r.teacherId.equals(teacherId) & r.deletedAt.isNull())).get();

  /// يتحقق من القاعدة ويحفظها. قاعدة جديدة بنفس النطاق تُنهي السابقة المفتوحة يوماً قبل سريانها،
  /// فيبقى أجر ما قبلها كما كان.
  Future<String> saveRule({
    String? id,
    required String teacherId,
    String? classId,
    String? subjectId,
    required TeacherPayModel model,
    int rate = 0,
    String countBasis = 'present',
    List<PayTier> tiers = const [],
    int? percent,
    int baseAmount = 0,
    int absenceDeduction = 0,
    int lateDeductionPerMinute = 0,
    int? minPerSession,
    int? maxPerSession,
    bool weightByHours = true,
    required String validFrom,
    String? validTo,
    String note = '',
  }) async {
    final errors = <String, String>{};
    final validDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    if (!validDate.hasMatch(validFrom)) {
      errors['validFrom'] = 'اختر تاريخ السريان';
    }
    if (validTo != null &&
        (!validDate.hasMatch(validTo) || validTo.compareTo(validFrom) < 0)) {
      errors['validTo'] = 'نهاية السريان بعد بدايته';
    }
    switch (model) {
      case TeacherPayModel.monthlySalary:
        if (baseAmount <= 0) errors['baseAmount'] = 'اكتب الراتب الشهري';
      case TeacherPayModel.perHour ||
          TeacherPayModel.perSession ||
          TeacherPayModel.perStudentPerSession ||
          TeacherPayModel.perStudentPerMonth:
        if (rate <= 0) errors['rate'] = 'اكتب المبلغ';
      case TeacherPayModel.perSessionByCount:
        final error = PayTier.validate(tiers);
        if (error != null) errors['tiers'] = error;
      case TeacherPayModel.percentOfFees:
        if (percent == null || percent <= 0 || percent > 100) {
          errors['percent'] = 'النسبة من 1 إلى 100';
        }
    }
    if (rate < 0 || baseAmount < 0) errors['rate'] = 'المبلغ لا يكون سالباً';
    if (absenceDeduction < 0 || lateDeductionPerMinute < 0) {
      errors['deduction'] = 'الخصم لا يكون سالباً';
    }
    if (minPerSession != null &&
        maxPerSession != null &&
        maxPerSession < minPerSession) {
      errors['maxPerSession'] = 'الحد الأعلى أصغر من الأدنى';
    }
    if (countBasis != 'present' && countBasis != 'enrolled') {
      errors['countBasis'] = 'اختر أساس العدد';
    }
    if (errors.isNotEmpty) throw ValidationException(errors);

    // القراءة قبل الكتابة.
    final previous = id != null
        ? const <TeacherPayRuleRow>[]
        : [
            for (final rule in await _rules(teacherId))
              if (rule.classId == classId &&
                  rule.subjectId == subjectId &&
                  rule.validTo == null &&
                  rule.validFrom.compareTo(validFrom) < 0)
                rule,
          ];
    final stamp = writer.now();
    final ruleId = id ?? writer.newId();
    final dayBefore = DateKey.of(
      DateKey.parse(validFrom).subtract(const Duration(days: 1)),
    );
    await writer.runUndoGroup('قاعدة أجر أستاذ القسم', () async {
      for (final rule in previous) {
        await writer.patch(
          db.teacherPayRules,
          key: {'id': rule.id},
          values: {'valid_to': dayBefore},
        );
      }
      await writer.save(
        db.teacherPayRules,
        TeacherPayRulesCompanion(
          id: Value(ruleId),
          createdAt: Value(stamp),
          updatedAt: Value(stamp),
          teacherId: Value(teacherId),
          classId: Value(classId),
          subjectId: Value(subjectId),
          model: Value(model.code),
          rate: Value(rate),
          countBasis: Value(countBasis),
          tiersJson: Value(
            model == TeacherPayModel.perSessionByCount
                ? PayTier.encode(tiers)
                : null,
          ),
          percent: Value(
            model == TeacherPayModel.percentOfFees ? percent : null,
          ),
          baseAmount: Value(baseAmount),
          absenceDeduction: Value(absenceDeduction),
          lateDeductionPerMinute: Value(lateDeductionPerMinute),
          minPerSession: Value(minPerSession),
          maxPerSession: Value(maxPerSession),
          weightByHours: Value(weightByHours),
          validFrom: Value(validFrom),
          validTo: Value(validTo),
          note: Value(note.trim()),
        ),
        key: {'id': ruleId},
      );
    });
    return ruleId;
  }

  /// القواعد بعد حفظ [draft]: تحل محل نسختها، وتُنهي السابقة المفتوحة بنفس النطاق.
  static List<TeacherPayRuleRow> withDraft(
    List<TeacherPayRuleRow> rules,
    TeacherPayRuleRow draft,
  ) {
    final dayBefore = DateKey.of(
      DateKey.parse(draft.validFrom).subtract(const Duration(days: 1)),
    );
    return [
      for (final rule in rules)
        if (rule.id != draft.id)
          rule.classId == draft.classId &&
                  rule.subjectId == draft.subjectId &&
                  rule.validTo == null &&
                  rule.validFrom.compareTo(draft.validFrom) < 0
              ? rule.copyWith(validTo: Value(dayBefore))
              : rule,
      draft,
    ];
  }

  Future<bool> deleteRule(String id) =>
      writer.softDelete(db.teacherPayRules, key: {'id': id});

  /// القاعدة التي تسري على حصة: الأخص نطاقاً (قسم ومادة، ثم قسم، ثم مادة، ثم العامة)، ثم الأحدث سرياناً.
  static TeacherPayRuleRow? ruleFor(
    Iterable<TeacherPayRuleRow> rules, {
    required String classId,
    required String subjectId,
    required String date,
  }) {
    TeacherPayRuleRow? best;
    var bestScore = -1;
    for (final rule in rules) {
      if (rule.validFrom.compareTo(date) > 0) continue;
      if (rule.validTo != null && rule.validTo!.compareTo(date) < 0) continue;
      if (rule.classId != null && rule.classId != classId) continue;
      if (rule.subjectId != null && rule.subjectId != subjectId) continue;
      final score =
          (rule.classId != null ? 2 : 0) + (rule.subjectId != null ? 1 : 0);
      if (score > bestScore ||
          (score == bestScore &&
              rule.validFrom.compareTo(best!.validFrom) > 0)) {
        best = rule;
        bestScore = score;
      }
    }
    return best;
  }

  /// أجر حصة واحدة بقاعدتها (للنماذج التي تُحسب بالحصة؛ صفر للشهرية).
  static int sessionAmount(
    TeacherPayRuleRow rule, {
    required int minutes,
    required int count,
  }) {
    final model = TeacherPayModel.of(rule.model);
    if (model.monthly) return 0;
    var amount = switch (model) {
      TeacherPayModel.perHour => (rule.rate * minutes / 60).round(),
      TeacherPayModel.perSession => rule.rate,
      TeacherPayModel.perStudentPerSession => rule.rate * count,
      TeacherPayModel.perSessionByCount => PayTier.amountFor(
        PayTier.parse(rule.tiersJson),
        count,
      ),
      _ => 0,
    };
    if (rule.minPerSession != null && amount < rule.minPerSession!) {
      amount = rule.minPerSession!;
    }
    if (rule.maxPerSession != null && amount > rule.maxPerSession!) {
      amount = rule.maxPerSession!;
    }
    return amount;
  }

  // ---------------------------------------------------------------- الكشف

  /// كشف الأستاذ [teacherId] من [from] إلى [to] (شاملين). لا يغيّر شيئاً.
  ///
  /// [draft] قاعدة لم تُحفظ بعد («محاكاة هذا الشهر»): تُحسب كأنها محفوظة.
  Future<ClassPayStatement> statement(
    String teacherId, {
    required String from,
    required String to,
    TeacherPayRuleRow? draft,
  }) async {
    var rules = await _rules(teacherId);
    if (draft != null) rules = withDraft(rules, draft);
    final sessions = await db
        .customSelect(
          'SELECT se.id, se.class_id, se.subject_id, se.date, se.start_minutes, '
          'se.end_minutes, se.status, se.teacher_id, se.teacher_status, '
          'se.teacher_late_minutes, se.substitute_teacher_id, se.held_at, '
          'c.name AS class_name, l.name AS level_name, sub.name AS subject, '
          // الحاضر والغائب دون رخصة يُحسبان للأستاذ في أجر «على كل تلميذ»؛ الغائب برخصة لا يُحسب.
          '(SELECT COUNT(*) FROM class_attendance a WHERE a.session_id = se.id '
          "AND a.deleted_at IS NULL AND a.status IN ('present', 'late', 'absent')) "
          'AS present, '
          '(SELECT COUNT(*) FROM class_attendance a WHERE a.session_id = se.id '
          'AND a.deleted_at IS NULL) AS marked '
          'FROM class_sessions se '
          'JOIN school_classes c ON c.id = se.class_id '
          'JOIN levels l ON l.id = c.level_id '
          'JOIN subjects sub ON sub.id = se.subject_id '
          'WHERE se.deleted_at IS NULL AND se.date >= ? AND se.date <= ? '
          'AND (se.teacher_id = ? OR se.substitute_teacher_id = ?) '
          'ORDER BY se.date, se.start_minutes',
          variables: [
            Variable<String>(from),
            Variable<String>(to),
            Variable<String>(teacherId),
            Variable<String>(teacherId),
          ],
          readsFrom: {
            db.classSessions,
            db.classAttendance,
            db.schoolClasses,
            db.levels,
            db.subjects,
          },
        )
        .get();
    final roster = <String, List<ClassStudentRow>>{};
    Future<List<ClassStudentRow>> rosterOf(
      String classId,
    ) async => roster[classId] ??= await (db.select(
      db.classStudents,
    )..where((cs) => cs.classId.equals(classId) & cs.deletedAt.isNull())).get();

    final grouped = <String, _Bucket>{};
    final monthly = <String, _MonthlyBucket>{};
    for (final row in sessions) {
      if (row.read<String>('status') == 'cancelled') continue;
      final date = row.read<String>('date');
      final month = date.substring(0, 7);
      final classId = row.read<String>('class_id');
      final subjectId = row.read<String>('subject_id');
      final status = ClassTeacherStatus.of(row.read<String>('teacher_status'));
      final substitute = row.read<String?>('substitute_teacher_id');
      final owner = row.read<String>('teacher_id');
      final earner =
          status == ClassTeacherStatus.substitute && substitute != null
          ? substitute
          : owner;
      final label =
          '${row.read<String>('level_name')} - ${row.read<String>('class_name')}'
          ' · ${row.read<String>('subject')}';
      final rule = ruleFor(
        rules,
        classId: classId,
        subjectId: subjectId,
        date: date,
      );
      if (owner == teacherId && status == ClassTeacherStatus.absent) {
        // غياب بلا بديل ولا رخصة: لا أجر، وخصم إن نصّت عليه القاعدة.
        final deduction = rule?.absenceDeduction ?? 0;
        final bucket = grouped.putIfAbsent(
          '$month|absence|$classId|$subjectId',
          () => _Bucket(month, 'absence', label),
        );
        bucket.sessions++;
        bucket.amount -= deduction;
        continue;
      }
      if (earner != teacherId) continue;
      if (status == ClassTeacherStatus.excused) continue;
      final held =
          row.read<int?>('held_at') != null ||
          row.read<int>('marked') > 0 ||
          status == ClassTeacherStatus.present ||
          status == ClassTeacherStatus.late;
      if (!held) continue;
      final minutes =
          row.read<int>('end_minutes') - row.read<int>('start_minutes');
      if (rule == null) {
        final bucket = grouped.putIfAbsent(
          '$month|unruled|$classId|$subjectId',
          () => _Bucket(month, 'unruled', label),
        );
        bucket.sessions++;
        bucket.minutes += minutes;
        continue;
      }
      final model = TeacherPayModel.of(rule.model);
      var count = 0;
      if (model.usesCount) {
        if (rule.countBasis == 'enrolled') {
          final start = DateKey.parse(date);
          final end = start.add(const Duration(days: 1));
          count = (await rosterOf(classId))
              .where(
                (cs) =>
                    cs.joinedAt < end.millisecondsSinceEpoch &&
                    (cs.leftAt == null ||
                        cs.leftAt! >= start.millisecondsSinceEpoch),
              )
              .length;
        } else {
          count = row.read<int>('present');
        }
      }
      final bucket = grouped.putIfAbsent(
        '$month|sessions|$classId|$subjectId|${rule.id}',
        () => _Bucket(month, 'sessions', label, model: model),
      );
      bucket.sessions++;
      bucket.minutes += minutes;
      bucket.counts.add(count);
      bucket.amount += sessionAmount(rule, minutes: minutes, count: count);
      final late = row.read<int>('teacher_late_minutes');
      if (late > 0 && rule.lateDeductionPerMinute > 0) {
        final lateBucket = grouped.putIfAbsent(
          '$month|late|$classId|$subjectId',
          () => _Bucket(month, 'late', label),
        );
        lateBucket.sessions++;
        lateBucket.minutes += late;
        lateBucket.amount -= late * rule.lateDeductionPerMinute;
      }
      if (model == TeacherPayModel.perStudentPerMonth ||
          model == TeacherPayModel.percentOfFees) {
        monthly
                .putIfAbsent(
                  '$month|$classId|${rule.id}',
                  () => _MonthlyBucket(month, classId, rule, label),
                )
                .minutes +=
            minutes;
      }
    }

    final lines = <ClassPayLine>[
      for (final bucket in grouped.values) bucket.line(),
    ];
    for (final bucket in monthly.values) {
      lines.add(await _monthlyLine(bucket, rosterOf));
    }
    lines.addAll(_baseLines(rules, from: from, to: to));
    lines.sort((a, b) {
      final byMonth = a.month.compareTo(b.month);
      if (byMonth != 0) return byMonth;
      return _kindOrder(a.kind).compareTo(_kindOrder(b.kind));
    });
    return ClassPayStatement(
      teacherId: teacherId,
      from: from,
      to: to,
      lines: lines,
    );
  }

  static int _kindOrder(String kind) => switch (kind) {
    'base' => 0,
    'sessions' => 1,
    'monthly' => 2,
    'unruled' => 3,
    'late' => 4,
    _ => 5,
  };

  /// بنود «على كل تلميذ في الشهر» و«نسبة من الرسوم»، موزعة بنسبة ساعات الأستاذ من ساعات القسم.
  Future<ClassPayLine> _monthlyLine(
    _MonthlyBucket bucket,
    Future<List<ClassStudentRow>> Function(String) rosterOf,
  ) async {
    final rule = bucket.rule;
    final model = TeacherPayModel.of(rule.model);
    final first = DateTime.parse('${bucket.month}-01');
    final next = DateTime(first.year, first.month + 1);
    var share = 1.0;
    if (rule.weightByHours) {
      final total = await db
          .customSelect(
            'SELECT COALESCE(SUM(se.end_minutes - se.start_minutes), 0) AS m '
            'FROM class_sessions se WHERE se.class_id = ? '
            'AND se.deleted_at IS NULL AND se.date LIKE ? '
            "AND se.status != 'cancelled' "
            "AND se.teacher_status NOT IN ('absent', 'excused') "
            "AND (se.held_at IS NOT NULL OR se.teacher_status IN ('present', 'late') "
            'OR EXISTS (SELECT 1 FROM class_attendance a WHERE a.session_id = se.id '
            'AND a.deleted_at IS NULL))',
            variables: [
              Variable<String>(bucket.classId),
              Variable<String>('${bucket.month}-%'),
            ],
            readsFrom: {db.classSessions, db.classAttendance},
          )
          .getSingle();
      final minutes = total.read<int>('m');
      if (minutes > 0) share = bucket.minutes / minutes;
    }
    final percentText = '${(share * 100).round()}% من ساعات القسم';
    if (model == TeacherPayModel.perStudentPerMonth) {
      final enrolled = (await rosterOf(bucket.classId))
          .where(
            (cs) =>
                cs.joinedAt < next.millisecondsSinceEpoch &&
                (cs.leftAt == null ||
                    cs.leftAt! >= first.millisecondsSinceEpoch),
          )
          .length;
      return ClassPayLine(
        month: bucket.month,
        kind: 'monthly',
        label: bucket.label,
        amount: (rule.rate * enrolled * share).round(),
        detail:
            '$enrolled تلميذ × ${Money.format(rule.rate)}'
            '${rule.weightByHours ? '، $percentText' : ''}',
      );
    }
    final paid = await db
        .customSelect(
          'SELECT COALESCE(SUM(p.amount), 0) AS paid FROM class_fee_payments p '
          'JOIN class_fee_periods f ON f.id = p.fee_id '
          'WHERE f.class_id = ? AND p.deleted_at IS NULL '
          'AND p.paid_at >= ? AND p.paid_at < ?',
          variables: [
            Variable<String>(bucket.classId),
            Variable<int>(first.millisecondsSinceEpoch),
            Variable<int>(next.millisecondsSinceEpoch),
          ],
          readsFrom: {db.classFeePayments, db.classFeePeriods},
        )
        .getSingle();
    final collected = paid.read<int>('paid');
    final percent = rule.percent ?? 0;
    return ClassPayLine(
      month: bucket.month,
      kind: 'monthly',
      label: bucket.label,
      amount: (collected * percent / 100 * share).round(),
      detail:
          '$percent% من ${Money.format(collected)} محصَّلة'
          '${rule.weightByHours ? '، $percentText' : ''}',
    );
  }

  /// الأساس الشهري والراتب الثابت، بنسبة أيام الدراسة المشمولة من كل شهر.
  List<ClassPayLine> _baseLines(
    List<TeacherPayRuleRow> rules, {
    required String from,
    required String to,
  }) {
    final lines = <ClassPayLine>[];
    for (final rule in rules) {
      if (rule.baseAmount <= 0) continue;
      final start = _max(from, rule.validFrom);
      final end = rule.validTo == null ? to : _min(to, rule.validTo!);
      if (start.compareTo(end) > 0) continue;
      var month = start.substring(0, 7);
      while (month.compareTo(end.substring(0, 7)) <= 0) {
        final monthStart = '$month-01';
        final next = DateKey.shiftMonth(month, 1);
        final monthEnd = DateKey.of(
          DateKey.parse('$next-01').subtract(const Duration(days: 1)),
        );
        final covered = _studyDays(
          _max(monthStart, start),
          _min(monthEnd, end),
        );
        final all = _studyDays(monthStart, monthEnd);
        if (covered > 0 && all > 0) {
          final model = TeacherPayModel.of(rule.model);
          lines.add(
            ClassPayLine(
              month: month,
              kind: 'base',
              label: model == TeacherPayModel.monthlySalary
                  ? 'راتب شهري'
                  : 'أساس شهري',
              amount: (rule.baseAmount * covered / all).round(),
              detail: covered == all
                  ? Money.format(rule.baseAmount)
                  : '${Money.format(rule.baseAmount)} × $covered/$all يوم دراسة',
            ),
          );
        }
        month = next;
      }
    }
    return lines;
  }

  static String _max(String a, String b) => a.compareTo(b) >= 0 ? a : b;
  static String _min(String a, String b) => a.compareTo(b) <= 0 ? a : b;

  /// أيام الدراسة (الأحد إلى الخميس) بين تاريخين شاملين.
  static int _studyDays(String from, String to) {
    var count = 0;
    var day = DateKey.parse(from);
    final last = DateKey.parse(to);
    while (!day.isAfter(last)) {
      if (ClassService.studyWeekdays.contains(day.weekday)) count++;
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return count;
  }

  // ---------------------------------------------------------------- الحساب

  /// حساب الأستاذ منذ أول قاعدة أجر له إلى اليوم.
  Future<ClassTeacherAccount> account(String teacherId) async {
    final rules = await _rules(teacherId);
    final payments =
        await (db.select(db.classTeacherPayments)
              ..where(
                (p) => p.teacherId.equals(teacherId) & p.deletedAt.isNull(),
              )
              ..orderBy([(p) => OrderingTerm.desc(p.paidAt)]))
            .get();
    final from = rules.isEmpty
        ? today
        : rules.map((r) => r.validFrom).reduce(_min);
    return ClassTeacherAccount(
      teacherId: teacherId,
      statement: await statement(teacherId, from: from, to: today),
      payments: payments,
    );
  }

  /// أساتذة الأقسام الذين لهم قاعدة أجر أو دفعة، بأرصدتهم.
  Future<List<ClassTeacherBalance>> balances() async {
    final teachers = await db
        .customSelect(
          'SELECT t.id, t.name FROM teachers t WHERE t.deleted_at IS NULL AND ('
          'EXISTS (SELECT 1 FROM teacher_pay_rules r WHERE r.teacher_id = t.id '
          'AND r.deleted_at IS NULL) OR EXISTS (SELECT 1 FROM '
          'class_teacher_payments p WHERE p.teacher_id = t.id '
          'AND p.deleted_at IS NULL)) ORDER BY t.name',
          readsFrom: {db.teachers, db.teacherPayRules, db.classTeacherPayments},
        )
        .get();
    return [
      for (final row in teachers)
        ClassTeacherBalance(
          teacherId: row.read<String>('id'),
          name: row.read<String>('name'),
          account: await account(row.read<String>('id')),
        ),
    ];
  }

  /// يتغيّر عند أي حصة أو حضور أو قاعدة أو دفعة، لإعادة حساب الأرصدة في الواجهة.
  Stream<void> watchChanges() => db
      .customSelect(
        'SELECT (SELECT MAX(updated_at) FROM class_sessions) AS a, '
        '(SELECT MAX(updated_at) FROM class_attendance) AS b, '
        '(SELECT MAX(updated_at) FROM teacher_pay_rules) AS c, '
        '(SELECT MAX(updated_at) FROM class_teacher_payments) AS d, '
        '(SELECT MAX(updated_at) FROM class_fee_payments) AS e',
        readsFrom: {
          db.classSessions,
          db.classAttendance,
          db.teacherPayRules,
          db.classTeacherPayments,
          db.classFeePayments,
        },
      )
      .watch()
      .map((_) {});

  // ----------------------------------------------------------------- الدفع

  /// رقم وصل دفع أستاذ القسم التالي لهذا الجهاز: `[prefix]-K00001` (المحذوف لا يُعاد رقمه).
  Future<String> nextReceiptNumber() async {
    final prefix = '${await device.receiptPrefix()}-K';
    final row = await db
        .customSelect(
          'SELECT MAX(CAST(substr(receipt_number, ?) AS INTEGER)) AS last '
          'FROM class_teacher_payments WHERE receipt_number LIKE ?',
          variables: [
            Variable<int>(prefix.length + 1),
            Variable<String>('$prefix%'),
          ],
          readsFrom: {db.classTeacherPayments},
        )
        .getSingle();
    final next = (row.read<int?>('last') ?? 0) + 1;
    return '$prefix${next.toString().padLeft(5, '0')}';
  }

  /// يدفع للأستاذ [amount] من رصيده في الأقسام بوصل. يرمي [ValidationException] لمبلغ غير موجب
  /// أو أكبر من الباقي.
  Future<ClassTeacherPaymentRow> pay({
    required String teacherId,
    required int amount,
    String note = '',
    String? periodKey,
  }) async {
    // القراءة كلها قبل الكتابة.
    final current = await account(teacherId);
    if (amount <= 0) {
      throw ValidationException.field('amount', 'أدخل مبلغاً أكبر من صفر');
    }
    if (amount > current.remaining) {
      throw ValidationException.field(
        'amount',
        'المبلغ يزيد عن الباقي للأستاذ (${Money.format(current.remaining)})',
      );
    }
    final receipt = await nextReceiptNumber();
    final stamp = writer.now();
    final row = ClassTeacherPaymentRow(
      id: writer.newId(),
      createdAt: stamp,
      updatedAt: stamp,
      teacherId: teacherId,
      amount: amount,
      receiptNumber: receipt,
      dueBefore: current.remaining,
      paidAt: stamp,
      paidBy: writer.actor().userId,
      note: note.trim(),
      details: current.statement.toJson(),
      periodKey: periodKey,
    );
    await writer.runUndoGroup('دفع أستاذ القسم', () async {
      await writer.save(db.classTeacherPayments, row, key: {'id': row.id});
      await SmsEventService(db, writer).teacherPaid(
        event: 'class_teacher_payment',
        id: row.id,
        teacherId: teacherId,
        amount: amount,
        item: 'حصص الأقسام، وصل $receipt',
      );
    });
    return row;
  }

  Future<bool> deletePayment(String id) =>
      writer.softDelete(db.classTeacherPayments, key: {'id': id});
}

class _Bucket {
  _Bucket(this.month, this.kind, this.label, {this.model});

  final String month;
  final String kind;
  final String label;
  final TeacherPayModel? model;
  int sessions = 0;
  int minutes = 0;
  int amount = 0;
  final List<int> counts = [];

  ClassPayLine line() {
    final detail = switch (kind) {
      'absence' => 'غياب $sessions حصة',
      'late' => 'تأخر $minutes دقيقة',
      'unruled' => 'لا قاعدة أجر تنطبق',
      _ => [
        model?.label ?? '',
        if (model?.usesCount ?? false)
          'متوسط ${counts.isEmpty ? 0 : (counts.reduce((a, b) => a + b) / counts.length).round()} تلميذ',
      ].where((part) => part.isNotEmpty).join('، '),
    };
    return ClassPayLine(
      month: month,
      kind: kind,
      label: label,
      amount: amount,
      sessions: sessions,
      minutes: minutes,
      detail: detail,
    );
  }
}

class _MonthlyBucket {
  _MonthlyBucket(this.month, this.classId, this.rule, this.label);

  final String month;
  final String classId;
  final TeacherPayRuleRow rule;
  final String label;
  int minutes = 0;
}
