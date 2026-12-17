import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:school_core/school_core.dart';

import 'pdf_viewer.dart';
import 'providers.dart';

/// تصاميم أوراق المدرسة وطابعات هذا الجهاز.
final Provider<PrintSettingsStore> printSettingsStoreProvider =
    Provider<PrintSettingsStore>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return PrintSettingsStore(runtime.db, runtime.writer);
    });

/// تصميم المدرسة لورقة [kind]، أو `null` لشكلها الأصلي.
Future<PrintLayout?> printLayoutFor(BuildContext context, PrintDocKind kind) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(printSettingsStoreProvider).layout(kind);

/// يعرض ورقة [kind] أو يطبعها: إن عُيِّنت لها طابعة على هذا الجهاز مع «طباعة مباشرة» تُرسل إليها
/// دون معاينة؛ وإلا تُفتح المعاينة وفيها زر الطباعة على طابعتها (إن عُيِّنت) وزر نافذة النظام.
Future<void> presentPrintable(
  BuildContext context, {
  required PrintDocKind kind,
  required Uint8List bytes,
  required String fileName,
  required String title,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final printer = await container
      .read(printSettingsStoreProvider)
      .printer(kind);
  if (printer != null && printer.direct && !kIsWeb) {
    final done = await directPrint(printer, bytes: bytes, fileName: fileName);
    if (done) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(tr('أُرسلت إلى {0}', [printer.name]))),
        );
      }
      return;
    }
  }
  if (!context.mounted) return;
  await container
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: fileName,
        title: title,
        printer: kIsWeb ? null : printer,
      );
}

/// ما تستطيعه هذه المنصة في الطباعة.
class PrintCapabilities {
  const PrintCapabilities({required this.canList, required this.direct});

  /// يعرض النظام طابعاته المثبتة للتطبيق (ويندوز ولينكس وماك).
  final bool canList;

  /// يطبع على طابعة بعينها دون نافذة النظام.
  final bool direct;

  static const PrintCapabilities none = PrintCapabilities(
    canList: false,
    direct: false,
  );
}

/// طابعة مثبتة في نظام هذا الجهاز (بتعريفها).
class InstalledPrinter {
  const InstalledPrinter({
    required this.url,
    required this.name,
    this.isDefault = false,
  });

  final String url;
  final String name;
  final bool isDefault;
}

/// قدرات الطباعة في هذا الجهاز.
final printCapabilitiesProvider = FutureProvider.autoDispose<PrintCapabilities>(
  (ref) async {
    if (kIsWeb) return PrintCapabilities.none;
    try {
      final info = await Printing.info();
      return PrintCapabilities(
        canList: info.canListPrinters,
        direct: info.directPrint,
      );
    } on Object {
      return PrintCapabilities.none;
    }
  },
);

/// طابعات هذا الجهاز كما يعرفها نظامه، أو قائمة فارغة حيث لا تُعرض.
final installedPrintersProvider =
    FutureProvider.autoDispose<List<InstalledPrinter>>((ref) async {
      final caps = await ref.watch(printCapabilitiesProvider.future);
      if (!caps.canList) return const [];
      try {
        return [
          for (final printer in await Printing.listPrinters())
            if (printer.isAvailable)
              InstalledPrinter(
                url: printer.url,
                name: printer.name,
                isDefault: printer.isDefault,
              ),
        ];
      } on Object {
        return const [];
      }
    });
