import 'package:flutter/material.dart';
import 'package:school_ui/school_ui.dart';

/// تأكيد الحذف النهائي (R27): لا يُنفَّذ شيء قبل «حذف نهائي».
Future<bool> confirmPermanentDelete(
  BuildContext context, {
  required String title,
  required String message,
}) => showClayConfirm(
  context,
  title: title,
  message:
      '$message\nيُمحى السجل نهائياً. يمكن التراجع عنه من زر التراجع مباشرة بعد الحذف.',
  confirmLabel: 'حذف نهائي',
  danger: true,
);
