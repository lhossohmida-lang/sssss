import 'package:school_core/school_core.dart';

/// وصف قالب متاح للتعديل والمعاينة في واجهة الإدارة.
class SmsTemplateDefinition {
  const SmsTemplateDefinition({
    required this.key,
    required this.title,
    required this.variables,
  });

  final String key;
  final String title;
  final Set<String> variables;
}

/// القوالب التي يعرفها النظام، مع أسماء المتغيرات التي يقبلها كل قالب.
abstract final class SmsTemplateCatalog {
  static const List<SmsTemplateDefinition> definitions = [
    SmsTemplateDefinition(
      key: SmsTemplateKeys.accountCreated,
      title: 'بيانات الحساب الجديد',
      variables: {'name', 'school', 'phone', 'email', 'password'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.passwordReset,
      title: 'كلمة السر الجديدة',
      variables: {'school', 'phone', 'email', 'password'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.attendanceAbsent,
      title: 'غياب التلميذ',
      variables: {'school', 'name', 'subject', 'date'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.attendancePresent,
      title: 'دخول التلميذ ببطاقته (في تطبيق الوليّ، بلا SMS)',
      variables: {'school', 'name', 'subject', 'time', 'date'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.attendanceLate,
      title: 'تأخر التلميذ عن حصة الفوج (تختار لمن تُرسل)',
      variables: {'school', 'name', 'subject', 'date', 'minutes', 'time'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.waitingThreshold,
      title: 'بلوغ حد قائمة الانتظار',
      variables: {'school', 'name', 'subject', 'count'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.groupCreated,
      title: 'إنشاء فوج',
      variables: {'school', 'name', 'subject', 'group', 'schedule'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.groupStarted,
      title: 'تحديد موعد فوج منتظِر (إلى أولياء تلاميذه)',
      variables: {'school', 'name', 'subject', 'date', 'schedule'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.groupReady,
      title: 'اكتمال فوج منتظِر (إلى هاتف المدير)',
      variables: {'school', 'subject', 'group', 'count', 'target'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.cycleCompleted,
      title: 'اكتمال الدورة',
      variables: {'school', 'name', 'subject', 'cycle', 'amount'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.scheduleChange,
      title: 'تغيير موعد حصة',
      variables: {'school', 'name', 'subject', 'date', 'time', 'room'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.requestApproved,
      title: 'الموافقة على طلب أستاذ',
      variables: {'school', 'name', 'subject', 'group', 'summary'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.requestRejected,
      title: 'رفض طلب أستاذ',
      variables: {'school', 'name', 'request', 'note'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.paymentReceipt,
      title: 'وصل الدفع',
      variables: {'school', 'receipt', 'amount', 'name', 'item', 'subject'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.teacherPaid,
      title: 'استلام الأستاذ لماله (إلى هاتفه)',
      variables: {'school', 'name', 'amount', 'item'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.paymentReminder,
      title: 'تذكير بالمستحقات',
      variables: {'school', 'name', 'subject', 'cycle', 'amount'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.broadcast,
      title: 'رسالة جماعية',
      variables: {'school', 'name'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.classLate,
      title: 'تأخر تلميذ القسم (تختار لمن تُرسل)',
      variables: {'school', 'name', 'subject', 'date', 'minutes'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.classCancelled,
      title: 'إلغاء حصة قسم',
      variables: {'school', 'name', 'subject', 'date', 'time'},
    ),
    SmsTemplateDefinition(
      key: SmsTemplateKeys.teacherNote,
      title: 'ملاحظة الأستاذ للولي',
      variables: {'school', 'teacher', 'name', 'note'},
    ),
  ];

  static SmsTemplateDefinition? find(String key) {
    for (final definition in definitions) {
      if (definition.key == key) return definition;
    }
    return null;
  }
}

/// صيغ نوع من الرسائل للعرض والتحرير.
class SmsTemplateView {
  const SmsTemplateView({required this.definition, required this.wordings});

  final SmsTemplateDefinition definition;

  /// المستعملة والمطفأة، وفيها مستعملة واحدة على الأقل.
  final List<SmsWording> wordings;

  /// أول صيغة مستعملة.
  String get body =>
      wordings.firstWhere((w) => w.on, orElse: () => wordings.first).text;
}

/// حفظ الصيغ المتزامنة، وإرجاع صيغ التطبيق عند عدم وجود تخصيص.
class SmsTemplateService {
  SmsTemplateService(this.db, this.writer)
    : _renderer = SmsTemplateRenderer(db);

  final AppDatabase db;
  final SyncWriter writer;
  final SmsTemplateRenderer _renderer;

  Future<List<SmsTemplateView>> load() async => [
    for (final definition in SmsTemplateCatalog.definitions)
      await get(definition.key),
  ];

  Future<SmsTemplateView> get(String key) async => SmsTemplateView(
    definition: _requireDefinition(key),
    wordings: await _renderer.wordings(key),
  );

  /// يحفظ صيغ النوع [key] كلها. يظل التعويض عن المتغيرات وقت الإرسال.
  Future<void> save(String key, List<SmsWording> wordings) async {
    _requireDefinition(key);
    final list = [
      for (final w in wordings) SmsWording(w.text.trim(), on: w.on),
    ];
    if (list.any((w) => w.text.isEmpty)) {
      throw ArgumentError('نص القالب لا يمكن أن يكون فارغاً');
    }
    if (!list.any((w) => w.on)) {
      throw ArgumentError('تبقى صيغة واحدة مستعملة على الأقل');
    }
    await db.transaction(() async {
      await _write(SmsWording.rowKey(key), SmsWording.encode(list));
      // نسخة أقدم على جهاز آخر لا تعرف الصيغ: تستعمل أولها.
      await _write(key, list.firstWhere((w) => w.on).text);
    });
  }

  /// يعيد صيغ التطبيق ويزامنها إلى بقية الأجهزة.
  Future<void> reset(String key) async {
    _requireDefinition(key);
    await db.transaction(() async {
      await _write(SmsWording.rowKey(key), '');
      await _write(key, SmsTemplateKeys.defaults[key]!);
    });
  }

  Future<void> _write(String key, String body) => writer.save(
    db.smsTemplates,
    SmsTemplatesCompanion.insert(key: key, body: body, updatedAt: writer.now()),
    key: {'key': key},
  );

  SmsTemplateDefinition _requireDefinition(String key) {
    final definition = SmsTemplateCatalog.find(key);
    if (definition == null || !SmsTemplateKeys.defaults.containsKey(key)) {
      throw ArgumentError.value(key, 'key', 'قالب SMS غير معروف');
    }
    return definition;
  }
}
