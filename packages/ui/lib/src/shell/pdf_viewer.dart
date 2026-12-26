import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:school_core/school_core.dart'
    show PrinterChoice, safeFileName, tr;

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_navigation.dart';
import '../theme/clay_tokens.dart';

/// يعرض ملف PDF بمعاينة وطباعة ومشاركة. التطبيق الحقيقي معاينة المنصة
/// (`printing`)، وتُستبدل في الاختبارات بنسخة تسجّل ما عُرض.
abstract interface class PdfPresenter {
  /// يعرض [bytes] باسم ملف [fileName] (للمشاركة والحفظ). [printer] طابعة هذا النوع على الجهاز:
  /// يظهر زر يطبع عليها مباشرة.
  Future<void> show(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
    required String title,
    PrinterChoice? printer,
  });
}

/// يطبع [bytes] على [printer] دون نافذة النظام. يعيد `false` إن لم يطبع (منصة لا تطبع مباشرة،
/// أو طابعة غير متاحة).
Future<bool> directPrint(
  PrinterChoice printer, {
  required Uint8List bytes,
  required String fileName,
}) async {
  try {
    final info = await Printing.info();
    if (!info.directPrint) return false;
    return await Printing.directPrintPdf(
      printer: Printer(url: printer.url, name: printer.name),
      name: fileName,
      onLayout: (_) async => bytes,
    );
  } on Object {
    return false;
  }
}

/// المعاينة الحقيقية: صفحة فيها صورة الملف وأزرار الطباعة والمشاركة.
///
/// في الويب تُرسم المعاينة بـpdf.js، وقد يتأخر أو يتعذّر ذلك في بعض المتصفحات
/// (Safari في iPhone): فيظهر زر «فتح الملف» في الشريط دائماً، ويُعرض بعد ثوانٍ من
/// الانتظار شرحٌ وزرٌّ يفتح الملف في عارض المتصفح نفسه.
class PrintingPdfPresenter implements PdfPresenter {
  const PrintingPdfPresenter();

  @override
  Future<void> show(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
    required String title,
    PrinterChoice? printer,
  }) {
    // المشاركة تكتب الملف باسمه في مجلد مؤقت، والاسم قد يكون من شخص آخر.
    final safeName = safeFileName(fileName, fallback: 'document.pdf');
    // نسخة للفتح: معاينة الويب تنقل الأصل إلى عامل pdf.js.
    final copy = Uint8List.fromList(bytes);
    Future<void> open() async {
      await Printing.sharePdf(bytes: copy, filename: safeName);
    }

    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: ClayAppBar(
            title: title,
            showBack: true,
            actions: [
              if (printer != null && !kIsWeb)
                Builder(
                  builder: (context) => IconButton(
                    tooltip: tr('طباعة على {0}', [printer.name]),
                    icon: const ClayIcon(Icons.print_outlined),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final done = await directPrint(
                        printer,
                        bytes: bytes,
                        fileName: safeName,
                      );
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            done
                                ? tr('أُرسلت إلى {0}', [printer.name])
                                : tr(
                                    'تعذّرت الطباعة على {0}: تأكد أنها متصلة، أو اطبع من زر الطباعة أسفل الصفحة',
                                    [printer.name],
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (kIsWeb)
                IconButton(
                  tooltip: tr('فتح الملف'),
                  icon: const ClayIcon(Icons.open_in_new_outlined),
                  onPressed: () => unawaited(open()),
                ),
            ],
          ),
          body: PdfPreview(
            build: (_) async => bytes,
            pdfFileName: safeName,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            allowSharing: true,
            allowPrinting: true,
            loadingWidget: kIsWeb ? PdfLoadingFallback(onOpen: open) : null,
            onError: (context, _) => PdfLoadingFallback(
              onOpen: open,
              delay: Duration.zero,
              message: tr(
                'تعذّر عرض المعاينة هنا. افتح الملف لتراه وتطبعه أو تحفظه.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// ما يظهر مكان المعاينة وهي تُحمَّل: مؤشر انتظار، ثم بعد [delay] شرح وزر
/// «فتح الملف» (عارض PDF في المتصفح أو تنزيله).
class PdfLoadingFallback extends StatefulWidget {
  const PdfLoadingFallback({
    required this.onOpen,
    this.delay = const Duration(seconds: 6),
    this.message =
        'المعاينة تتأخر في هذا المتصفح. افتح الملف لتراه وتطبعه أو تحفظه.',
    super.key,
  });

  final Future<void> Function() onOpen;
  final Duration delay;
  final String message;

  @override
  State<PdfLoadingFallback> createState() => _PdfLoadingFallbackState();
}

class _PdfLoadingFallbackState extends State<PdfLoadingFallback> {
  Timer? _timer;
  late bool _slow = widget.delay == Duration.zero;

  @override
  void initState() {
    super.initState();
    if (!_slow) {
      _timer = Timer(widget.delay, () {
        if (mounted) setState(() => _slow = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ClaySpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_slow) const CircularProgressIndicator(),
            if (_slow) ...[
              Text(tr(widget.message), textAlign: TextAlign.center),
              const SizedBox(height: ClaySpacing.lg),
              ClayButton(
                label: tr('فتح الملف'),
                icon: Icons.open_in_new_outlined,
                onPressed: () => unawaited(widget.onOpen()),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final Provider<PdfPresenter> pdfPresenterProvider = Provider<PdfPresenter>(
  (ref) => const PrintingPdfPresenter(),
);
