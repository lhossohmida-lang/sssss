import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import 'print_router.dart';
import 'providers.dart';

/// «2026-11-14 10:30» من وقت بالمللي ثانية (بالتوقيت المحلي).
String paymentDateText(int millis) {
  final t = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toLocal();
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '${DateKey.of(t)} $hh:$mm';
}

/// بيانات الوصل من الدفعة: اسم المدرسة وعنوانها وهاتفها وشعارها من الإعدادات.
Future<ReceiptData> receiptData(WidgetRef ref, PaymentDetail detail) async {
  final settings = await ref.read(settingsServiceProvider).load();
  final logoFile = await ref.read(logoServiceProvider).resolve();
  final payment = detail.payment;
  return ReceiptData(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    schoolAddress: settings.schoolAddress,
    schoolPhone: settings.schoolPhone,
    receiptNumber: payment.receiptNumber,
    dateText: paymentDateText(payment.createdAt),
    studentName: detail.item.studentName,
    description: detail.item.description,
    amount: payment.amount,
    remaining: detail.remaining,
    receivedByName: detail.receivedByName,
    startDate: payment.startDate,
    note: payment.note,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
  );
}

/// يبني الوصل PDF بمقاس A5 ويعرضه للمعاينة والطباعة والمشاركة.
Future<void> showReceipt(
  BuildContext context,
  WidgetRef ref,
  PaymentDetail detail,
) async {
  final data = await receiptData(ref, detail);
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  if (!context.mounted) return;
  final layout = await printLayoutFor(context, PrintDocKind.studentReceipt);
  final bytes = await ReceiptPdf.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
    layout: layout,
  );
  if (!context.mounted) return;
  await presentPrintable(
    context,
    kind: PrintDocKind.studentReceipt,
    bytes: bytes,
    fileName: 'receipt-${detail.payment.receiptNumber}.pdf',
    title: tr('وصل {0}', [detail.payment.receiptNumber]),
  );
}

/// وصل دفعة من حقوق فعالية (بشكل وصل رسوم التلاميذ نفسه): يُعرض للمعاينة، ومنها يُطبع أو يُشارك.
/// للإدارة بعد الدفع ومن قائمة الدفعات، وللوليّ من «حقوق الفعاليات».
Future<void> showEventReceipt(
  BuildContext context,
  String receiptNumber,
) async {
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final runtime = container.read(runtimeProvider);
  final info = await EventParticipantService(
    runtime.db,
    runtime.writer,
  ).receiptOf(receiptNumber);
  if (info == null) return;
  final settings = await container.read(settingsServiceProvider).load();
  final logoFile = await container.read(logoServiceProvider).resolve();
  final payment = info.payment;
  final receivedBy = await container
      .read(payoutServiceProvider)
      .userName(payment.paidBy);
  final data = ReceiptData(
    schoolName: settings.schoolName.isEmpty ? 'المدرسة' : settings.schoolName,
    schoolAddress: settings.schoolAddress,
    schoolPhone: settings.schoolPhone,
    receiptNumber: payment.receiptNumber,
    dateText: paymentDateText(payment.paidAt),
    studentName: info.studentName,
    description: 'حقوق الفعالية «${info.eventTitle}» (${info.eventDate})',
    amount: payment.amount,
    remaining: info.remainingAfter,
    receivedByName: receivedBy,
    note: payment.note,
    logo: logoFile == null ? null : await logoFile.readAsBytes(),
  );
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await ReceiptPdf.build(
    data,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
    layout: await container
        .read(printSettingsStoreProvider)
        .layout(PrintDocKind.studentReceipt),
  );
  if (!context.mounted) return;
  await presentPrintable(
    context,
    kind: PrintDocKind.studentReceipt,
    bytes: bytes,
    fileName: 'event-receipt-${payment.receiptNumber}.pdf',
    title: tr('وصل {0}', [payment.receiptNumber]),
  );
}
