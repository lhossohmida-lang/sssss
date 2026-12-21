import '../data/local/app_database.dart';
import 'enums.dart';

/// فوج دورة: أستاذه بالساعة ([GroupPayModel.perHour])، والتلميذ يدفع سعر الدورة كاملة مرة واحدة
/// (`monthly_price` هو سعر الدورة كلها، ويُقبل دفعه على أقساط).
///
/// الدورة كلها دورة واحدة من `sessions_per_cycle` حصة: لا شهر ثانٍ ولا مستحقات بعدها، ولا رصيد
/// يُرحَّل إلى دورة تالية (رصيد الغياب برخصة أو الالتحاق المتأخر). حين تكتمل حصصها يُؤرشف الفوج
/// كما تُؤرشف حصة المراجعة. حصة المراجعة نفسها ليست فوج دورة ولو كان أستاذها بالساعة.
extension GroupKind on GroupRow {
  bool get isCourse =>
      !isReview && GroupPayModel.of(payModel) == GroupPayModel.perHour;
}

/// أكثر عدد لحصص فوج الدورة (الدورة كلها)؛ الفوج الشهري حتى 31 حصة في الشهر.
const int maxCourseSessions = 200;
