import 'dart:convert';

/// تفصيل وصل دفع الأستاذ (R22)، يُحفظ مع الدفعة كما كان لحظتها: الأشهر (الدورات) التي يغطيها المبلغ
/// من الأقدم غير المدفوع، وحق الأستاذ عن كل تلميذ فيها، ومجموعه.
///
/// الوصل يُسلَّم للأستاذ، فلا يحوي ما دفعه التلاميذ ولا ما أخذه المدير (10.68). التفاصيل المحفوظة قبل
/// ذلك كانت بما دفعه كل تلميذ: تُقرأ بلا قائمة التلاميذ فلا يظهر منها شيء من ذلك.
class TeacherStatement {
  const TeacherStatement({
    required this.cycles,
    required this.students,
    required this.teacher,
  });

  /// صيغة التفصيل: قائمة التلاميذ بحق الأستاذ عن كل منهم.
  static const String kindTeacherShare = 'teacher_share';

  final List<int> cycles;

  /// حق الأستاذ عن كل تلميذ في هذه الأشهر.
  final List<({String name, int amount})> students;

  /// حق الأستاذ عن هذه الأشهر.
  final int teacher;

  String toJson() => jsonEncode({
    'kind': kindTeacherShare,
    'cycles': cycles,
    'students': [
      for (final s in students) {'name': s.name, 'amount': s.amount},
    ],
    'teacher': teacher,
  });

  /// `null` لدفعة سجّلت قبل هذا التفصيل أو لنص غير صالح.
  static TeacherStatement? tryParse(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text) as Map<String, Object?>;
      final shares = json['kind'] == kindTeacherShare;
      return TeacherStatement(
        cycles: [for (final c in json['cycles']! as List<Object?>) c! as int],
        // صيغة قديمة (ما دفعه التلاميذ): لا تُعرض.
        students: shares
            ? [
                for (final s in json['students']! as List<Object?>)
                  (
                    name: (s! as Map)['name'] as String,
                    amount: (s as Map)['amount'] as int,
                  ),
              ]
            : const [],
        teacher: json['teacher']! as int,
      );
    } on Object {
      return null;
    }
  }
}
