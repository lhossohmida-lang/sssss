import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart' show tr;
import 'package:school_ui/school_ui.dart';

String _permanent(String message) => tr(
  '{0}\nيُمحى السجل نهائياً. يمكن التراجع عنه من زر التراجع مباشرة بعد الحذف.',
  [message],
);

/// تأكيد الحذف النهائي (R27): لا يُنفَّذ شيء قبل «حذف نهائي».
Future<bool> confirmPermanentDelete(
  BuildContext context, {
  required String title,
  required String message,
}) => showClayConfirm(
  context,
  title: title,
  message: _permanent(message),
  confirmLabel: tr('حذف نهائي'),
  danger: true,
);

/// حذف سجل مال نهائياً (دفع تلميذ أو أستاذ): بكلمة السر.
Future<bool> confirmPaymentDelete(
  BuildContext context, {
  required String title,
  required String message,
}) => confirmWithPassword(
  context,
  title: title,
  message: _permanent(message),
  confirmLabel: tr('حذف نهائي'),
);
