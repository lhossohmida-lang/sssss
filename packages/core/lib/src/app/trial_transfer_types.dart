/// ما انتهى إليه نقل بيانات التجربة.
enum TrialTransferOutcome {
  /// نُقلت البيانات وأُضيفت إلى طابور الإرسال.
  transferred,

  /// لا بيانات تجربة تُنقل (لا ملف، أو ملف فارغ).
  nothingToTransfer,

  /// في المدرسة بيانات فعلاً (من جهاز آخر مثلاً): لا يُنقل شيء كي لا تتكرر أو تختلط.
  schoolHasData,
}

class TrialTransferResult {
  const TrialTransferResult(this.outcome, [this.rows = 0]);

  final TrialTransferOutcome outcome;

  /// عدد الصفوف المنقولة.
  final int rows;
}
