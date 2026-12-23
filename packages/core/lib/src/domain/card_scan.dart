import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import 'qr_code.dart';

/// ما يقوله مسح بطاقة تلميذ من ورقة حضور حصة (كاميرا هاتف الأستاذ).
enum CardScanOutcome {
  /// سُجّل حاضراً الآن.
  present,

  /// حاضر من قبل في هذه الحصة.
  alreadyPresent,

  /// غيابه برخصة من الإدارة: لا يغيّره الأستاذ.
  excused,

  /// تلميذ معروف، وليس من تلاميذ هذه الحصة.
  notInSession,

  /// بطاقة أستاذ أو عامل.
  notStudent,

  /// رمز لا يعرفه هذا الجهاز.
  unknown,
}

/// نتيجة مسح بطاقة من ورقة الحصة.
class CardScanResult {
  const CardScanResult(
    this.outcome, {
    this.studentId,
    this.name,
    this.enteredAt,
    this.timeAdded = false,
  });

  final CardScanOutcome outcome;
  final String? studentId;
  final String? name;

  /// وقت دخوله المحفوظ (بالملي ثانية)، و`null` إن كان بلا وقت.
  final int? enteredAt;

  /// كان حاضراً بلا وقت دخول، فكُتب وقته عند هذا المسح.
  final bool timeAdded;
}

/// صاحب بطاقة ممسوحة: التلميذ، أو سبب أنها ليست بطاقة تلميذ.
class CardOwner {
  const CardOwner({this.studentId, this.name, this.outcome});

  final String? studentId;
  final String? name;

  /// ما يُقال حين لا يكون صاحبها تلميذاً معروفاً، وإلا `null`.
  final CardScanOutcome? outcome;

  /// يبحث عن صاحب الرمز [raw] في هذا الجهاز. تذكرة ضيف الحصة [sessionId] كبطاقته.
  static Future<CardOwner> find(
    AppDatabase db,
    String raw, {
    String? sessionId,
  }) async {
    final text = raw.trim();
    final kind = QrCodes.parse(text)?.kind;
    if (kind == QrOwnerKind.teacher || kind == QrOwnerKind.worker) {
      return const CardOwner(outcome: CardScanOutcome.notStudent);
    }
    final rows = await db
        .customSelect(
          "SELECT s.id, s.first_name || ' ' || s.last_name AS name "
          'FROM students s WHERE s.deleted_at IS NULL AND s.qr_code IN (?1, ?2) '
          'UNION ALL '
          "SELECT s.id, s.first_name || ' ' || s.last_name "
          'FROM session_guests g JOIN students s ON s.id = g.student_id '
          'AND s.deleted_at IS NULL '
          'WHERE g.deleted_at IS NULL AND g.session_id = ?3 '
          'AND g.ticket_code IN (?1, ?2) LIMIT 1',
          variables: [
            Variable<String>(text),
            Variable<String>(text.toUpperCase()),
            Variable<String>(sessionId ?? ''),
          ],
          readsFrom: {db.students, db.sessionGuests},
        )
        .get();
    if (rows.isEmpty) {
      return CardOwner(
        outcome: kind == QrOwnerKind.guest
            ? CardScanOutcome.notInSession
            : CardScanOutcome.unknown,
      );
    }
    return CardOwner(
      studentId: rows.first.read<String>('id'),
      name: rows.first.read<String>('name'),
    );
  }
}
