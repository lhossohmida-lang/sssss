import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:school_core/school_core.dart';

import 'assistant_service.dart';
import 'schema_catalog.dart';

/// ما يعرف التطبيق جوابه وحده.
enum QuickTopic {
  students,
  teachers,
  workers,
  groups,
  sessions,
  present,
  absent,
  received,
  dues,
}

/// الفترة المذكورة في السؤال.
enum QuickPeriod { today, yesterday, month }

/// سؤال فُهم كاملاً: موضوعه وفترته، وهل يُراد من هم لا كم هم.
class QuickQuestion {
  const QuickQuestion(this.topic, {this.period, this.names = false});

  final QuickTopic topic;
  final QuickPeriod? period;
  final bool names;

  /// يفهم الأسئلة المعروفة بالعربية والدارجة، وإلا `null` فيذهب السؤال إلى النموذج.
  ///
  /// القاعدة التي تمنع جواباً عن سؤال آخر: **كل** كلمة في السؤال يجب أن تكون معروفة هنا. اسم مادة أو
  /// تلميذ أو فوج، أو نفي، أو شرط لا نعرفه: للنموذج.
  static QuickQuestion? parse(String question) {
    final words = _words(question);
    if (words.isEmpty || words.length > 16) return null;

    final topics = <QuickTopic>{};
    final periods = <QuickPeriod>{};
    var counting = false;
    var asksWho = false;
    var money = false;
    for (final (index, word) in words.indexed) {
      if (_topics[word] case final topic?) {
        topics.add(topic);
      } else if (_periods[word] case final period?) {
        periods.add(period);
      } else if (_counting.contains(word)) {
        counting = true;
      } else if (_who.contains(word) || (index == 0 && word == 'من')) {
        asksWho = true;
      } else if (_money.contains(word)) {
        money = true;
      } else if (!_fillers.contains(word)) {
        return null;
      }
    }
    if (periods.length > 1) return null;
    // «كم أستاذ هنا الآن؟»: من هو حاضر في هذه اللحظة، لا كم في السجل.
    if (words.any(_here.contains) && words.any(_now.contains)) return null;
    final period = periods.firstOrNull;

    // «كم تلميذاً غاب اليوم؟»: موضوعه الغياب.
    if (topics.length == 2 &&
        topics.contains(QuickTopic.students) &&
        (topics.contains(QuickTopic.absent) ||
            topics.contains(QuickTopic.present))) {
      topics.remove(QuickTopic.students);
    }
    if (topics.length != 1) return null;
    final topic = topics.single;
    if (money && topic != QuickTopic.received && topic != QuickTopic.dues) {
      return null;
    }

    switch (topic) {
      case QuickTopic.students ||
          QuickTopic.teachers ||
          QuickTopic.workers ||
          QuickTopic.groups:
        // العدد الآن وحده معروف: «كم تلميذاً هذا الشهر؟» سؤال آخر.
        if (!counting || asksWho || period != null) return null;
      case QuickTopic.sessions:
        if (!counting || asksWho || period != QuickPeriod.today) return null;
      case QuickTopic.present:
        if (asksWho || period != QuickPeriod.today) return null;
      case QuickTopic.absent:
        if (period != QuickPeriod.today) return null;
      case QuickTopic.received:
        if (asksWho) return null;
      case QuickTopic.dues:
        if (asksWho || period != null) return null;
    }
    return QuickQuestion(topic, period: period, names: asksWho);
  }

  static List<String> _words(String text) =>
      PersonNames.fold(text)
          .replaceAll('ئ', 'ي')
          .replaceAll('ؤ', 'و')
          .replaceAll(RegExp(r'[^\u0621-\u064A\u0660-\u0669a-zà-ÿ0-9]+'), ' ')
          .trim()
          .split(' ')
          .where((w) => w.isNotEmpty)
          .toList();

  static const Map<String, QuickTopic> _topics = {
    'تلميذ': QuickTopic.students,
    'تلميذا': QuickTopic.students,
    'تلاميذ': QuickTopic.students,
    'التلاميذ': QuickTopic.students,
    'تلاميذنا': QuickTopic.students,
    'تلاميذي': QuickTopic.students,
    'تلامذه': QuickTopic.students,
    'التلامذه': QuickTopic.students,
    'طالب': QuickTopic.students,
    'طلاب': QuickTopic.students,
    'الطلاب': QuickTopic.students,
    'طلبه': QuickTopic.students,
    'الطلبه': QuickTopic.students,
    'élèves': QuickTopic.students,
    'eleves': QuickTopic.students,
    'استاذ': QuickTopic.teachers,
    'استاذا': QuickTopic.teachers,
    'اساتذه': QuickTopic.teachers,
    'الاساتذه': QuickTopic.teachers,
    'معلمين': QuickTopic.teachers,
    'المعلمين': QuickTopic.teachers,
    'عامل': QuickTopic.workers,
    'عاملا': QuickTopic.workers,
    'عمال': QuickTopic.workers,
    'العمال': QuickTopic.workers,
    'خدامين': QuickTopic.workers,
    'الخدامين': QuickTopic.workers,
    'فوج': QuickTopic.groups,
    'فوجا': QuickTopic.groups,
    'افواج': QuickTopic.groups,
    'الافواج': QuickTopic.groups,
    'حصه': QuickTopic.sessions,
    'حصص': QuickTopic.sessions,
    'الحصص': QuickTopic.sessions,
    'حضر': QuickTopic.present,
    'حضرو': QuickTopic.present,
    'حضروا': QuickTopic.present,
    'حاضر': QuickTopic.present,
    'حاضرا': QuickTopic.present,
    'حاضرين': QuickTopic.present,
    'الحاضرين': QuickTopic.present,
    'الحضور': QuickTopic.present,
    'غاب': QuickTopic.absent,
    'غابو': QuickTopic.absent,
    'غابوا': QuickTopic.absent,
    'غايب': QuickTopic.absent,
    'الغايب': QuickTopic.absent,
    'غايبا': QuickTopic.absent,
    'غايبين': QuickTopic.absent,
    'الغايبين': QuickTopic.absent,
    'الغايبون': QuickTopic.absent,
    'غياب': QuickTopic.absent,
    'الغياب': QuickTopic.absent,
    'غيابات': QuickTopic.absent,
    'الغيابات': QuickTopic.absent,
    'absent': QuickTopic.absent,
    'absents': QuickTopic.absent,
    'encaissé': QuickTopic.received,
    'قبضنا': QuickTopic.received,
    'قبضت': QuickTopic.received,
    'مقبوضات': QuickTopic.received,
    'المقبوضات': QuickTopic.received,
    'دخلنا': QuickTopic.received,
    'مداخيل': QuickTopic.received,
    'المداخيل': QuickTopic.received,
    'مدخول': QuickTopic.received,
    'المدخول': QuickTopic.received,
    'ديون': QuickTopic.dues,
    'الديون': QuickTopic.dues,
    'كريدي': QuickTopic.dues,
    'الكريدي': QuickTopic.dues,
    'مستحقات': QuickTopic.dues,
    'المستحقات': QuickTopic.dues,
    'نسالو': QuickTopic.dues,
  };

  static const Map<String, QuickPeriod> _periods = {
    'اليوم': QuickPeriod.today,
    'ليوم': QuickPeriod.today,
    'aujourd': QuickPeriod.today,
    'البارح': QuickPeriod.yesterday,
    'لبارح': QuickPeriod.yesterday,
    'امس': QuickPeriod.yesterday,
    'الشهر': QuickPeriod.month,
    'الشهري': QuickPeriod.month,
  };

  static const Set<String> _counting = {
    'كم', 'شحال', 'شحاله', 'اشحال', 'چحال', 'قداش', 'قداه', 'قدها', //
    'قدهاش', 'قداها', 'قديش', 'عدد', 'مجموع', 'اجمالي', 'combien', 'nombre',
  };

  static const Set<String> _who = {'شكون', 'اشكون', 'منو', 'اسماء', 'qui'};

  static const Set<String> _money = {
    'دراهم', 'الدراهم', 'دينار', 'مال', 'المال', 'مبلغ', 'المبلغ', //
  };

  static const Set<String> _here = {'هنا', 'لهنا', 'اهنا', 'هنايا'};

  static const Set<String> _now = {
    'الان', 'دوك', 'درك', 'دروك', 'ضرك', 'حاليا', 'راه', 'راهم', 'راهي', //
  };

  static const Set<String> _fillers = {
    'من', 'في', 'هو', 'هي', 'هم', 'هل', 'يا', 'ال', 'كل', 'انت', //
    'راه', 'راهم', 'راهي', 'رانا', 'واش', 'لي', 'اللي', 'الي', 'الذين',
    'كاين', 'كاينين', 'كاينه', 'يوجد', 'هناك', 'هنا', 'لهنا', 'فيها', 'فيه',
    'عندي', 'عندنا', 'لدي', 'لدينا', 'المدرسه', 'مدرستي', 'مدرستنا',
    'بالمدرسه', 'الان', 'دوك', 'درك', 'دروك', 'ضرك', 'حاليا', 'هذا', 'هاذ',
    'هاد', 'هذه', 'تع', 'تاع', 'نتاع', 'متاع', 'اسمع', 'قولي', 'قل', 'ليا',
    'اعطيني', 'عطيني', 'اخبرني', 'اريد', 'نحب', 'نعرف', 'اعرف', 'فضلك',
    'المسجلين', 'مسجلين', 'مسجل', 'de', 'des', 'les', 'il', 'y', 'a', 'd',
    'hui', 'est', 'avons', 'nous', 'on',
  };
}

/// يجيب عن الأسئلة المعروفة من قاعدة الجهاز في الحين، بلا نموذج ولا إنترنت. لصاحب المدرسة والعمال، وكل
/// رقم بصلاحية قراءته كما في أدوات المساعد؛ ومن لا يحق له رقم فسؤاله للنموذج كما كان.
class QuickAnswers {
  const QuickAnswers();

  /// أكثر ما يُذكر من الأسماء في جواب واحد.
  static const int maxNames = 20;

  /// أسئلة يعرضها التطبيق على هذا الحساب ليضغطها.
  static List<String> suggestionsFor(AuthSession session) {
    if (!AssistantSchema.isStaff(session)) return const [];
    bool can(PermissionModule module) =>
        session.can(module, PermissionAction.view);
    return [
      if (can(PermissionModule.students)) 'كم تلميذاً عندنا؟',
      if (can(PermissionModule.payments)) 'كم قبضنا اليوم؟',
      if (can(PermissionModule.attendance) && can(PermissionModule.students))
        'من غاب اليوم؟',
    ];
  }

  Future<String?> answer(AssistantContext context, String question) async {
    final session = context.session;
    if (!AssistantSchema.isStaff(session)) return null;
    final asked = QuickQuestion.parse(question);
    if (asked == null) return null;
    bool can(PermissionModule module) =>
        session.can(module, PermissionAction.view);
    return switch (asked.topic) {
      // ضيف الحصة الواحدة لا يُعدّ من تلاميذ المدرسة، كما في الرئيسية.
      QuickTopic.students when can(PermissionModule.students) => _enrolled(
        await _count(
          context,
          'SELECT COUNT(*) AS c FROM students '
          'WHERE deleted_at IS NULL AND single_use = 0',
        ),
        _students,
        none: tr('ما عندك حتى تلميذ مسجّل.'),
      ),
      QuickTopic.teachers when can(PermissionModule.teachers) => _enrolled(
        await _count(
          context,
          'SELECT COUNT(*) AS c FROM teachers WHERE deleted_at IS NULL',
        ),
        _teachers,
        none: tr('ما عندك حتى أستاذ مسجّل.'),
      ),
      QuickTopic.workers when can(PermissionModule.workers) => _enrolled(
        await _count(
          context,
          'SELECT COUNT(*) AS c FROM workers WHERE deleted_at IS NULL',
        ),
        _workers,
        none: tr('ما عندك حتى عامل مسجّل.'),
      ),
      QuickTopic.groups when can(PermissionModule.groups) => _activeGroups(
        await _count(
          context,
          'SELECT COUNT(*) AS c FROM groups '
          'WHERE deleted_at IS NULL AND archived_at IS NULL',
        ),
      ),
      QuickTopic.sessions when can(PermissionModule.attendance) =>
        await _sessions(context),
      QuickTopic.present ||
      QuickTopic.absent when can(PermissionModule.attendance) => await _marked(
        context,
        asked,
        namesAllowed: can(PermissionModule.students),
        classes: can(PermissionModule.classes),
      ),
      QuickTopic.received when can(PermissionModule.payments) =>
        await _received(
          context,
          asked.period,
          classes: can(PermissionModule.classes),
          events: can(PermissionModule.events),
        ),
      QuickTopic.dues when can(PermissionModule.payments) => await _dues(
        context,
      ),
      _ => null,
    };
  }

  // الأجوبة بالدارجة الجزائرية، والمعدود كما يُنطق فيها: «تلميذ واحد»، «زوج تلاميذ»، «5 تلاميذ»، «60 تلميذ».

  static String _counted(
    int n, {
    required String one,
    required String two,
    required String few,
    required String many,
  }) {
    if (n == 1) return one;
    if (n == 2) return two;
    final tail = n % 100;
    return tail >= 3 && tail <= 10 ? few : many;
  }

  static String _students(int n) => _counted(
    n,
    one: tr('تلميذ واحد'),
    two: tr('زوج تلاميذ'),
    few: tr('{0} تلاميذ', [n]),
    many: tr('{0} تلميذ', [n]),
  );

  static String _teachers(int n) => _counted(
    n,
    one: tr('أستاذ واحد'),
    two: tr('زوج أساتذة'),
    few: tr('{0} أساتذة', [n]),
    many: tr('{0} أستاذ', [n]),
  );

  static String _workers(int n) => _counted(
    n,
    one: tr('عامل واحد'),
    two: tr('زوج عمال'),
    few: tr('{0} عمال', [n]),
    many: tr('{0} عامل', [n]),
  );

  static String _groups(int n) => _counted(
    n,
    one: tr('فوج واحد'),
    two: tr('زوج أفواج'),
    few: tr('{0} أفواج', [n]),
    many: tr('{0} فوج', [n]),
  );

  static String _sessionCount(int n) => _counted(
    n,
    one: tr('حصة وحدة'),
    two: tr('زوج حصص'),
    few: tr('{0} حصص', [n]),
    many: tr('{0} حصة', [n]),
  );

  static String _enrolled(
    int n,
    String Function(int n) counted, {
    required String none,
  }) => switch (n) {
    0 => none,
    1 => tr('عندك {0} مسجّل في المدرسة.', [counted(n)]),
    _ => tr('عندك {0} مسجّلين في المدرسة.', [counted(n)]),
  };

  static String _activeGroups(int n) => switch (n) {
    0 => tr('ما عندك حتى فوج يخدم دوك.'),
    1 => tr('عندك {0} يخدم دوك.', [_groups(n)]),
    _ => tr('عندك {0} يخدمو دوك.', [_groups(n)]),
  };

  Future<int> _count(
    AssistantContext context,
    String sql, [
    List<Object> args = const [],
  ]) async {
    final row = await context.db
        .customSelect(sql, variables: [for (final a in args) Variable(a)])
        .getSingle();
    return row.read<int>('c');
  }

  /// حصص الأفواج اليوم. مدرسة تعمل بالأقسام: حصصها من البرنامج لا من جدول، فسؤالها للنموذج.
  Future<String?> _sessions(AssistantContext context) async {
    if (await _count(
          context,
          'SELECT COUNT(*) AS c FROM class_periods WHERE deleted_at IS NULL',
        ) >
        0) {
      return null;
    }
    final count = await _count(
      context,
      'SELECT COUNT(*) AS c FROM sessions se JOIN groups g ON g.id = se.group_id '
      'WHERE se.date = ? AND se.deleted_at IS NULL AND g.deleted_at IS NULL '
      "AND se.status <> 'cancelled'",
      [DateKey.of(context.now)],
    );
    return count == 0
        ? tr('اليوم ما كاين حتى حصة. الملغية ما حسبتهاش.')
        : tr('اليوم كاين {0}. الملغية ما حسبتهاش.', [_sessionCount(count)]);
  }

  Future<String?> _marked(
    AssistantContext context,
    QuickQuestion asked, {
    required bool namesAllowed,
    required bool classes,
  }) async {
    if (asked.names && !namesAllowed) return null;
    final today = DateKey.of(context.now);
    final absent = asked.topic == QuickTopic.absent;
    final inClasses = await _count(
      context,
      'SELECT COUNT(*) AS c FROM class_attendance a '
      'JOIN class_sessions se ON se.id = a.session_id '
      'WHERE se.date = ? AND se.deleted_at IS NULL AND a.deleted_at IS NULL',
      [today],
    );
    // حضور الأقسام لا يراه هذا الحساب: رقم ناقص أسوأ من سؤال النموذج.
    if (inClasses > 0 && !classes) return null;
    final rows = await context.db
        .customSelect(
          "SELECT s.id, s.first_name || ' ' || s.last_name AS name, "
          "COALESCE(SUM(x.status <> 'excused'), 0) AS times, "
          "COALESCE(SUM(x.status = 'excused'), 0) AS excused FROM ("
          'SELECT a.student_id, a.status FROM attendance a '
          'JOIN sessions se ON se.id = a.session_id '
          'WHERE se.date = ?1 AND se.deleted_at IS NULL '
          'AND a.deleted_at IS NULL '
          'UNION ALL SELECT a.student_id, a.status FROM class_attendance a '
          'JOIN class_sessions se ON se.id = a.session_id '
          'WHERE se.date = ?1 AND se.deleted_at IS NULL '
          'AND a.deleted_at IS NULL) x '
          'JOIN students s ON s.id = x.student_id AND s.deleted_at IS NULL '
          "WHERE x.status IN (${absent ? "'absent', 'excused'" : "'present'"}) "
          'GROUP BY s.id ORDER BY s.last_name, s.first_name, s.id',
          variables: [Variable(today)],
        )
        .get();
    if (rows.isEmpty) {
      return absent
          ? tr('حتى لدوك ما تسجّل حتى غياب اليوم.')
          : tr('حتى لدوك ما تسجّل حتى حضور اليوم.');
    }
    if (absent) return _absences(rows, names: asked.names);
    final times = rows.fold<int>(0, (sum, r) => sum + r.read<int>('times'));
    final who = _students(rows.length);
    return rows.length == 1
        ? tr('حضر اليوم {0}. مرات الحضور المسجّلة: {1}.', [who, times])
        : tr('حضرو اليوم {0}. مرات الحضور المسجّلة: {1}.', [who, times]);
  }

  /// الغائبون: بلا رخصة أولاً، ثم من غيابه برخصة وحدها معلَّماً بها.
  static String _absences(List<QueryRow> rows, {required bool names}) {
    final absent = [
      for (final row in rows)
        if (row.read<int>('times') > 0) row,
    ];
    final excused = [
      for (final row in rows)
        if (row.read<int>('times') == 0) row,
    ];
    final times = absent.fold<int>(0, (sum, r) => sum + r.read<int>('times'));
    final listed = [
      for (final row in absent) '• ${row.read<String>('name')}',
      for (final row in excused)
        '• ${tr('{0} (برخصة)', [row.read<String>('name')])}',
    ];
    final who = _students(absent.length);
    return [
      if (absent.isEmpty)
        tr('حتى لدوك ما غاب حتى واحد بلا رخصة اليوم.')
      else if (absent.length == 1)
        tr('غاب اليوم {0}. مرات الغياب المسجّلة: {1}.', [who, times])
      else
        tr('غابو اليوم {0}. مرات الغياب المسجّلة: {1}.', [who, times]),
      if (excused.isNotEmpty)
        tr('واللي غابو برخصة: {0}.', [_students(excused.length)]),
      if (names) ...[
        ...listed.take(maxNames),
        if (listed.length > maxNames)
          tr('وكاين {0} أخرين تلقاهم في شاشة الحضور.', [
            listed.length - maxNames,
          ]),
      ],
    ].join('\n');
  }

  Future<String?> _received(
    AssistantContext context,
    QuickPeriod? period, {
    required bool classes,
    required bool events,
  }) async {
    final now = context.now;
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    final today = (day(0), day(1));
    final month = (
      DateTime(now.year, now.month),
      DateTime(now.year, now.month + 1),
    );
    final wanted = switch (period) {
      null => [(tr('اليوم'), today), (tr('هاد الشهر'), month)],
      QuickPeriod.today => [(tr('اليوم'), today)],
      QuickPeriod.yesterday => [(tr('البارح'), (day(-1), day(0)))],
      QuickPeriod.month => [(tr('هاد الشهر'), month)],
    };
    final lines = <String>[];
    for (final (label, (from, to)) in wanted) {
      final span = [
        from.toUtc().millisecondsSinceEpoch,
        to.toUtc().millisecondsSinceEpoch,
      ];
      Future<int> sum(String table, String at) => _count(
        context,
        'SELECT COALESCE(SUM(amount), 0) AS c FROM $table '
        'WHERE deleted_at IS NULL AND $at >= ? AND $at < ?',
        span,
      );
      final groups = await sum('payments', 'created_at');
      final classFees = await sum('class_fee_payments', 'paid_at');
      final eventFees = await sum('event_payments', 'paid_at');
      if ((classFees != 0 && !classes) || (eventFees != 0 && !events)) {
        return null;
      }
      if (classFees == 0 && eventFees == 0) {
        lines.add(
          tr('{0} قبضنا من الأفواج {1}.', [label, Money.format(groups)]),
        );
        continue;
      }
      lines
        ..add(
          tr('{0} قبضنا بالمجموع {1}.', [
            label,
            Money.format(groups + classFees + eventFees),
          ]),
        )
        ..add('• ${tr('الأفواج')}: ${Money.format(groups)}');
      if (classFees != 0) {
        lines.add('• ${tr('الأقسام')}: ${Money.format(classFees)}');
      }
      if (eventFees != 0) {
        lines.add('• ${tr('الفعاليات')}: ${Money.format(eventFees)}');
      }
    }
    return lines.join('\n');
  }

  /// مستحقات الأفواج كما في لوحة التحكم. مدرسة فيها رسوم أقسام: للنموذج، فلها حساب آخر.
  Future<String?> _dues(AssistantContext context) async {
    if (await _count(
          context,
          'SELECT COUNT(*) AS c FROM class_fee_periods WHERE deleted_at IS NULL',
        ) >
        0) {
      return null;
    }
    final dues = await DuesService(
      context.db,
      context.writer,
    ).cycleDues(unpaidOnly: true);
    if (dues.isEmpty) return tr('دوك ما كاين حتى تلميذ باقي عليه دراهم.');
    final owing = {for (final d in dues) d.studentId}.length;
    final total = Money.format(
      dues.fold<int>(0, (sum, d) => sum + d.remaining),
    );
    return owing == 1
        ? tr('مازال {0} ما خلّصش كلش، والباقي عليه {1}.', [
            _students(owing),
            total,
          ])
        : tr('مازال {0} ما خلّصوش كلش، والباقي عليهم {1}.', [
            _students(owing),
            total,
          ]);
  }
}
