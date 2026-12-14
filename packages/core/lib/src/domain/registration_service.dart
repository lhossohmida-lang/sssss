import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'account_service.dart';
import 'catalog_service.dart';
import 'dues_service.dart';
import 'enrolment_service.dart';
import 'enums.dart';
import 'group_price.dart';
import 'person_names.dart';
import 'phone.dart';
import 'pricing.dart';
import 'qr_code.dart';
import 'school_settings.dart';

/// اختيار مادة في استمارة التسجيل: مجموعة، أو قائمة الانتظار إن كان
/// [groupId] فارغاً.
class SubjectChoice {
  const SubjectChoice({
    required this.subjectId,
    this.groupId,
    this.preferredTeacherId,
    this.monthlyPrice,
    this.discountType = DiscountType.none,
    this.discountValue = 0,
    this.bearer = DiscountBearer.school,
    this.customTeacherAmount,
    this.firstSession,
  });

  final String subjectId;

  /// المجموعة المختارة؛ `null` يعني قائمة الانتظار.
  final String? groupId;

  /// الأستاذ المفضّل في قائمة الانتظار (اختياري).
  final String? preferredTeacherId;

  /// سعر الشهر قبل التخفيض (للمجموعة فقط). `null` (ما تفعله الواجهات) يعني سعر الفوج الذي عُيِّن
  /// عند إنشائه؛ وقيمة صريحة تجاوز برمجي قديم.
  final int? monthlyPrice;
  final DiscountType discountType;
  final int discountValue;

  /// من يتحمل التخفيض (انظر [DiscountBearer])، ومبلغ الأستاذ المحدد عند [DiscountBearer.custom].
  final DiscountBearer bearer;
  final int? customTeacherAmount;

  /// رقم أول حصة له في الدورة الحالية؛ `null` يعني التالية لما انعقد منها.
  final int? firstSession;

  bool get isWaiting => groupId == null;
}

/// بيانات استمارة تسجيل تلميذ جديد.
class RegistrationRequest {
  const RegistrationRequest({
    required this.firstName,
    required this.lastName,
    required this.parentName,
    required this.parentPhone,
    required this.choices,
    required this.date,
    this.levelId,
    this.usesTransport = false,
    this.transportPrice = 0,
    this.transportLineId,
  });

  final String firstName;
  final String lastName;

  /// اسم الوليّ وهاتفه: يُتركان فارغين معاً لتلميذ بلا وليّ ولا حساب (يدخل ببطاقته فقط).
  final String parentName;
  final String parentPhone;
  final String? levelId;
  final List<SubjectChoice> choices;

  /// كُتب شيء من بيانات الوليّ فيُنشأ له حساب؛ `false` تلميذ بلا وليّ.
  bool get hasGuardian =>
      parentName.trim().isNotEmpty || parentPhone.trim().isNotEmpty;

  /// تاريخ التسجيل `YYYY-MM-DD` (يحدد فترة حقوق التسجيل).
  final String date;
  final bool usesTransport;

  /// سعر النقل الشهري بالدينار.
  final int transportPrice;
  final String? transportLineId;
}

/// نتيجة التسجيل: التلميذ، حساب وليّه إن كان له وليّ، وما تم في المواد.
class RegistrationResult {
  const RegistrationResult({
    required this.student,
    required this.parentAccount,
    required this.enrolledGroupIds,
    required this.waitingListIds,
    required this.registrationFee,
  });

  final StudentRow student;

  /// حساب الوليّ: جديد (ببيانات دخوله) أو موجود رُبط به؛ `null` لتلميذ سُجِّل بلا وليّ ولا هاتف.
  final ProvisionedAccount? parentAccount;

  /// سُجِّل بلا وليّ: لا حساب ولا رسائل، ويدخل ببطاقته (رمز QR) فقط.
  bool get withoutGuardian => parentAccount == null;
  final List<String> enrolledGroupIds;
  final List<String> waitingListIds;

  /// حقوق التسجيل المستحقة؛ `null` إن كانت صفراً في الإعدادات.
  final RegistrationFeeRow? registrationFee;
}

/// تسجيل تلميذ جديد: بياناته، رمز QR، حساب وليّه (جديد أو قائم بنفس الهاتف)،
/// انتسابه إلى المجموعات أو قوائم الانتظار، النقل، وحقوق التسجيل. دون اسم وليّ ولا هاتف يُسجَّل
/// التلميذ بلا حساب، ويدخل ببطاقته التي تُطبع من تطبيق الإدارة.
class RegistrationService {
  RegistrationService(
    this.db,
    this.writer, {
    required this.accounts,
    required this.enrolments,
    required this.dues,
  });

  final AppDatabase db;
  final SyncWriter writer;
  final AccountService accounts;
  final EnrolmentService enrolments;
  final DuesService dues;

  static const String fieldFirstName = 'first_name';
  static const String fieldLastName = 'last_name';
  static const String fieldParentName = 'parent_name';
  static const String fieldPhone = AccountService.fieldPhone;
  static const String fieldSubjects = 'subjects';
  static const String fieldTransport = 'transport';

  /// أخطاء اسم الوليّ وهاتفه حين يُطلب حساب له.
  static Map<String, String> guardianErrors(String name, String phone) => {
    if (name.trim().isEmpty)
      fieldParentName: phone.trim().isEmpty
          ? 'أدخل اسم الوليّ'
          : 'أدخل اسم الوليّ، أو امسح الهاتف ليُسجَّل دون حساب',
    if (!PhoneNumbers.isValid(phone))
      fieldPhone: phone.trim().isEmpty
          ? 'أدخل هاتف الوليّ، أو امسح اسمه ليُسجَّل دون حساب'
          : 'رقم الهاتف يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام',
  };

  /// حقل خطأ المادة رقم [index] (من صفر): `choice:0:price` مثلاً.
  static String choiceField(int index, String field) => 'choice:$index:$field';

  /// أخطاء الاستمارة قبل أي كتابة. فارغة إن كانت سليمة.
  Future<Map<String, String>> validate(RegistrationRequest r) async {
    final errors = <String, String>{};
    if (r.firstName.trim().isEmpty) errors[fieldFirstName] = 'أدخل الاسم';
    if (r.lastName.trim().isEmpty) errors[fieldLastName] = 'أدخل اللقب';
    if (!errors.containsKey(fieldFirstName) &&
        !errors.containsKey(fieldLastName)) {
      final taken = await PersonNames.problem(
        db,
        '${r.firstName} ${r.lastName}',
      );
      if (taken != null) errors[fieldFirstName] = taken;
    }
    // الحقلان فارغان معاً: تلميذ بلا وليّ ولا حساب. وإن كُتب أحدهما لزم الآخر.
    if (r.hasGuardian) {
      guardianErrors(
        r.parentName,
        r.parentPhone,
      ).forEach((field, message) => errors[field] = message);
    }
    if (r.choices.isEmpty) {
      errors[fieldSubjects] = 'اختر مادة واحدة على الأقل';
    }
    final seen = <String>{};
    for (var i = 0; i < r.choices.length; i++) {
      final choice = r.choices[i];
      if (!seen.add(choice.subjectId)) {
        errors[fieldSubjects] = 'المادة مكررة في الاستمارة';
      }
      if (choice.isWaiting) continue;
      final price =
          choice.monthlyPrice ?? await GroupPrice.ofId(db, choice.groupId!);
      // فوج غير موجود يرفضه الانتساب برسالته.
      if (price == null) continue;
      final priceProblems = EnrolmentService.priceErrors(
        price: price,
        discountType: choice.discountType,
        discountValue: choice.discountValue,
      );
      priceProblems.forEach(
        (field, message) => errors[choiceField(i, field)] = message,
      );
      if (priceProblems.isNotEmpty) continue;
      // مبلغ الأستاذ عن هذا التلميذ (من يتحمّل التخفيض): يُفحص هنا قبل إنشاء حساب الوليّ، وإلا ظهر
      // الخطأ بعد إنشاء الحساب ولا يجد الحقل رسالته.
      final group = await (db.select(
        db.groups,
      )..where((g) => g.id.equals(choice.groupId!))).getSingleOrNull();
      if (group == null) continue;
      final rate = await enrolments.groupRate(group);
      EnrolmentService.bearerErrors(
        bearer: choice.bearer,
        customTeacherAmount: choice.customTeacherAmount,
        teacherAmount: Pricing.teacherAmountFor(
          choice.bearer,
          rate: rate,
          price: price,
          net: Pricing.netPrice(
            price: price,
            discountType: choice.discountType,
            discountValue: choice.discountValue,
          ),
          custom: choice.customTeacherAmount,
        ),
        groupRate: rate,
      ).forEach((field, message) => errors[choiceField(i, field)] = message);
    }
    if (r.usesTransport) {
      if (r.transportPrice <= 0) {
        errors[fieldTransport] = 'أدخل سعر النقل الشهري';
      } else if (r.transportPrice % 10 != 0) {
        errors[fieldTransport] = 'السعر من مضاعفات 10 دج';
      }
    }
    return errors;
  }

  /// يسجّل التلميذ. يرمي [ValidationException] إن كانت الاستمارة غير صالحة،
  /// فلا يُكتب شيء ولا يُنشأ حساب.
  ///
  /// حساب الوليّ يُنشأ أولاً (اتصال خارجي في وضع الخادم) ثم تُكتب بقية
  /// البيانات في معاملة واحدة؛ إن فشلت أُعيدت المحاولة فيُربط بالحساب القائم.
  Future<RegistrationResult> register(
    RegistrationRequest r, {
    required SchoolSettings settings,
  }) async {
    final errors = await validate(r);
    if (errors.isNotEmpty) throw ValidationException(errors);

    final guardian = r.hasGuardian;
    // تلميذ بلا وليّ: هاتف فارغ ولا حساب، فلا تصله رسائل ولا يدخل تطبيق الأولياء.
    final phone = guardian ? PhoneNumbers.normalize(r.parentPhone) : '';
    final parentName = r.parentName.trim();
    // حساب لكل تلميذ باسمه (R28)؛ هاتف الوليّ للرسائل ويقبل التكرار (R29).
    final parentId = guardian ? writer.newId() : null;
    final account = parentId == null
        ? null
        : await accounts.create(
            role: UserRole.parent,
            entityId: parentId,
            displayName: '${r.firstName.trim()} ${r.lastName.trim()}',
            phone: phone,
          );
    final qr = await _uniqueQr();
    final studentId = writer.newId();

    return db.transaction(() async {
      if (parentId != null && account != null) {
        await accounts.saveParent(
          id: parentId,
          phone: phone,
          name: parentName,
          account: account,
        );
      }
      await writer.save(
        db.students,
        StudentsCompanion.insert(
          id: studentId,
          createdAt: 0,
          updatedAt: 0,
          firstName: r.firstName.trim(),
          lastName: r.lastName.trim(),
          parentPhone: phone,
          levelId: Value(r.levelId),
          usesTransport: Value(r.usesTransport),
          transportPrice: Value(r.usesTransport ? r.transportPrice : 0),
          transportLineId: Value(r.usesTransport ? r.transportLineId : null),
          qrCode: qr,
          parentAccountId: Value(parentId),
        ),
        key: {'id': studentId},
      );

      final groups = <String>[];
      final waiting = <String>[];
      for (final choice in r.choices) {
        final groupId = choice.groupId;
        if (groupId == null) {
          waiting.add(
            await enrolments.addToWaiting(
              studentId: studentId,
              subjectId: choice.subjectId,
              levelId: r.levelId,
              preferredTeacherId: choice.preferredTeacherId,
            ),
          );
        } else {
          await enrolments.enrol(
            studentId: studentId,
            groupId: groupId,
            monthlyPrice: choice.monthlyPrice,
            discountType: choice.discountType,
            discountValue: choice.discountValue,
            bearer: choice.bearer,
            customTeacherAmount: choice.customTeacherAmount,
            firstSession: choice.firstSession,
          );
          groups.add(groupId);
        }
      }

      final fee = settings.registrationFee > 0
          ? await dues.ensureRegistrationFee(
              studentId: studentId,
              periodKey: settings.feePeriodKey(r.date),
              amount: settings.registrationFee,
            )
          : null;
      final student = await (db.select(
        db.students,
      )..where((s) => s.id.equals(studentId))).getSingle();
      return RegistrationResult(
        student: student,
        parentAccount: account,
        enrolledGroupIds: groups,
        waitingListIds: waiting,
        registrationFee: fee,
      );
    });
  }

  /// يضيف وليّاً لتلميذ سُجِّل بلا وليّ: يحفظ اسمه وهاتفه وينشئ للتلميذ حساباً باسمه كما عند
  /// التسجيل، فتصل بيانات الدخول إلى الهاتف برسالة. يرمي [ValidationException] إن كانت البيانات
  /// غير صالحة، أو لم يوجد التلميذ، أو كان له حساب من قبل.
  Future<ProvisionedAccount> addGuardian(
    String studentId, {
    required String parentName,
    required String parentPhone,
  }) async {
    final errors = guardianErrors(parentName, parentPhone);
    if (errors.isNotEmpty) throw ValidationException(errors);
    final student =
        await (db.select(db.students)..where(
              (s) =>
                  s.id.equals(studentId) &
                  s.deletedAt.isNull() &
                  s.singleUse.equals(false),
            ))
            .getSingleOrNull();
    if (student == null) {
      throw ValidationException.field(fieldParentName, 'التلميذ غير موجود');
    }
    if (student.parentAccountId != null) {
      throw ValidationException.field(
        fieldParentName,
        'لهذا التلميذ حساب وليّ من قبل',
      );
    }
    final phone = PhoneNumbers.normalize(parentPhone);
    final parentId = writer.newId();
    final account = await accounts.create(
      role: UserRole.parent,
      entityId: parentId,
      displayName: '${student.firstName} ${student.lastName}',
      phone: phone,
    );
    await db.transaction(() async {
      await accounts.saveParent(
        id: parentId,
        phone: phone,
        name: parentName.trim(),
        account: account,
      );
      await writer.patch(
        db.students,
        key: {'id': studentId},
        values: {'parent_phone': phone, 'parent_account_id': parentId},
      );
    });
    return account;
  }

  /// رمز QR غير مستعمل للتلميذ.
  Future<String> _uniqueQr() async {
    for (var i = 0; i < 10; i++) {
      final code = QrCodes.generate(QrOwnerKind.student);
      final clash = await (db.select(
        db.students,
      )..where((s) => s.qrCode.equals(code))).get();
      if (clash.isEmpty) return code;
    }
    throw StateError('تعذّر توليد رمز QR فريد');
  }
}
