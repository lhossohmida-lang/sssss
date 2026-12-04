import 'dart:convert';

/// تفصيل وصل دفع الأستاذ (R22)، يُحفظ مع الدفعة كما كان لحظتها: الأشهر (الدورات) التي يغطيها المبلغ
/// من الأقدم غير المدفوع، وما دفعه كل تلميذ عنها، وحق الأستاذ، وما أخذه المدير.
class TeacherStatement {
  const TeacherStatement({
    required this.cycles,
    required this.students,
    required this.teacher,
  });

  final List<int> cycles;
  final List<({String name, int amount})> students;

  /// حق الأستاذ عن هذه الأشهر.
  final int teacher;

  /// مجموع ما دفعه التلاميذ.
  int get total => students.fold(0, (sum, s) => sum + s.amount);

  /// ما أخذه المدير: دفع التلاميذ ناقص حق الأستاذ.
  int get manager => total - teacher;

  String toJson() => jsonEncode({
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
      return TeacherStatement(
        cycles: [for (final c in json['cycles']! as List<Object?>) c! as int],
        students: [
          for (final s in json['students']! as List<Object?>)
            (
              name: (s! as Map)['name'] as String,
              amount: (s as Map)['amount'] as int,
            ),
        ],
        teacher: json['teacher']! as int,
      );
    } on Object {
      return null;
    }
  }
}
