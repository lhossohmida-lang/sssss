import '../data/local/app_database.dart';
import 'trial_sync.dart';
import 'trial_transfer_types.dart';

/// في المتصفح قاعدة التجربة داخل المتصفح لا ملف: لا نقل.
abstract final class TrialTransfer {
  static Future<TrialTransferResult> run(
    AppDatabase target, {
    required String trialDatabasePath,
  }) async => const TrialTransferResult(TrialTransferOutcome.nothingToTransfer);

  /// يحذف ملف قاعدة التجربة بعد نقله؛ لا شيء في المتصفح.
  static Future<void> discard(String trialDatabasePath) async {}
}

/// لا قاعدة تجربة بملف في المتصفح: لا شيء يُزامَن قبل النقل.
Future<void> syncTrialDatabase(
  String trialDatabasePath,
  TrialRelay relay,
) async {}
