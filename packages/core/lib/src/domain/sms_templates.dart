import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import 'phone.dart';

/// مفاتيح قوالب الرسائل القصيرة وصيغها الافتراضية (عربية قصيرة، الاقتراح 61).
///
/// المدير يعدّل أي قالب من شاشة الرسائل (المهمة 5.4)؛ ما لم يُعدَّل يُستعمل
/// الافتراضي هنا. المتغيرات بين قوسين معقوفين مثل `{name}`.
abstract final class SmsTemplateKeys {
  static const String accountCreated = 'account_created';
  static const String passwordReset = 'password_reset';
  static const String attendanceAbsent = 'attendance_absent';

  /// دخول التلميذ إلى حصته ببطاقته: رسالة لكل دخول، متأخراً كان أو لا.
  static const String attendancePresent = 'attendance_present';

  /// تأخر تلميذ عن حصة فوجه: لا تُرسل حتى يختاره المدير ([SmsStatus.review]).
  static const String attendanceLate = 'attendance_late';
  static const String waitingThreshold = 'waiting_threshold';
  static const String groupCreated = 'group_created';
  static const String groupReady = 'group_ready';
  static const String groupStarted = 'group_started';
  static const String cycleCompleted = 'cycle_completed';
  static const String scheduleChange = 'schedule_change';
  static const String requestApproved = 'request_approved';
  static const String requestRejected = 'request_rejected';
  static const String paymentReceipt = 'payment_receipt';
  static const String paymentReminder = 'payment_reminder';

  /// استلام الأستاذ لماله (إلى هاتف الأستاذ).
  static const String teacherPaid = 'teacher_paid';
  static const String broadcast = 'broadcast';

  /// تأخر تلميذ عن حصة قسم: لا تُرسل حتى يختاره المدير ([SmsStatus.review]).
  static const String classLate = 'class_late';

  /// إلغاء حصة قسم ليوم.
  static const String classCancelled = 'class_cancelled';

  /// ملاحظة أستاذ لوليّ التلميذ (§4.16).
  static const String teacherNote = 'teacher_note';

  /// القوالب الافتراضية.
  static const Map<String, String> defaults = {
    accountCreated:
        'مرحباً {name}، تم إنشاء حسابك في {school}.\n'
        'اسم الدخول: {phone}\n'
        'كلمة السر: {password}\n'
        'غيّر كلمة السر عند أول دخول.',
    passwordReset:
        '{school}: كلمة سر جديدة لحسابك.\n'
        'اسم الدخول: {phone}\n'
        'كلمة السر: {password}\n'
        'غيّرها عند الدخول.',
    attendanceAbsent: '{school}: لم يحضر {name} حصة {subject} يوم {date}.',
    // قصيرة عمداً: النص العربي يتسع منه 70 حرفاً في الرسالة الواحدة، وتاريخها يوم وصولها.
    attendancePresent: '{school}: دخل {name} إلى حصة {subject} على {time}.',
    attendanceLate:
        '{school}: تأخر {name} عن حصة {subject} يوم {date} بـ {minutes} دقيقة.',
    waitingThreshold: '{school}: وصل {name} إلى حد الانتظار في {subject}. سنخبركم عند توفر مكان.',
    groupCreated: '{school}: أُنشئ فوج {subject} لـ {name}. موعده: {schedule}.',
    groupReady:
        '{school}: اكتمل فوج {subject} (الفوج {group}): {count} من {target} '
        'تلميذاً. يرجى تحديد تاريخ أول حصة.',
    groupStarted:
        '{school}: حُدِّد موعد فوج {subject} لـ {name}. أول حصة: {date}، '
        'المواعيد: {schedule}.',
    cycleCompleted:
        '{school}: اكتملت دورة {subject} لـ {name}. المستحقات: {amount} دج.',
    scheduleChange: '{school}: تغيّر موعد {subject} لـ {name} إلى {date}، {time}، القاعة {room}.',
    requestApproved:
        '{school}: وافقت الإدارة على طلب الأستاذ بشأن {subject} '
        '(الفوج {group})؛ {summary}. التلاميذ: {name}.',
    requestRejected:
        '{school}: رُفض طلب الأستاذ {name}: {request}. '
        'ملاحظة الإدارة: {note}.',
    paymentReceipt:
        '{school}: وصل {receipt} بقيمة {amount} للتلميذ {name} عن {item}.',
    teacherPaid: '{school}: {name}، استلمت {amount} عن {item}.',
    paymentReminder:
        '{school}: يرجى تسديد مستحقات {name} في {subject}: {amount} دج.',
    broadcast: '{school}: رسالة إلى {name}.',
    classLate:
        '{school}: تأخر {name} عن حصة {subject} يوم {date} بـ {minutes} دقيقة.',
    classCancelled:
        '{school}: أُلغيت حصة {subject} لـ {name} يوم {date}، {time}.',
    teacherNote: '{school}: ملاحظة من الأستاذ {teacher} عن {name}: {note}',
  };

  /// صيغ أخرى لكل نوع بعد الافتراضية: المعلومات نفسها بكلام آخر، وتتناوب مع كل رسالة. قائمة ثابتة يراها
  /// المدير ويعدّلها، ولا شيء فيها عشوائي. «رسالة جماعية» نصّها من المدير، فصيغها منه.
  static const Map<String, List<String>> moreWordings = {
    accountCreated: [
      '{school}: أهلاً {name}، حسابك جاهز.\n'
          'اسم الدخول: {phone}\n'
          'كلمة السر: {password}\n'
          'غيّرها عند أول دخول.',
      '{school}: هذا حساب {name} في تطبيق المدرسة.\n'
          'اسم الدخول: {phone}\n'
          'كلمة السر: {password}\n'
          'غيّرها عند أول دخول.',
    ],
    passwordReset: [
      '{school}: غيّرنا كلمة السر لحسابك.\n'
          'اسم الدخول: {phone}\n'
          'الكلمة الجديدة: {password}\n'
          'غيّرها عند الدخول.',
      '{school}: كلمة السر الجديدة: {password}\n'
          'اسم الدخول: {phone}\n'
          'غيّرها عند الدخول.',
    ],
    attendanceAbsent: [
      '{school}: غاب {name} عن حصة {subject} يوم {date}.',
      '{school}: نعلمكم بغياب {name} عن {subject} يوم {date}.',
      '{school}: سجلنا غياب {name} عن {subject} يوم {date}.',
    ],
    attendancePresent: [
      '{school}: وصل {name} إلى حصة {subject} على {time}.',
      '{school}: حضور {name} لحصة {subject} على {time}.',
      '{school}: سجلنا دخول {name} إلى {subject} على {time}.',
    ],
    attendanceLate: _late,
    classLate: _late,
    waitingThreshold: [
      '{school}: اكتملت قائمة انتظار {subject} وفيها {name}. سنخبركم عند توفر مكان.',
      '{school}: بلغت قائمة انتظار {subject} حدها، و{name} فيها. نخبركم عند توفر مكان.',
    ],
    groupCreated: [
      '{school}: فتحنا فوج {subject} لـ {name}. الموعد: {schedule}.',
      '{school}: فوج {subject} جاهز لـ {name}، وموعده {schedule}.',
    ],
    groupReady: [
      '{school}: بلغ فوج {subject} (الفوج {group}) {count} من {target} '
          'تلميذاً. حدّدوا تاريخ أول حصة.',
      '{school}: تلاميذ فوج {subject} (الفوج {group}) اكتملوا: {count} من '
          '{target}. بقي تاريخ أول حصة.',
    ],
    groupStarted: [
      '{school}: يبدأ فوج {subject} لـ {name} يوم {date}. المواعيد: {schedule}.',
      '{school}: أول حصة {subject} لـ {name} يوم {date}، والمواعيد {schedule}.',
    ],
    cycleCompleted: [
      '{school}: انتهت دورة {subject} لـ {name}. المستحق: {amount} دج.',
      '{school}: نهاية دورة {subject} لـ {name}، والمستحق {amount} دج.',
    ],
    scheduleChange: [
      '{school}: الموعد الجديد لحصة {subject} ({name}): {date}، {time}، القاعة {room}.',
      '{school}: حصة {subject} لـ {name} صارت يوم {date}، {time}، القاعة {room}.',
    ],
    requestApproved: [
      '{school}: قُبل طلب الأستاذ بشأن {subject} '
          '(الفوج {group})؛ {summary}. التلاميذ: {name}.',
      '{school}: تغيير في {subject} (الفوج {group}) وافقت عليه الإدارة: '
          '{summary}. التلاميذ: {name}.',
    ],
    requestRejected: [
      '{school}: لم يُقبل طلب الأستاذ {name}: {request}. '
          'ملاحظة الإدارة: {note}.',
      '{school}: تعذّر قبول طلب الأستاذ {name}: {request}. '
          'ملاحظة الإدارة: {note}.',
    ],
    paymentReceipt: [
      '{school}: استلمنا {amount} عن {name}، {item}. الوصل {receipt}.',
      '{school}: دُفع {amount} عن {item} للتلميذ {name}. الوصل {receipt}.',
      '{school}: شكراً، وصلنا {amount} عن {name}، {item}. الوصل {receipt}.',
    ],
    teacherPaid: [
      '{school}: {name}، دُفع لك {amount} عن {item}.',
      '{school}: {name}، سُلّم لك {amount} عن {item}.',
    ],
    paymentReminder: [
      '{school}: نذكّركم بمستحقات {name} في {subject}: {amount} دج.',
      '{school}: بقي {amount} دج من مستحقات {name} في {subject}.',
      '{school}: تذكير: مستحقات {subject} لـ {name} هي {amount} دج.',
    ],
    classCancelled: [
      '{school}: إلغاء حصة {subject} لـ {name} يوم {date}، {time}.',
      '{school}: حصة {subject} لـ {name} يوم {date}، {time}، ملغاة.',
      '{school}: لا حصة {subject} لـ {name} يوم {date}، {time}.',
    ],
    teacherNote: [
      '{school}: كتب الأستاذ {teacher} عن {name}: {note}',
      '{school}: من الأستاذ {teacher} بخصوص {name}: {note}',
    ],
  };

  static const List<String> _late = [
    '{school}: تأخر {name} {minutes} دقيقة عن {subject} يوم {date}.',
    '{school}: {name}: تأخر {minutes} د عن حصة {subject} يوم {date}.',
    '{school}: دخول {name} متأخراً {minutes} د، {subject} يوم {date}.',
  ];
}

/// صيغة من صيغ نوع من الرسائل، وهل تُستعمل.
class SmsWording {
  const SmsWording(this.text, {this.on = true});

  final String text;
  final bool on;

  /// صف القائمة في `sms_templates` بجانب صف القالب نفسه، فلا يحتاج جدولاً ولا عموداً، ولا تعرفه نسخة قديمة.
  static String rowKey(String kind) => '$kind#wordings';

  /// كم رسالة يحسبها المتعامل لنص عربي: 70 حرفاً لواحدة، ثم 67 لكل جزء.
  static int parts(String text) =>
      text.length <= 70 ? 1 : (text.length / 67).ceil();

  static String encode(List<SmsWording> wordings) => jsonEncode([
    for (final w in wordings) {'t': w.text, 'on': w.on},
  ]);

  /// القائمة المحفوظة، وفارغة لما لم يُحفظ أو تلف.
  static List<SmsWording> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      return [
        if (list is List)
          for (final item in list)
            if (item case {'t': final String text} when text.trim().isNotEmpty)
              SmsWording(text, on: item['on'] != false),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// صيغ التطبيق للنوع [kind]، الافتراضية أولاً.
  static List<SmsWording> builtIn(String kind, {bool on = true}) => [
    for (final text in [
      SmsTemplateKeys.defaults[kind] ?? '',
      ...?SmsTemplateKeys.moreWordings[kind],
    ])
      SmsWording(text, on: on),
  ];

  /// صيغ [kind] كما تراها المدرسة: قائمتها المحفوظة، وإلا قالبها الذي عدّلته من قبل ([body]) وحده مستعملاً
  /// وصيغ التطبيق بعده مطفأة حتى يفعّلها المدير، وإلا صيغ التطبيق كلها.
  static List<SmsWording> of(String kind, {String? body, String? saved}) {
    final list = decode(saved);
    if (list.isNotEmpty) return list;
    final custom = body?.trim() ?? '';
    if (custom.isEmpty || custom == SmsTemplateKeys.defaults[kind]) {
      return builtIn(kind);
    }
    return [SmsWording(custom), ...builtIn(kind, on: false)];
  }
}

/// يبني نص الرسالة من صيغة من صيغ نوعها.
class SmsTemplateRenderer {
  SmsTemplateRenderer(this.db);

  final AppDatabase db;

  /// رسالة جديدة من النوع [key] إلى [phone] مع تعويض [values]. الصيغ تتناوب: لا تشبه هذه الرسالة آخر رسالة من
  /// نوعها، ولا آخر واحدة منه وصلت هذا الرقم. متغير مجهول يبقى كما هو.
  Future<String> render(
    String key,
    Map<String, String> values, {
    String? phone,
  }) async {
    final all = await wordings(key);
    final used = [
      for (final w in all)
        if (w.on) w.text,
    ];
    if (used.length < 2) {
      return fill(used.firstOrNull ?? all.first.text, values);
    }
    final last = await _lastUsed(key, used);
    final theirs = phone == null
        ? null
        : await _lastUsed(
            key,
            used,
            phone: PhoneNumbers.toInternational(phone),
          );
    return fill(used[_next(used.length, last, theirs)], values);
  }

  /// صيغ النوع [key] في هذه المدرسة، المستعملة والمطفأة.
  Future<List<SmsWording>> wordings(String key) async {
    final rows = await (db.select(
      db.smsTemplates,
    )..where((t) => t.key.isIn([key, SmsWording.rowKey(key)]))).get();
    final stored = {for (final row in rows) row.key: row.body};
    return SmsWording.of(
      key,
      body: stored[key],
      saved: stored[SmsWording.rowKey(key)],
    );
  }

  /// التالية بعد [last] بالدور، وتُتخطى [theirs] إن بقي غيرها.
  static int _next(int count, int? last, int? theirs) {
    final next = ((last ?? -1) + 1) % count;
    return next == theirs && count > 2 ? (next + 1) % count : next;
  }

  /// رقم الصيغة في آخر رسالة من النوع [key] (إلى [phone]). تُعرف من النص نفسه، فلا عمود لها؛ وما لا يُعرف نصه
  /// (بيانات الدخول، قالب تغيّر) يُحسب دوره من عدد رسائل نوعه. `null` إن لم تسبقها رسالة.
  Future<int?> _lastUsed(String key, List<String> used, {String? phone}) async {
    final variables = [
      Variable<String>(key),
      if (phone != null) Variable<String>(phone),
    ];
    final row = await db
        .customSelect(
          'SELECT message, COUNT(*) OVER () AS total FROM sms_queue '
          "WHERE kind = ? AND status <> 'cancelled' AND deleted_at IS NULL "
          '${phone == null ? '' : 'AND phone = ? '}'
          'ORDER BY created_at DESC, rowid DESC LIMIT 1',
          variables: variables,
          readsFrom: {db.smsQueue},
        )
        .getSingleOrNull();
    if (row == null) return null;
    final found = _wordingOf(row.read<String>('message'), used);
    return found ?? (row.read<int>('total') - 1) % used.length;
  }

  static int? _wordingOf(String message, List<String> used) {
    int? best;
    for (final (i, text) in used.indexed) {
      final shape = text.split(_variable).map(RegExp.escape).join('.*?');
      if (RegExp('^$shape\$', dotAll: true).hasMatch(message) &&
          (best == null || text.length > used[best].length)) {
        best = i;
      }
    }
    return best;
  }

  static final RegExp _variable = RegExp(r'\{(\w+)\}');

  /// يعوّض `{name}` ونحوها في [template].
  static String fill(String template, Map<String, String> values) => template
      .replaceAllMapped(_variable, (m) => values[m.group(1)] ?? m.group(0)!);
}
