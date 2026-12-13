import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';

/// مصدر رموز QR ممسوحة: كاميرا الهاتف، أو قارئ USB، أو مسح هاتف بعيد.
///
/// تُمرَّر النصوص الخام كما قُرئت، ويعالجها `ScanService`. المصدر الحقيقي
/// يعتمد على عتاد لا يوجد في الاختبارات، فيُستبدل فيها بنسخة وهمية.
abstract interface class QrCodeSource {
  /// الرموز المقروءة بترتيب وصولها.
  Stream<String> get codes;

  /// معاينة تُعرض في الشاشة (كاميرا حية)، أو عنصر فارغ إن لم يكن للمصدر.
  Widget buildPreview(BuildContext context);

  /// يبدأ القراءة.
  Future<void> start();

  /// يوقف القراءة ويحرّر العتاد.
  Future<void> dispose();
}

/// مصنع كاميرا المسح؛ فارغ حيث لا كاميرا مسح (Windows)، ويضبطه تطبيق
/// الإدارة على Android.
final Provider<QrCodeSource Function()?> qrCameraFactoryProvider =
    Provider<QrCodeSource Function()?>((ref) => null);

/// تغذية المسح الراجعة: اهتزاز وصوت يميّزان النجاح من التنبيه من الخطأ.
abstract interface class ScanFeedback {
  Future<void> success();
  Future<void> warning();
  Future<void> failure();
}

/// تغذية الجهاز: اهتزاز خفيف عند النجاح، وأقوى عند الخطأ، مع صوت النظام.
class SystemScanFeedback implements ScanFeedback {
  const SystemScanFeedback();

  @override
  Future<void> success() async {
    await SystemSound.play(SystemSoundType.click);
    await HapticFeedback.lightImpact();
  }

  @override
  Future<void> warning() async {
    await SystemSound.play(SystemSoundType.alert);
    await HapticFeedback.mediumImpact();
  }

  @override
  Future<void> failure() async {
    await SystemSound.play(SystemSoundType.alert);
    await HapticFeedback.heavyImpact();
  }
}

final Provider<ScanFeedback> scanFeedbackProvider = Provider<ScanFeedback>(
  (ref) => const SystemScanFeedback(),
);

/// كيف تُعرض نتيجة مسح: العنوان والتفاصيل ولون الحالة وأيقونتها.
class ScanPresentation {
  const ScanPresentation({
    required this.headline,
    required this.detail,
    required this.tone,
    required this.icon,
  });

  final String headline;
  final String detail;
  final ClayTone tone;
  final IconData icon;

  /// هل يُعدّ نجاحاً (صوت التأكيد)؟
  bool get isSuccess => tone == ClayTone.success;

  /// هل هو خطأ (رمز مجهول أو لا حصة)؟
  bool get isFailure => tone == ClayTone.danger;

  /// ينفّذ التغذية الراجعة المناسبة.
  Future<void> play(ScanFeedback feedback) => isSuccess
      ? feedback.success()
      : isFailure
      ? feedback.failure()
      : feedback.warning();

  /// عرض نتيجة [result]. تُهمل `repeated` (قراءة مزدوجة) فلا تُعرض.
  static ScanPresentation? of(ScanResult result) {
    final className = result.className;
    final group = className != null
        ? [
            if (result.subjectName != null)
              '${result.subjectName} — $className'
            else
              className,
            if (result.roomName != null) result.roomName!,
          ].join(' · ')
        : [
            if (result.groupNumber != null)
              tr('الفوج {0}', [result.groupNumber]),
            if (result.subjectName != null) result.subjectName!,
            if (result.roomName != null) result.roomName!,
          ].join(' · ');
    final late = result.lateMinutes > 0
        ? tr('متأخر {0} د', [result.lateMinutes])
        : tr('في الوقت');
    // تأخر تلميذ القسم يُخزَّن ويُعرض (تقارير التأخر)؛ تأخر الأفواج لا يُحسب للتلميذ.
    final studentLate = className != null && result.lateMinutes > 0
        ? tr('متأخر {0} د', [result.lateMinutes])
        : null;
    final attended = className != null ? tr('حضر في {0}', [group]) : group;
    final visited = result.attendedGroupNumber;
    if (visited != null) {
      final dues = result.outcome == ScanOutcome.studentDues;
      return ScanPresentation(
        headline: result.outcome == ScanOutcome.studentAlreadyPresent
            ? tr('حضوره مسجَّل مسبقاً')
            : dues
            ? tr('حاضر في فوج آخر — عليه مستحقات')
            : tr('حاضر في فوج آخر'),
        detail: tr('حضر مع الفوج {0} وسُجّل في فوجه\n{1}', [visited, group]),
        tone: result.outcome == ScanOutcome.studentAlreadyPresent
            ? ClayTone.info
            : dues
            ? ClayTone.warning
            : ClayTone.success,
        icon: dues ? ClayIcons.dues : ClayIcons.check,
      );
    }
    return switch (result.outcome) {
      ScanOutcome.repeated => null,
      ScanOutcome.studentOk => ScanPresentation(
        headline: tr('حاضر'),
        detail: studentLate == null ? attended : '$attended\n$studentLate',
        tone: ClayTone.success,
        icon: ClayIcons.check,
      ),
      ScanOutcome.studentDues => ScanPresentation(
        headline: tr('حاضر — عليه مستحقات'),
        detail: group.isEmpty
            ? tr('يُنبَّه وليّه لتسوية المستحقات')
            : tr('{0}\nيُنبَّه وليّه لتسوية المستحقات', [attended]),
        tone: ClayTone.warning,
        icon: ClayIcons.dues,
      ),
      ScanOutcome.studentNoSession => ScanPresentation(
        headline: tr('لا حصة له الآن'),
        detail: tr('لم يُسجَّل حضوره'),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
      ScanOutcome.studentAlreadyPresent => ScanPresentation(
        headline: tr('حضوره مسجَّل مسبقاً'),
        detail: group,
        tone: ClayTone.info,
        icon: ClayIcons.check,
      ),
      ScanOutcome.teacherIn => ScanPresentation(
        headline: tr('دخول الأستاذ'),
        detail: group.isEmpty ? late : '$group\n$late',
        tone: ClayTone.success,
        icon: ClayIcons.teachers,
      ),
      ScanOutcome.teacherOut => ScanPresentation(
        headline: tr('خروج الأستاذ'),
        detail: group,
        tone: ClayTone.info,
        icon: ClayIcons.teachers,
      ),
      ScanOutcome.teacherGeneralIn => ScanPresentation(
        headline: tr('دخول عام للأستاذ'),
        detail: tr('لا حصة له الآن'),
        tone: ClayTone.warning,
        icon: ClayIcons.teachers,
      ),
      ScanOutcome.workerIn => ScanPresentation(
        headline: tr('دخول العامل'),
        detail: late,
        tone: ClayTone.success,
        icon: ClayIcons.workers,
      ),
      ScanOutcome.workerOut => ScanPresentation(
        headline: tr('خروج العامل'),
        detail: result.workedMinutes == null
            ? ''
            : tr('مدة العمل: {0}', [trDuration(result.workedMinutes!)]),
        tone: ClayTone.info,
        icon: ClayIcons.workers,
      ),
      ScanOutcome.guestOk => ScanPresentation(
        headline: tr('ضيف — حاضر'),
        detail: group,
        tone: ClayTone.success,
        icon: ClayIcons.check,
      ),
      ScanOutcome.guestDues => ScanPresentation(
        headline: tr('ضيف — لم يدفع ثمن الحصة'),
        detail: group.isEmpty
            ? tr('يُسدَّد ثمن الحصة عند الإدارة')
            : tr('{0}\nيُسدَّد ثمن الحصة عند الإدارة', [group]),
        tone: ClayTone.warning,
        icon: ClayIcons.dues,
      ),
      ScanOutcome.guestUsed => ScanPresentation(
        headline: tr('التذكرة استُعملت من قبل'),
        detail: group.isEmpty
            ? tr('تُستعمل مرة واحدة فقط')
            : tr('{0}\nتُستعمل مرة واحدة فقط', [group]),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
      ScanOutcome.guestInvalid => ScanPresentation(
        headline: tr('التذكرة لا تصلح الآن'),
        detail: group.isEmpty
            ? tr('ليست في وقت حصتها')
            : tr('{0}\nليست في وقت حصتها', [group]),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
      ScanOutcome.unknown => ScanPresentation(
        headline: tr('رمز غير معروف'),
        detail: tr('ليس من رموز المدرسة'),
        tone: ClayTone.danger,
        icon: ClayIcons.close,
      ),
    };
  }
}
