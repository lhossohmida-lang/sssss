import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// R11: بعد كل دفعة تلميذ (من أي مكان: خانة الشبكة، بطاقة التلميذ، تلميذ جديد بدفعة، ملفه، التسجيل،
/// الدفع للحاضرين) يظهر زر «طباعة الوصل». يفتح معاينة الوصل (R13)، ومنها يُطبع أو يُشارك.
///
/// [context] سياق الصفحة (لا نافذة أُغلقت): منه تُفتح المعاينة بعد الضغط.
void announcePayments(
  BuildContext context,
  List<PaymentRow> payments, {
  String? message,
}) {
  if (payments.isEmpty || !context.mounted) return;
  // سياق يبقى بعد إغلاق النافذة أو الانتقال من الصفحة: طبقة الموجِّه الجذري.
  final durable =
      Navigator.maybeOf(context, rootNavigator: true)?.overlay?.context ??
      context;
  final total = payments.fold<int>(0, (sum, p) => sum + p.amount);
  final text =
      message ??
      (payments.length == 1
          ? tr('سُجّلت الدفعة {0} (وصل {1})', [
              Money.format(total),
              payments.single.receiptNumber,
            ])
          : tr('سُجّلت {0} دفعات بمجموع {1}', [
              payments.length,
              Money.format(total),
            ]));
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 12),
        showCloseIcon: true,
        action: SnackBarAction(
          label: tr('طباعة الوصل'),
          onPressed: () => unawaited(
            printReceipts(durable, [for (final p in payments) p.id]),
          ),
        ),
      ),
    );
}

/// يبني وصل [paymentIds] (صفحة لكل دفعة) ويفتح معاينته، ومنها الطباعة (R13).
Future<void> printReceipts(
  BuildContext context,
  List<String> paymentIds,
) async {
  if (!context.mounted || paymentIds.isEmpty) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final payments = container.read(paymentServiceProvider);
  final settings = await container.read(settingsServiceProvider).load();
  final logoFile = await container.read(logoServiceProvider).resolve();
  final logo = logoFile == null ? null : await logoFile.readAsBytes();
  final receipts = <ReceiptData>[];
  for (final id in paymentIds) {
    final detail = await payments.detail(id);
    if (detail == null) continue;
    final payment = detail.payment;
    receipts.add(
      ReceiptData(
        schoolName: settings.schoolName.isEmpty
            ? 'المدرسة'
            : settings.schoolName,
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
        logo: logo,
      ),
    );
  }
  if (receipts.isEmpty || !context.mounted) return;
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await ReceiptPdf.buildAll(
    receipts,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
    layout: await container
        .read(printSettingsStoreProvider)
        .layout(PrintDocKind.studentReceipt),
  );
  if (!context.mounted) return;
  final first = receipts.first.receiptNumber;
  await presentPrintable(
    context,
    kind: PrintDocKind.studentReceipt,
    bytes: bytes,
    fileName: receipts.length == 1
        ? 'receipt-$first.pdf'
        : 'receipts-$first.pdf',
    title: receipts.length == 1 ? tr('وصل {0}', [first]) : tr('الوصولات'),
  );
}
