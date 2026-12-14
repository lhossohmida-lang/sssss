import '../app/sheet_reader.dart';
import '../data/local/app_database.dart';
import 'catalog_service.dart';
import 'date_key.dart';
import 'enums.dart';
import 'group_setup_service.dart';
import 'past_sessions_service.dart';
import 'payment_service.dart';
import 'pricing.dart';
import 'school_settings.dart';

/// ما تم عند إدخال ورقة حضور فوج من صورتها.
class SheetImportResult {
  const SheetImportResult({
    required this.added,
    required this.failed,
    required this.payments,
    required this.sessions,
    required this.skippedDates,
    this.sessionsError,
  });

  /// من أُضيف من التلاميذ (بنتيجة إضافته).
  final List<GroupSetupResult> added;

  /// اسم من تعذّرت إضافته ← السبب (هاتف غير صالح...). الباقون أُضيفوا.
  final Map<String, String> failed;

  /// كل الدفعات المسجَّلة (الحصص المدفوعة وحقوق التسجيل)، لطباعة وصولها.
  final List<PaymentRow> payments;

  /// عدد الحصص الماضية التي سُجِّلت بحضورها.
  final int sessions;

  /// تواريخ لم تُسجَّل حصصها وسبب ذلك (اليوم أو بعده، أو تتجاوز ما تتسع له الدورة).
  final Map<String, String> skippedDates;

  /// سبب تعذّر تسجيل الحصص الماضية كلها (التلاميذ أُضيفوا مع ذلك).
  final String? sessionsError;
}

/// يُدخل ورقة حضور فوج ورقية (بعد قراءتها من صورتها ومراجعتها) في فوج فارغ:
///
/// 1. كل تلميذ يُسجَّل في الفوج ([GroupSetupService.addStudent]) بهاتف وليّه، ومع النقل إن كان له، ومن أول حصة
///    له خانة فيها (ما قبلها لم يكن منتسباً)، وتُسدَّد له الحصص المظللة بالأزرق من أول حصة له.
/// 2. من دفع حقوق التسجيل (خانته خضراء) تُسدَّد له بوصل.
/// 3. أعمدة التواريخ الماضية التي فيها حضور أو غياب تُسجَّل حصصاً منعقدة بحضورها ([PastSessionsService.record]).
///
/// لا يُكتب شيء إن لم يكن الفوج فارغاً. تلميذ تعذّرت إضافته لا يوقف الباقين.
class SheetImportService {
  SheetImportService({
    required this.groupSetup,
    required this.payments,
    required this.pastSessions,
  });

  final GroupSetupService groupSetup;
  final PaymentService payments;
  final PastSessionsService pastSessions;

  /// أخطاء بيانات المراجعة قبل أي كتابة (رقم السطر من صفر ← السبب)؛ فارغة إن كانت سليمة.
  static Map<int, String> check(SheetReading reading) {
    final errors = <int, String>{};
    for (var i = 0; i < reading.students.length; i++) {
      final s = reading.students[i];
      if (s.firstName.trim().isEmpty || s.lastName.trim().isEmpty) {
        errors[i] = 'أدخل الاسم واللقب';
      } else if (s.phone.isNotEmpty &&
          !RegExp(r'^0[567]\d{8}$').hasMatch(s.phone)) {
        // دون هاتف يُضاف التلميذ بلا وليّ ولا حساب (يدخل ببطاقته).
        errors[i] = 'رقم هاتف الوليّ 10 أرقام يبدأ بـ05 أو 06 أو 07';
      } else if (s.transport &&
          (s.transportPrice <= 0 || s.transportPrice % 10 != 0)) {
        errors[i] = 'أدخل سعر النقل الشهري (مضاعف 10)';
      }
    }
    return errors;
  }

  Future<SheetImportResult> apply(
    String groupId,
    SheetReading reading, {
    required SchoolSettings settings,
    required DateTime now,
    bool canPay = true,
  }) async {
    if (reading.students.isEmpty) {
      throw ValidationException.field('students', 'لا تلاميذ في الورقة');
    }
    final errors = check(reading);
    if (errors.isNotEmpty) {
      final first = errors.keys.first;
      throw ValidationException.field(
        'students',
        '${reading.students[first].name}: ${errors[first]}',
      );
    }
    if ((await groupSetup.students(groupId)).isNotEmpty) {
      throw ValidationException.field(
        'group',
        'الفوج ليس فارغاً: الإدخال من الورقة لفوج بلا تلاميذ فقط',
      );
    }
    final group = await groupSetup.groupOf(groupId);
    final size = group.sessionsPerCycle;

    final added = <GroupSetupResult>[];
    final failed = <String, String>{};
    final paid = <PaymentRow>[];
    // معرّف كل تلميذ أُضيف ← خاناته.
    final marksOf = <String, List<SheetMark>>{};
    for (final s in reading.students) {
      final first = s.firstMarked;
      // تلميذ مجاني: معفىً على المدرسة دون حصص مدفوعة.
      final sessions = s.free ? 0 : s.paidSessions.clamp(0, size);
      try {
        final result = await groupSetup.addStudent(
          groupId,
          GroupSetupStudent(
            firstName: s.firstName.trim(),
            lastName: s.lastName.trim(),
            parentName: s.phone.isEmpty ? '' : 'وليّ ${s.name}',
            parentPhone: s.phone,
            payment: canPay && sessions > 0
                ? CyclePaymentChoice.sessions
                : CyclePaymentChoice.unpaid,
            paidSessions: sessions,
            discountType: s.free ? DiscountType.exempt : DiscountType.none,
            bearer: DiscountBearer.school,
            firstSession: first == null || first == 0 ? null : first + 1,
            usesTransport: s.transport,
            transportPrice: s.transport ? s.transportPrice : 0,
          ),
          settings: settings,
        );
        added.add(result);
        marksOf[result.student.id] = s.marks;
        final payment = result.payment;
        if (payment != null) paid.add(payment);
        final fee = result.registration.registrationFee;
        if (canPay && s.registrationPaid && fee != null && !fee.paid) {
          try {
            paid.add(
              await payments.record(
                studentId: result.student.id,
                type: PaymentType.registrationFee,
                amount: fee.amount,
                periodKey: fee.periodKey,
              ),
            );
          } on ValidationException catch (e) {
            failed[s.name] = 'أُضيف، وتعذّر تسديد حقوق التسجيل: $e';
          }
        }
      } on ValidationException catch (e) {
        failed[s.name] = e.toString();
      }
    }

    final skipped = <String, String>{};
    var recorded = 0;
    String? sessionsError;
    if (added.isNotEmpty && reading.dates.isNotEmpty) {
      try {
        final inputs = await _sessions(
          groupId,
          reading,
          marksOf,
          now: now,
          skipped: skipped,
        );
        if (inputs.isNotEmpty) {
          final result = await pastSessions.record(
            groupId,
            inputs,
            now: now,
            firstDate: inputs.first.date,
          );
          recorded = result.sessions;
        }
      } on ValidationException catch (e) {
        sessionsError = e.toString();
      }
    }
    return SheetImportResult(
      added: added,
      failed: failed,
      payments: paid,
      sessions: recorded,
      skippedDates: skipped,
      sessionsError: sessionsError,
    );
  }

  /// أعمدة الورقة حصصاً ماضية بأوقات جدول الفوج: عمود بلا حضور ولا غياب لم ينعقد فيُترك، وكذا اليوم وما بعده
  /// (حضورها من شاشة الحضور)، وما زاد على ما تتسع له الدورة.
  Future<List<PastSessionInput>> _sessions(
    String groupId,
    SheetReading reading,
    Map<String, List<SheetMark>> marksOf, {
    required DateTime now,
    required Map<String, String> skipped,
  }) async {
    final today = DateKey.of(now);
    final held = <int>[];
    for (var i = 0; i < reading.dates.length; i++) {
      final any = marksOf.values.any(
        (marks) => i < marks.length && marks[i] != SheetMark.none,
      );
      if (!any) continue;
      if (reading.dates[i].compareTo(today) >= 0) {
        skipped[reading.dates[i]] =
            'اليوم أو بعده: يُسجَّل حضورها من شاشة الحضور';
        continue;
      }
      held.add(i);
    }
    if (held.isEmpty) return const [];

    final plan = await pastSessions.plan(
      groupId,
      from: reading.dates[held.first],
      now: now,
    );
    final known = [...plan.fixed, ...plan.past, ...plan.upcoming];
    if (known.isEmpty) {
      throw ValidationException.field(
        'sessions',
        'حدّد جدول الفوج (أيام الحصص وأوقاتها) ثم أعد الإدخال من الورقة',
      );
    }
    final byDate = {for (final s in known) s.date: s};
    final inputs = <PastSessionInput>[];
    for (final i in held) {
      final date = reading.dates[i];
      if (inputs.length >= plan.capacity) {
        skipped[date] = 'الدورة لا تتسع لأكثر من ${plan.capacity} حصة سابقة';
        continue;
      }
      // يوم خارج الجدول (حصة استدراك مثلاً): بوقت أقرب حصة معروفة.
      final slot = byDate[date] ?? known.first;
      inputs.add(
        PastSessionInput(
          date: date,
          startMinutes: slot.startMinutes,
          endMinutes: slot.endMinutes,
          marks: {
            for (final entry in marksOf.entries)
              if (i < entry.value.length && entry.value[i] != SheetMark.none)
                entry.key: entry.value[i] == SheetMark.present
                    ? AttendanceStatus.present
                    : AttendanceStatus.absent,
          },
        ),
      );
    }
    return inputs;
  }
}
