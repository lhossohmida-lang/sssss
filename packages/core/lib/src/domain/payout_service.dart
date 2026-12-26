import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart' show ValidationException;
import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_sql.dart';
import 'money.dart';
import 'pricing.dart';
import 'sms_event_service.dart';
import 'stable_id.dart';
import 'teacher_statement.dart';

/// نصيب الأستاذ من تلميذ واحد في دورة.
class PayoutLine {
  const PayoutLine({
    required this.studentId,
    required this.attended,
    required this.covered,
    required this.earned,
    required this.full,
    this.minutes = 0,
    this.date,
    this.start,
    this.end,
  });

  factory PayoutLine.fromJson(Map<String, Object?> json) => PayoutLine(
    studentId: json['student_id']! as String,
    attended: json['attended']! as int,
    covered: json['covered']! as int,
    earned: json['earned']! as int,
    full: json['full']! as int,
    minutes: json['minutes'] as int? ?? 0,
    date: json['date'] as String?,
    start: json['start'] as int?,
    end: json['end'] as int?,
  );

  /// سطر حصة في فوج «بالساعة» من [start] إلى [end]: [studentId] فيه `h:` ثم معرّف الحصة، فتعمل عليه
  /// حسابات الإفراج والتسليم كسطر تلميذ.
  factory PayoutLine.session({
    required String sessionId,
    required String date,
    required int start,
    required int end,
    required int hourlyRate,
  }) {
    final minutes = end - start;
    final amount = Money.roundToTen(hourlyRate * minutes / 60);
    return PayoutLine(
      studentId: '$sessionKeyPrefix$sessionId',
      attended: 1,
      covered: 1,
      earned: amount,
      full: amount,
      minutes: minutes,
      date: date,
      start: start,
      end: end,
    );
  }

  /// بادئة مفتاح سطر الحصة في فوج «بالساعة».
  static const String sessionKeyPrefix = 'h:';

  /// معرّف التلميذ، أو `h:` ومعرّف الحصة في سطر حصة من فوج «بالساعة».
  final String studentId;

  /// مدة الحصة بالدقائق في سطر حصة من فوج «بالساعة»؛ صفر في سطر تلميذ.
  final int minutes;

  /// تاريخ الحصة (`YYYY-MM-DD`) في سطر حصة من فوج «بالساعة».
  final String? date;

  /// بداية الحصة ونهايتها (دقائق اليوم) كما حُسبت مدتها: الفعليتان إن سُجّلتا، وإلا المبرمجتان. `null` في
  /// سطر تلميذ، وفي تفصيل حُفظ قبل أن يحمل الوقت.
  final int? start;
  final int? end;

  /// هل هو سطر حصة من فوج «بالساعة» (لا سطر تلميذ)؟
  bool get isSession => studentId.startsWith(sessionKeyPrefix);

  /// معرّف الحصة في سطر حصة، أو `null`.
  String? get sessionId =>
      isSession ? studentId.substring(sessionKeyPrefix.length) : null;

  /// موعد سطر الحصة: «حصة 2026-11-14 · 14:00–15:30» (بلا وقت في تفصيل قديم).
  String get sessionWhen => [
    'حصة ${date ?? ''}',
    if (start != null && end != null)
      '${DateKey.formatMinutes(start!)}–${DateKey.formatMinutes(end!)}',
  ].join(' · ');

  /// وصف سطر الحصة كاملاً: موعدها ([sessionWhen]) ومدتها «1 سا 30 د».
  String get sessionLabel => '$sessionWhen · ${durationLabel(minutes)}';

  /// مدة بالساعات والدقائق: «2 سا»، «1 سا 30 د»، «45 د».
  static String durationLabel(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m د';
    if (m == 0) return '$h سا';
    return '$h سا $m د';
  }

  /// عدد الحصص التي حضرها التلميذ في الدورة.
  final int attended;

  /// عدد الحصص التي غطّاها ما دفعه التلميذ (أو كل الحصص للمعفى).
  final int covered;

  /// المبلغ المستحق للأستاذ الآن: عن الحصص المحضورة والمدفوعة معاً.
  final int earned;

  /// المبلغ الكامل حسب الحضور لو سُدّدت الدورة كلها.
  final int full;

  /// النصيب المعلّق حتى يدفع التلميذ.
  int get pending => full - earned;

  Map<String, Object?> toJson() => {
    'student_id': studentId,
    'attended': attended,
    'covered': covered,
    'earned': earned,
    'full': full,
    if (minutes > 0) 'minutes': minutes,
    if (date != null) 'date': date,
    if (start != null) 'start': start,
    if (end != null) 'end': end,
  };

  /// نسخة بمبلغ مستحق آخر (لما بقي بعد ما سُلِّم من قبل).
  PayoutLine withEarned(int value) => PayoutLine(
    studentId: studentId,
    attended: attended,
    covered: covered,
    earned: value,
    full: full,
    minutes: minutes,
    date: date,
    start: start,
    end: end,
  );
}

/// حساب خلاص أستاذ عن (مجموعة + دورة).
class CyclePayout {
  const CyclePayout({
    required this.teacherId,
    required this.groupId,
    required this.cycleNumber,
    required this.ratePerStudent,
    required this.lines,
    this.payModel = GroupPayModel.perStudent,
    this.hourlyRate = 0,
  });

  final String teacherId;
  final String groupId;
  final int cycleNumber;

  /// نصيب الأستاذ من التلميذ الكامل في الدورة (في فوج «على كل تلميذ»).
  final int ratePerStudent;
  final List<PayoutLine> lines;

  /// نوع خلاص الفوج.
  final GroupPayModel payModel;

  /// أجر الساعة في فوج «بالساعة»، وصفر في غيره.
  final int hourlyRate;

  /// مجموع الدقائق المدفوعة في فوج «بالساعة».
  int get minutes => lines.fold(0, (sum, line) => sum + line.minutes);

  /// مجموع المستحق للأستاذ الآن.
  int get earned => lines.fold(0, (sum, line) => sum + line.earned);

  /// مجموع النصيب المعلّق حتى يدفع التلاميذ.
  int get pending => lines.fold(0, (sum, line) => sum + line.pending);
}

/// مال فوج في دورة: ما دفعه تلاميذه، وحق الأستاذ منه، وما يبقى للمدير.
class GroupMoney {
  const GroupMoney({
    required this.paid,
    required this.teacher,
    required this.teacherPending,
  });

  /// ما دفعه التلاميذ عن هذه الدورة (أشهرهم وأثمان حصص ضيوفها).
  final int paid;

  /// حق الأستاذ: عن الحصص التي حضرها التلاميذ ودُفعت (وتلميذ مجاني على المدرسة يأخذ عنه حقه كاملاً).
  final int teacher;

  /// حق الأستاذ المعلّق حتى يدفع التلاميذ ما عليهم.
  final int teacherPending;

  /// ما يبقى للمدير: ما دفعه التلاميذ ناقص حق الأستاذ.
  int get admin => paid - teacher;
}

/// قواعد خلاص الأستاذ (دوال صافية).
abstract final class PayoutRules {
  /// عدد الحصص التي يغطيها ما دُفع.
  ///
  /// [netPrice] سعر الدورة بعد التخفيض، و[settled] ما سُدّد منه (المدفوع
  /// زائد الأرصدة). المعفى أو من سعره صفر تُعتبر كل حصصه مغطاة.
  static int coveredSessions({
    required int netPrice,
    required int settled,
    required int sessionsPerCycle,
    required bool exempt,
  }) {
    if (exempt || netPrice <= 0) return sessionsPerCycle;
    if (settled <= 0) return 0;
    if (settled >= netPrice) return sessionsPerCycle;
    return (settled * sessionsPerCycle) ~/ netPrice;
  }

  /// نصيب الأستاذ من تلميذ:
  /// `rate × min(الحصص المحسوبة، الحصص المغطاة) ÷ حصص الدورة`. [attended] الحصص المحسوبة: ما حضره
  /// وما غاب عنه دون رخصة.
  static PayoutLine line({
    required String studentId,
    required int ratePerStudent,
    required int attended,
    required int covered,
    required int sessionsPerCycle,
  }) {
    if (sessionsPerCycle <= 0) {
      throw ArgumentError.value(sessionsPerCycle, 'sessionsPerCycle');
    }
    final present = attended.clamp(0, sessionsPerCycle);
    final paidFor = covered.clamp(0, sessionsPerCycle);
    final payable = present < paidFor ? present : paidFor;
    return PayoutLine(
      studentId: studentId,
      attended: present,
      covered: paidFor,
      earned: Money.roundToTen(ratePerStudent * payable / sessionsPerCycle),
      full: Money.roundToTen(ratePerStudent * present / sessionsPerCycle),
    );
  }
}

/// خلاص الأساتذة.
///
/// الأستاذ يأخذ نصيبه عن الحصص التي انعقدت للتلميذ (حضرها أو غاب عنها دون رخصة)
/// **ودُفعت قيمتها**: من دفع حقه وغاب يأخذ الأستاذ أجره عنه. الغياب برخصة لا يُحسب له
/// (يأخذ التلميذ رصيده في الدورة التالية). ما لم يُدفع بعد يبقى معلّقاً
/// ويُصرف في خلاص لاحق (`release`) عندما يدفع التلميذ.
///
/// - نصيب الأستاذ عن تلميذ هو مبلغ الفوج، إلا إن عُيِّن له مبلغ آخر عند انتسابه (`teacherAmount`):
///   فإن بقي كاملاً مع تخفيض أو إعفاء فالتخفيض على حساب المدرسة (الأستاذ يأخذ حقه من مالها)، وإن نقص
///   فالأستاذ يتحمل من التخفيض (والمدرسة تأخذ من حقه).
/// - ضيف الحصة (تلميذ لمرة واحدة أو تلميذ يحضر حصة فوج آخر) يأخذ الأستاذ عنه مبلغه المسجَّل لحصته إن
///   حضرها أو غاب عنها دون رخصة، بقدر ما دفعه من ثمنها.
/// حساب الأستاذ عن فوج (R12): ما يستحقه حتى الآن، وما دُفع له، والباقي.
class TeacherAccount {
  const TeacherAccount({
    required this.groupId,
    required this.teacherId,
    required this.earned,
    required this.paid,
    required this.earnedByCycle,
    required this.payments,
  });

  final String groupId;
  final String teacherId;

  /// ما يستحقه من كل دورات الفوج حتى الآن (حسب الحضور وما دفعه التلاميذ).
  final int earned;

  /// ما دُفع له عن الفوج: دفعات «دفع الأستاذ»، وخلاصات سُلِّمت من «خلاص الأساتذة».
  final int paid;

  /// الدورة ← ما يستحقه فيها.
  final Map<int, int> earnedByCycle;

  /// دفعاته عن الفوج، الأحدث أولاً.
  final List<TeacherPaymentRow> payments;

  /// الباقي له (لا يقل عن صفر).
  int get remaining => earned - paid > 0 ? earned - paid : 0;

  /// الرصيد: موجب له على المدرسة، وسالب عليه للمدرسة (دُفع له أكثر مما يستحق، أو تحمّل تلاميذ
  /// مجانيين فصار نصيبه سالباً).
  int get balance => earned - paid;
}

/// حساب الأستاذ عن فوج من أفواجه، باسم الفوج.
typedef TeacherGroupAccount = ({String label, TeacherAccount account});

class PayoutService {
  PayoutService(this.db, this.writer, this.dues);

  final AppDatabase db;
  final SyncWriter writer;
  final DuesService dues;

  static const String kindCycle = 'cycle';
  static const String kindRelease = 'release';

  /// بادئة «سلّمها» في خلاصة غطّتها دفعات «دفع الأستاذ» (`tp:` ثم معرّف آخر دفعة).
  static const String settledByPayments = 'tp:';

  static const String fieldAmount = 'amount';

  /// لمن يسلّم الخلاصات ولا يملك إضافة دفعة، حين يبقى من الخلاص جزء.
  static const String partlySettledNeedsAdd =
      'دُفع للأستاذ جزء من هذا الخلاص، وتسليم الباقي يحتاج صلاحية «إضافة» في خلاص الأساتذة';

  /// حساب الأستاذ عن الفوج [groupId] (R12): ما يستحقه من دوراته كلها حتى الآن، وما دُفع له، والباقي.
  Future<TeacherAccount> teacherAccount(String groupId) async {
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingle();
    final computed = await computeCycles(groupId, [
      for (var c = 1; c <= group.currentCycleNumber; c++) c,
    ]);
    final earnedByCycle = {
      for (final e in computed.entries) e.key: e.value.earned,
    };
    final payments =
        await (db.select(db.teacherPayments)
              ..where((p) => p.groupId.equals(groupId) & p.deletedAt.isNull())
              ..orderBy([
                (p) =>
                    OrderingTerm(expression: p.paidAt, mode: OrderingMode.desc),
              ]))
            .get();
    // خلاصات سلّمها «خلاص الأساتذة» نفسه (لا ما غطّته دفعات «دفع الأستاذ»، فهي محسوبة فيها).
    final handed = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount), 0) AS total FROM teacher_payouts '
          'WHERE group_id = ? AND deleted_at IS NULL AND paid_at IS NOT NULL '
          'AND (paid_by IS NULL OR paid_by NOT LIKE ?)',
          variables: [
            Variable<String>(groupId),
            const Variable<String>('$settledByPayments%'),
          ],
          readsFrom: {db.teacherPayouts},
        )
        .getSingle();
    return TeacherAccount(
      groupId: groupId,
      teacherId: group.teacherId,
      earned: earnedByCycle.values.fold(0, (a, b) => a + b),
      paid:
          payments.fold(0, (sum, p) => sum + p.amount) +
          handed.read<int>('total'),
      earnedByCycle: earnedByCycle,
      payments: payments,
    );
  }

  /// اسم المستخدم [userId] (من دفع، لوصل الأستاذ)، أو نص فارغ.
  Future<String> userName(String userId) async {
    final account = await (db.select(
      db.userAccounts,
    )..where((a) => a.id.equals(userId))).getSingleOrNull();
    if (account == null) return '';
    return account.displayName.isNotEmpty ? account.displayName : account.email;
  }

  /// حسابات الأستاذ [teacherId] في كل أفواجه القائمة: ما يستحقه وما دُفع له والرصيد لكل فوج.
  Future<List<TeacherGroupAccount>> teacherAccounts(String teacherId) async {
    final rows = await db
        .customSelect(
          'SELECT g.id, g.number, ${GroupSql.subjectLabel} AS subject '
          'FROM groups g LEFT JOIN subjects sub ON sub.id = g.subject_id '
          'WHERE g.teacher_id = ? AND g.deleted_at IS NULL '
          'ORDER BY subject, g.number',
          variables: [Variable<String>(teacherId)],
          readsFrom: {db.groups, db.subjects},
        )
        .get();
    return [
      for (final row in rows)
        (
          label:
              '${row.read<String?>("subject") ?? ""} · الفوج ${row.read<int>("number")}',
          account: await teacherAccount(row.read<String>('id')),
        ),
    ];
  }

  /// رقم وصل دفع الأستاذ التالي لهذا الجهاز: `[prefix]-T00001`.
  Future<String> nextTeacherReceipt(String prefix) async {
    final row = await db
        .customSelect(
          'SELECT MAX(CAST(substr(receipt_number, ?) AS INTEGER)) AS last '
          'FROM (SELECT receipt_number FROM teacher_payments UNION ALL '
          'SELECT receipt_number FROM deleted_records) '
          'WHERE receipt_number LIKE ?',
          variables: [
            Variable<int>(prefix.length + 3),
            Variable<String>('$prefix-T%'),
          ],
          readsFrom: {db.teacherPayments, db.deletedRecords},
        )
        .getSingle();
    final next = (row.read<int?>('last') ?? 0) + 1;
    return '$prefix-T${next.toString().padLeft(5, '0')}';
  }

  /// يدفع للأستاذ [amount] عن الفوج [groupId] بوصل (R12): دفعة كاملة أو جزء، والباقي يبقى مستحقاً
  /// له. ثم تُعلَّم خلاصاته التي غطّتها دفعاته مسلَّمة. يرمي [ValidationException] لمبلغ غير موجب
  /// أو أكبر من الباقي.
  Future<TeacherPaymentRow> payTeacher({
    required String groupId,
    required int amount,
    required String receiptPrefix,
    String note = '',
  }) {
    return db.transaction(() async {
      final account = await teacherAccount(groupId);
      if (amount <= 0) {
        throw ValidationException.field(fieldAmount, 'أدخل مبلغاً أكبر من صفر');
      }
      if (amount > account.remaining) {
        throw ValidationException.field(
          fieldAmount,
          'المبلغ يزيد عن الباقي للأستاذ (${Money.format(account.remaining)})',
        );
      }
      final stamp = writer.now();
      final row = TeacherPaymentRow(
        id: writer.newId(),
        createdAt: stamp,
        updatedAt: stamp,
        teacherId: account.teacherId,
        groupId: groupId,
        amount: amount,
        receiptNumber: await nextTeacherReceipt(receiptPrefix),
        dueBefore: account.remaining,
        paidAt: stamp,
        paidBy: writer.actor().userId,
        note: note.trim(),
        details: (await _statement(account, amount)).toJson(),
      );
      await writer.save(
        db.teacherPayments,
        row,
        key: {'id': row.id},
        action: 'pay_teacher',
      );
      await allocateTeacherPayments(groupId);
      await SmsEventService(db, writer).groupTeacherPaid(
        event: 'teacher_payment',
        id: row.id,
        teacherId: row.teacherId,
        groupId: groupId,
        amount: amount,
        receipt: row.receiptNumber,
      );
      return row;
    });
  }

  /// بعد حذف دفعة أو تعديل حضور (R26/R27): يعيد حساب خلاصات الفوج التي لم تُسلَّم بعد. المسلَّمة
  /// ودفعات الأستاذ لا تتغيّر، ويظهر الفرق في رصيده («له» أو «عليه»).
  Future<void> syncOpenPayouts(String groupId) {
    return db.transaction(() async {
      final all =
          await (db.select(db.teacherPayouts)
                ..where((p) => p.groupId.equals(groupId) & p.deletedAt.isNull())
                ..orderBy([(p) => OrderingTerm(expression: p.createdAt)]))
              .get();
      final open = <int, List<TeacherPayoutRow>>{};
      for (final payout in all) {
        if (payout.paidAt == null) {
          open.putIfAbsent(payout.cycleNumber, () => []).add(payout);
        }
      }
      if (open.isEmpty) return;
      final computed = await computeCycles(groupId, open.keys);
      for (final entry in open.entries) {
        final settled = <String, int>{};
        for (final payout in all) {
          if (payout.cycleNumber != entry.key || payout.paidAt == null) {
            continue;
          }
          for (final line in linesOf(payout)) {
            settled[line.studentId] =
                (settled[line.studentId] ?? 0) + line.earned;
          }
        }
        final lines = _unsettled(computed[entry.key]!, settled);
        final target = entry.value.firstWhere(
          (p) => p.kind == kindCycle,
          orElse: () => entry.value.first,
        );
        for (final other in entry.value) {
          if (other.id != target.id) {
            await writer.softDelete(db.teacherPayouts, key: {'id': other.id});
          }
        }
        final amount = lines.fold(0, (sum, line) => sum + line.earned);
        final details = jsonEncode([for (final line in lines) line.toJson()]);
        if (lines.isEmpty && target.kind != kindCycle) {
          await writer.softDelete(db.teacherPayouts, key: {'id': target.id});
        } else if (amount != target.amount || details != target.details) {
          await writer.save(
            db.teacherPayouts,
            target.copyWith(amount: amount, details: details),
            key: {'id': target.id},
          );
        }
      }
      await allocateTeacherPayments(groupId);
    });
  }

  /// يحذف دفعة أستاذ نهائياً (R27): يعود مبلغها مستحقاً له، وخلاصاته التي كانت تغطيها تعود غير
  /// مسلَّمة. رقم وصلها لا يُعاد استعماله. يعيد `false` إن لم توجد.
  Future<bool> deleteTeacherPayment(String paymentId) {
    return writer.runUndoGroup(
      'حذف دفعة أستاذ',
      () => db.transaction(() async {
        final payment = await (db.select(
          db.teacherPayments,
        )..where((p) => p.id.equals(paymentId))).getSingleOrNull();
        if (payment == null) return false;
        await writer.purge(db.teacherPayments, key: {'id': paymentId});
        // تُفكّ كل الخلاصات التي غطّتها الدفعات ثم تُوزَّع الباقية من جديد.
        final settled =
            await (db.select(db.teacherPayouts)..where(
                  (p) =>
                      p.groupId.equals(payment.groupId) &
                      p.deletedAt.isNull() &
                      p.paidBy.like('$settledByPayments%'),
                ))
                .get();
        for (final payout in settled) {
          await writer.save(
            db.teacherPayouts,
            payout.copyWith(
              paidAt: const Value(null),
              paidBy: const Value(null),
            ),
            key: {'id': payout.id},
          );
        }
        await allocateTeacherPayments(payment.groupId);
        return true;
      }),
    );
  }

  /// تفصيل دفعة [amount] للأستاذ (R22): الدورات التي تقع فيها بعد ما دُفع له من قبل، من الأقدم.
  Future<TeacherStatement> _statement(
    TeacherAccount account,
    int amount,
  ) async {
    final cycles = <int>[];
    var teacher = 0;
    var before = 0;
    for (final cycle in account.earnedByCycle.keys.toList()..sort()) {
      final earned = account.earnedByCycle[cycle]!;
      if (earned <= 0) continue;
      if (before + earned > account.paid && before < account.paid + amount) {
        cycles.add(cycle);
        teacher += earned;
      }
      before += earned;
    }
    if (cycles.isEmpty) {
      return const TeacherStatement(cycles: [], students: [], teacher: 0);
    }
    // حق الأستاذ عن كل تلميذ في هذه الأشهر (لا ما دفعه التلميذ: الوصل للأستاذ).
    final payouts = await computeCycles(account.groupId, cycles);
    final shares = <String, int>{};
    // فوج «بالساعة»: سطر لكل حصة بتاريخها ومدتها بدل التلاميذ.
    final sessions = <({String name, int amount})>[];
    for (final payout in payouts.values) {
      for (final line in payout.lines) {
        if (line.earned <= 0) continue;
        if (line.isSession) {
          sessions.add((name: line.sessionLabel, amount: line.earned));
          continue;
        }
        shares[line.studentId] = (shares[line.studentId] ?? 0) + line.earned;
      }
    }
    final names = shares.isEmpty
        ? const <StudentRow>[]
        : await (db.select(db.students)
                ..where((s) => s.id.isIn(shares.keys))
                ..orderBy([
                  (s) => OrderingTerm(expression: s.lastName),
                  (s) => OrderingTerm(expression: s.firstName),
                ]))
              .get();
    return TeacherStatement(
      cycles: cycles,
      students: [
        ...sessions,
        for (final student in names)
          (
            name: '${student.firstName} ${student.lastName}',
            amount: shares[student.id]!,
          ),
      ],
      teacher: teacher,
    );
  }

  /// يعلّم خلاصات الفوج غير المسلَّمة (الأقدم أولاً) مسلَّمةً بقدر ما تغطيه دفعات «دفع الأستاذ» التي
  /// لم تُنسب بعد إلى خلاصة، فيتفق «خلاص الأساتذة» وتطبيق الأستاذ والرئيسية مع ما دُفع فعلاً.
  Future<void> allocateTeacherPayments(String groupId) {
    return db.transaction(() async {
      final totals = await db
          .customSelect(
            'SELECT (SELECT COALESCE(SUM(amount), 0) FROM teacher_payments '
            'WHERE group_id = ? AND deleted_at IS NULL) AS paid, '
            '(SELECT COALESCE(SUM(amount), 0) FROM teacher_payouts '
            'WHERE group_id = ? AND deleted_at IS NULL AND paid_at IS NOT NULL '
            'AND paid_by LIKE ?) AS allocated, '
            '(SELECT id FROM teacher_payments WHERE group_id = ? '
            'AND deleted_at IS NULL ORDER BY paid_at DESC LIMIT 1) AS last',
            variables: [
              Variable<String>(groupId),
              Variable<String>(groupId),
              const Variable<String>('$settledByPayments%'),
              Variable<String>(groupId),
            ],
            readsFrom: {db.teacherPayments, db.teacherPayouts},
          )
          .getSingle();
      final last = totals.read<String?>('last');
      var credit = totals.read<int>('paid') - totals.read<int>('allocated');
      if (last == null || credit <= 0) return;
      final open =
          await (db.select(db.teacherPayouts)
                ..where(
                  (p) =>
                      p.groupId.equals(groupId) &
                      p.deletedAt.isNull() &
                      p.paidAt.isNull(),
                )
                ..orderBy([
                  (p) => OrderingTerm(expression: p.cycleNumber),
                  (p) => OrderingTerm(expression: p.createdAt),
                ]))
              .get();
      for (final payout in open) {
        if (payout.amount > credit) break;
        await writer.save(
          db.teacherPayouts,
          payout.copyWith(
            paidAt: Value(writer.now()),
            paidBy: Value('$settledByPayments$last'),
          ),
          key: {'id': payout.id},
          action: 'pay_teacher',
        );
        credit -= payout.amount;
      }
    });
  }

  /// يحسب خلاص الدورة حسب الحضور والمدفوعات الحالية، دون أن يحفظ شيئاً.
  Future<CyclePayout> compute(String groupId, int cycleNumber) async =>
      (await computeCycles(groupId, [cycleNumber]))[cycleNumber]!;

  /// يحسب خلاص عدة دورات من مجموعة واحدة باستعلامات مجمّعة (الحضور لكل الدورات
  /// في استعلام واحد، والمستحقات في استعلام واحد)، فلا يتضاعف عدد الاستعلامات
  /// بعدد الدورات (ملخص الخلاصات يمرّ على كل دورة منتهية).
  Future<Map<int, CyclePayout>> computeCycles(
    String groupId,
    Iterable<int> cycleNumbers,
  ) async {
    final wanted = cycleNumbers.toSet();
    if (wanted.isEmpty) return const {};
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingle();
    final teacher = await (db.select(
      db.teachers,
    )..where((t) => t.id.equals(group.teacherId))).getSingle();
    final rate = group.ratePerStudent ?? teacher.ratePerStudent;
    if (GroupPayModel.of(group.payModel) == GroupPayModel.perHour) {
      return _hourlyCycles(group, wanted, rate);
    }
    final amounts = await _teacherAmounts(groupId);
    final guests = await _guestLines(groupId, wanted);

    final attendedRows = await db
        .customSelect(
          'SELECT a.student_id, s.cycle_number, COUNT(*) AS attended '
          'FROM attendance a JOIN sessions s ON s.id = a.session_id '
          'WHERE s.group_id = ? '
          "AND s.deleted_at IS NULL AND s.status <> 'cancelled' "
          // الحاضر والغائب دون رخصة يُحسبان للأستاذ متى دُفعت الحصة؛ الغائب برخصة لا يُحسب
          // (يأخذ التلميذ رصيده في الدورة التالية).
          "AND a.deleted_at IS NULL AND a.status IN ('present', 'absent') "
          'GROUP BY a.student_id, s.cycle_number',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.attendance, db.sessions},
        )
        .get();
    // الحضور حسب الدورة ثم التلميذ.
    final attended = <int, Map<String, int>>{};
    for (final row in attendedRows) {
      final cycle = row.read<int>('cycle_number');
      if (!wanted.contains(cycle)) continue;
      attended.putIfAbsent(cycle, () => {})[row.read<String>('student_id')] =
          row.read<int>('attended');
    }

    // دورة واحدة: مستحقاتها وحدها؛ عدة دورات: كل دورات المجموعة مرة واحدة.
    final dueRows = await dues.cycleDues(
      groupId: groupId,
      cycleNumber: wanted.length == 1 ? wanted.single : null,
    );
    final duesByCycle = <int, Map<String, CycleDue>>{};
    for (final due in dueRows) {
      if (!wanted.contains(due.cycleNumber)) continue;
      duesByCycle.putIfAbsent(due.cycleNumber, () => {})[due.studentId] = due;
    }

    final result = <int, CyclePayout>{};
    for (final cycle in wanted) {
      final cycleAttended = attended[cycle] ?? const <String, int>{};
      final cycleDues = duesByCycle[cycle] ?? const <String, CycleDue>{};
      final guestLines = guests[cycle] ?? const <String, PayoutLine>{};
      // الضيوف لهم خطوطهم الخاصة؛ حضورهم لا يُحسب بنسبة حصص الدورة.
      final studentIds = {
        ...cycleAttended.keys,
        ...cycleDues.keys,
      }.where((id) => !guestLines.containsKey(id)).toList()..sort();
      final lines = <PayoutLine>[];
      for (final studentId in studentIds) {
        final due = cycleDues[studentId];
        lines.add(
          PayoutRules.line(
            studentId: studentId,
            ratePerStudent: amounts[studentId] ?? rate,
            attended: cycleAttended[studentId] ?? 0,
            covered: due == null ? 0 : _covered(due, group.sessionsPerCycle),
            sessionsPerCycle: group.sessionsPerCycle,
          ),
        );
      }
      final guestIds = guestLines.keys.toList()..sort();
      for (final id in guestIds) {
        lines.add(guestLines[id]!);
      }
      result[cycle] = CyclePayout(
        teacherId: group.teacherId,
        groupId: groupId,
        cycleNumber: cycle,
        ratePerStudent: rate,
        lines: lines,
      );
    }
    return result;
  }

  /// خلاص فوج «بالساعة»: سطر لكل حصة منعقدة في الدورة، بأجر الساعة × مدتها، دون انتظار ما يدفعه
  /// التلاميذ (أجر الأستاذ على المدرسة). مدتها بوقتها الفعلي إن سُجّل، وإلا كما بُرمجت. الحصة المنعقدة: غير
  /// ملغاة، وأُغلقت أو سُجّل فيها حضور أو وقتها الفعلي.
  Future<Map<int, CyclePayout>> _hourlyCycles(
    GroupRow group,
    Set<int> wanted,
    int ratePerStudent,
  ) async {
    final hourly = group.hourlyRate ?? 0;
    final rows = await db
        .customSelect(
          'SELECT se.id, se.cycle_number, se.date, se.start_minutes, '
          'se.end_minutes, se.actual_start_minutes, se.actual_end_minutes '
          'FROM sessions se '
          'WHERE se.group_id = ? AND se.deleted_at IS NULL '
          "AND se.status <> 'cancelled' AND (se.closed_at IS NOT NULL OR "
          '(se.actual_start_minutes IS NOT NULL '
          'AND se.actual_end_minutes IS NOT NULL) OR '
          'EXISTS (SELECT 1 FROM attendance a WHERE a.session_id = se.id '
          'AND a.deleted_at IS NULL)) '
          'ORDER BY se.date, se.start_minutes, se.id',
          variables: [Variable<String>(group.id)],
          readsFrom: {db.sessions, db.attendance},
        )
        .get();
    final lines = <int, List<PayoutLine>>{};
    for (final row in rows) {
      final cycle = row.read<int>('cycle_number');
      if (!wanted.contains(cycle)) continue;
      final actualStart = row.read<int?>('actual_start_minutes');
      final actualEnd = row.read<int?>('actual_end_minutes');
      final recorded = actualStart != null && actualEnd != null;
      final start = recorded ? actualStart : row.read<int>('start_minutes');
      final end = recorded ? actualEnd : row.read<int>('end_minutes');
      if (end <= start) continue;
      lines
          .putIfAbsent(cycle, () => [])
          .add(
            PayoutLine.session(
              sessionId: row.read<String>('id'),
              date: row.read<String>('date'),
              start: start,
              end: end,
              hourlyRate: hourly,
            ),
          );
    }
    return {
      for (final cycle in wanted)
        cycle: CyclePayout(
          teacherId: group.teacherId,
          groupId: group.id,
          cycleNumber: cycle,
          ratePerStudent: ratePerStudent,
          lines: lines[cycle] ?? const [],
          payModel: GroupPayModel.perHour,
          hourlyRate: hourly,
        ),
    };
  }

  /// ما دفعه تلاميذ [groupId] في دورة [cycleNumber]، وحق أستاذه، وما يبقى للمدير.
  Future<GroupMoney> groupMoney(String groupId, int cycleNumber) async {
    final paid = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount), 0) AS total FROM payments '
          'WHERE group_id = ? AND cycle_number = ? AND deleted_at IS NULL '
          "AND type IN ('month', 'session')",
          variables: [Variable<String>(groupId), Variable<int>(cycleNumber)],
          readsFrom: {db.payments},
        )
        .getSingle();
    final payout = await compute(groupId, cycleNumber);
    return GroupMoney(
      paid: paid.read<int>('total'),
      teacher: payout.earned,
      teacherPending: payout.pending,
    );
  }

  /// ينشئ خلاص اكتمال الدورة ويحفظ التفصيل لكل تلميذ. آمن عند التكرار:
  /// إن وُجد خلاص الدورة يُعاد كما هو.
  Future<TeacherPayoutRow> createCyclePayout(String groupId, int cycleNumber) {
    return db.transaction(() async {
      final existing =
          await (db.select(db.teacherPayouts)..where(
                (p) =>
                    p.groupId.equals(groupId) &
                    p.cycleNumber.equals(cycleNumber) &
                    p.kind.equals(kindCycle) &
                    p.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (existing != null) return existing;
      final payout = await compute(groupId, cycleNumber);
      final row = await _insert(payout, kindCycle, payout.lines);
      // دفعات «دفع الأستاذ» السابقة تغطي الخلاصة الجديدة إن كفت.
      await allocateTeacherPayments(groupId);
      return (db.select(
        db.teacherPayouts,
      )..where((p) => p.id.equals(row.id))).getSingle();
    });
  }

  /// يصرف ما أُفرج عنه من النصيب المعلّق في الدورات المنتهية بعد أن دفع
  /// التلاميذ. يعيد الخلاصات الجديدة (واحد لكل دورة فيها إفراج).
  Future<List<TeacherPayoutRow>> releasePending(String groupId) {
    return db.transaction(() async {
      final cyclePayouts =
          await (db.select(db.teacherPayouts)
                ..where(
                  (p) =>
                      p.groupId.equals(groupId) &
                      p.kind.equals(kindCycle) &
                      p.deletedAt.isNull(),
                )
                ..orderBy([(p) => OrderingTerm(expression: p.cycleNumber)]))
              .get();
      final created = <TeacherPayoutRow>[];
      // كل دورات المجموعة المنتهية تُحسب معاً باستعلامات مجمّعة.
      final computed = await computeCycles(groupId, [
        for (final p in cyclePayouts) p.cycleNumber,
      ]);
      for (final cyclePayout in cyclePayouts) {
        final cycle = cyclePayout.cycleNumber;
        final alreadyPaid = await _paidOutPerStudent(groupId, cycle);
        final current = computed[cycle]!;
        final released = _unsettled(current, alreadyPaid);
        if (released.isNotEmpty) {
          created.add(await _insert(current, kindRelease, released));
        }
      }
      if (created.isNotEmpty) await allocateTeacherPayments(groupId);
      return created;
    });
  }

  /// ما غطّته دفعات «دفع الأستاذ» من كل خلاصة لم تُسلَّم بعد: معرّفها ← المبلغ. تُنسب الدفعات كما في
  /// [allocateTeacherPayments] (الأقدم أولاً)، فدفعة لم تكفِ خلاصة كاملة تُحسب منها ولا يُدفع مرتين.
  static Future<Map<String, int>> partlySettled(
    AppDatabase db, {
    String? groupId,
    String? teacherId,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT p.id, p.group_id, p.teacher_id, p.amount, c.credit FROM teacher_payouts p '
          'JOIN (SELECT tp.group_id, SUM(tp.amount) - COALESCE(('
          'SELECT SUM(a.amount) FROM teacher_payouts a '
          'WHERE a.group_id = tp.group_id AND a.deleted_at IS NULL '
          'AND a.paid_at IS NOT NULL AND a.paid_by LIKE ?), 0) AS credit '
          'FROM teacher_payments tp WHERE tp.deleted_at IS NULL '
          '${groupId == null ? '' : 'AND tp.group_id = ? '}'
          'GROUP BY tp.group_id) c ON c.group_id = p.group_id '
          'WHERE p.deleted_at IS NULL AND p.paid_at IS NULL AND c.credit > 0 '
          'ORDER BY p.group_id, p.cycle_number, p.created_at',
          variables: [
            const Variable<String>('$settledByPayments%'),
            if (groupId != null) Variable<String>(groupId),
          ],
          readsFrom: {db.teacherPayouts, db.teacherPayments},
        )
        .get();
    final settled = <String, int>{};
    String? group;
    var credit = 0;
    for (final row in rows) {
      if (row.read<String>('group_id') != group) {
        group = row.read<String>('group_id');
        credit = row.read<int>('credit');
      }
      if (credit <= 0) continue;
      final amount = row.read<int>('amount');
      final part = amount > credit ? credit : amount;
      credit -= part;
      if (teacherId == null || row.read<String>('teacher_id') == teacherId) {
        settled[row.read<String>('id')] = part;
      }
    }
    return settled;
  }

  /// أسطر ما بقي للأستاذ من [payout] بعد ما في خلاصاته السابقة ([settled]: مفتاح السطر ← مبلغه).
  ///
  /// في فوج «بالساعة» يُحسب الصافي: حصة قصُر وقتها بعد تسليمها تُنقص ما زادته غيرها (سطر سالب)، ولا خلاص إن لم
  /// يبقَ له شيء. وفي غيره ما نقص من نصيب تلميذ يبقى في رصيد الأستاذ (R26).
  static List<PayoutLine> _unsettled(
    CyclePayout payout,
    Map<String, int> settled,
  ) {
    final hourly = payout.payModel == GroupPayModel.perHour;
    final lines = <PayoutLine>[];
    for (final line in payout.lines) {
      final delta = line.earned - (settled[line.studentId] ?? 0);
      if (delta > 0 || (hourly && delta < 0)) lines.add(line.withEarned(delta));
    }
    return lines.fold(0, (sum, line) => sum + line.earned) > 0
        ? lines
        : const [];
  }

  /// يسجّل تسليم المال للأستاذ. يعيد `false` إن كان مسلَّماً من قبل.
  ///
  /// خلاصة دُفع جزء منها بزر «دفع الأستاذ» يُدفع باقيها وحده دفعةً بوصل من [receiptPrefix]، فتغطيها دفعاته.
  /// الدفعة صف جديد يطلب له الخادم صلاحية «إضافة» في خلاص الأساتذة: من لا يملكها يُمرَّر له `null`
  /// فتُرفض برسالة. و[confirmed] المبلغ الذي أكّده المستخدم: إن تغيّر الباقي منذ عُرض عليه لا يُسلَّم شيء.
  Future<bool> markPaid(
    String payoutId, {
    required String paidBy,
    String? receiptPrefix,
    int? confirmed,
  }) {
    return db.transaction(() async {
      final payout = await (db.select(
        db.teacherPayouts,
      )..where((p) => p.id.equals(payoutId))).getSingle();
      if (payout.paidAt != null) return false;
      final settled = (await partlySettled(
        db,
        groupId: payout.groupId,
      ))[payout.id];
      final due = payout.amount - (settled ?? 0);
      if (confirmed != null && confirmed != due) {
        throw ValidationException.field(
          fieldAmount,
          'تغيّر الباقي للأستاذ عن هذا الخلاص وصار ${Money.format(due)}. راجعه ثم سلّمه',
        );
      }
      if (settled != null) {
        if (due <= 0) {
          await allocateTeacherPayments(payout.groupId);
          return true;
        }
        if (receiptPrefix == null) {
          throw ValidationException.field(fieldAmount, partlySettledNeedsAdd);
        }
        await payTeacher(
          groupId: payout.groupId,
          amount: due,
          receiptPrefix: receiptPrefix,
        );
        return true;
      }
      await writer.save(
        db.teacherPayouts,
        payout.copyWith(paidAt: Value(writer.now()), paidBy: Value(paidBy)),
        key: {'id': payout.id},
        action: 'pay_teacher',
      );
      await SmsEventService(db, writer).groupTeacherPaid(
        event: 'teacher_payout',
        id: payout.id,
        teacherId: payout.teacherId,
        groupId: payout.groupId,
        amount: payout.amount,
      );
      return true;
    });
  }

  /// تفصيل خلاص محفوظ.
  static List<PayoutLine> linesOf(TeacherPayoutRow payout) => [
    for (final item in jsonDecode(payout.details) as List<Object?>)
      PayoutLine.fromJson((item! as Map).cast<String, Object?>()),
  ];

  /// ما يأخذه الأستاذ عن تلاميذ عُيِّن لهم مبلغ غير مبلغ الفوج: معرّف التلميذ ← المبلغ.
  Future<Map<String, int>> _teacherAmounts(String groupId) async {
    final rows = await db
        .customSelect(
          'SELECT student_id, teacher_amount FROM group_students '
          'WHERE group_id = ? AND teacher_amount IS NOT NULL '
          'AND deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groupStudents},
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('student_id'): row.read<int>('teacher_amount'),
    };
  }

  /// خطوط ضيوف حصص الفوج لكل دورة: ما يأخذه الأستاذ عن كل ضيف حضر ودفع، مجموعاً لكل تلميذ.
  Future<Map<int, Map<String, PayoutLine>>> _guestLines(
    String groupId,
    Set<int> cycles,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT g.student_id, g.price, g.teacher_amount, se.cycle_number, '
          // الضيف الحاضر أو الغائب دون رخصة يُحسب للأستاذ بقدر ما دفعه؛ الغائب برخصة لا يُحسب.
          '(SELECT COUNT(*) FROM attendance a WHERE a.session_id = se.id '
          "AND a.student_id = g.student_id AND a.status IN ('present', 'absent') "
          'AND a.deleted_at IS NULL) AS present, '
          '(SELECT COALESCE(SUM(p.amount), 0) FROM payments p '
          "WHERE p.student_id = g.student_id AND p.type = 'session' "
          'AND p.period_key = se.id AND p.deleted_at IS NULL) AS paid '
          'FROM session_guests g JOIN sessions se ON se.id = g.session_id '
          'WHERE se.group_id = ? AND g.deleted_at IS NULL '
          'AND se.deleted_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {
            db.sessionGuests,
            db.sessions,
            db.attendance,
            db.payments,
          },
        )
        .get();
    final result = <int, Map<String, PayoutLine>>{};
    for (final row in rows) {
      final cycle = row.read<int>('cycle_number');
      if (!cycles.contains(cycle)) continue;
      final studentId = row.read<String>('student_id');
      final present = row.read<int>('present') > 0;
      final price = row.read<int>('price');
      final teacherAmount = row.read<int>('teacher_amount');
      final paid = row.read<int>('paid');
      final earned = !present
          ? 0
          : price <= 0
          ? teacherAmount
          : Money.roundToTen(
              teacherAmount * (paid > price ? price : paid) / price,
            );
      final line = PayoutLine(
        studentId: studentId,
        attended: present ? 1 : 0,
        covered: price <= 0 || paid >= price ? 1 : 0,
        earned: earned,
        full: present ? teacherAmount : 0,
      );
      final byStudent = result.putIfAbsent(cycle, () => {});
      final existing = byStudent[studentId];
      byStudent[studentId] = existing == null
          ? line
          : PayoutLine(
              studentId: studentId,
              attended: existing.attended + line.attended,
              covered: existing.covered + line.covered,
              earned: existing.earned + line.earned,
              full: existing.full + line.full,
            );
    }
    return result;
  }

  static int _covered(CycleDue due, int sessionsPerCycle) =>
      due.coveredSessions(sessionsPerCycle);

  Future<Map<String, int>> _paidOutPerStudent(String groupId, int cycle) async {
    final payouts =
        await (db.select(db.teacherPayouts)..where(
              (p) =>
                  p.groupId.equals(groupId) &
                  p.cycleNumber.equals(cycle) &
                  p.deletedAt.isNull(),
            ))
            .get();
    final totals = <String, int>{};
    for (final payout in payouts) {
      for (final line in linesOf(payout)) {
        totals[line.studentId] = (totals[line.studentId] ?? 0) + line.earned;
      }
    }
    return totals;
  }

  Future<TeacherPayoutRow> _insert(
    CyclePayout payout,
    String kind,
    List<PayoutLine> lines,
  ) async {
    final stamp = writer.now();
    final row = TeacherPayoutRow(
      id: kind == kindCycle
          ? StableId.cyclePayout(payout.groupId, payout.cycleNumber)
          : writer.newId(),
      createdAt: stamp,
      updatedAt: stamp,
      teacherId: payout.teacherId,
      groupId: payout.groupId,
      cycleNumber: payout.cycleNumber,
      kind: kind,
      amount: lines.fold(0, (sum, line) => sum + line.earned),
      details: jsonEncode([for (final line in lines) line.toJson()]),
    );
    await writer.save(db.teacherPayouts, row, key: {'id': row.id});
    return row;
  }
}
