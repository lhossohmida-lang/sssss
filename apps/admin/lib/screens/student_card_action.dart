import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// بيانات بطاقة التلميذ من ملفه: اسم المدرسة وشعارها من الإعدادات وصورته
/// المحلية إن وُجدت.
Future<StudentCardData> studentCardData(
  WidgetRef ref,
  StudentProfile profile,
) async {
  final settings = await ref.read(settingsServiceProvider).load();
  // نسخة الويب بلا ملفات محلية: البطاقة دون الشعار والصورة.
  final logoFile = kIsWeb
      ? null
      : await ref.read(logoServiceProvider).resolve();
  final photoPath = profile.student.photoLocalPath;
  final photoFile = kIsWeb || photoPath == null || photoPath.isEmpty
      ? null
      : File(photoPath);
  return StudentCardData(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    studentName: profile.fullName,
    qrCode: profile.student.qrCode,
    levelName: profile.levelName,
    // تلميذ بلا وليّ: لا سطر هاتف في بطاقته.
    parentPhone: profile.student.parentPhone.isEmpty
        ? null
        : profile.student.parentPhone,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
    photo: photoFile != null && photoFile.existsSync()
        ? await photoFile.readAsBytes()
        : null,
  );
}

/// يبني بطاقة التلميذ PDF ويعرضها للمعاينة والطباعة والمشاركة.
Future<void> showStudentCard(
  BuildContext context,
  WidgetRef ref,
  StudentProfile profile,
) async {
  final data = await studentCardData(ref, profile);
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await StudentCard.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  );
  if (!context.mounted) return;
  await ref
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'student-card-${profile.student.id}.pdf',
        title: tr('بطاقة {0}', [profile.fullName]),
      );
}

/// بطاقة التلميذ [studentId] من ملفه الحالي (بعد التسجيل مثلاً)؛ لا شيء إن لم يوجد.
Future<void> showStudentCardOf(
  BuildContext context,
  WidgetRef ref,
  String studentId,
) async {
  final now = DateTime.now();
  final profile = await ref
      .read(studentServiceProvider)
      .load(
        studentId,
        month:
            '${now.year.toString().padLeft(4, '0')}-'
            '${now.month.toString().padLeft(2, '0')}',
      );
  if (profile == null || !context.mounted) return;
  await showStudentCard(context, ref, profile);
}

/// بعد تسجيل تلميذ بلا وليّ ولا هاتف: لا حساب له ولا رسائل، فيدخل ببطاقته. تُعرض طباعتها الآن،
/// وتبقى في ملفه («بطاقة التلميذ PDF») لمن أجّلها.
Future<void> offerNoGuardianCard(
  BuildContext context,
  WidgetRef ref,
  StudentRow student,
) async {
  final print = await showClayConfirm(
    context,
    title: tr('سُجّل دون حساب'),
    message: tr(
      'سُجّل {0} دون وليّ ولا حساب، فلا تصله رسائل. يدخل ببطاقته: رمز QR يُمسح عند الدخول. تجدها أيضاً في ملفه.',
      ['${student.firstName} ${student.lastName}'],
    ),
    confirmLabel: tr('طباعة البطاقة'),
    cancelLabel: tr('لاحقاً'),
  );
  if (!print || !context.mounted) return;
  await showStudentCardOf(context, ref, student.id);
}
