import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:school_core/school_core.dart' show tr;

import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import 'qr_scanning.dart';

/// مسح الرموز بكاميرا الهاتف الخلفية (Android وiPhone). الكاميرا تبقى شغّالة طوال فتح الشاشة، فلا
/// يُنتظر تشغيلها عند كل مسح.
///
/// تُقرأ **كل أنواع الرموز** (QR والباركود الخطي وغيرهما) في أي مكان من الصورة وبأي اتجاه، ولو كانت
/// مقلوبة. وللرموز الصغيرة: دقة كاميرا عالية، وتقريب تلقائي حين يكون الرمز بعيداً (Android)، وتقريب
/// بإصبعين أو بالشريط، والتركيز بلمس الشاشة، والفلاش للإضاءة الضعيفة.
class MobileScannerSource implements QrCodeSource {
  MobileScannerSource()
    : _controller = MobileScannerController(
        autoStart: false,
        detectionSpeed: DetectionSpeed.normal,
        detectionTimeoutMs: 150,
        cameraResolution: const Size(1920, 1080),
        autoZoom: true,
      );

  final MobileScannerController _controller;

  @override
  Stream<String> get codes => _controller.barcodes.expand(
    (capture) => [
      for (final barcode in capture.barcodes)
        if (barcode.rawValue != null) barcode.rawValue!,
    ],
  );

  @override
  Widget buildPreview(BuildContext context) =>
      ScannerCameraView(controller: _controller);

  @override
  Future<void> start() => _controller.start();

  @override
  Future<void> dispose() => _controller.dispose();
}

/// معاينة الكاميرا مع أدوات تساعد على إيجاد الرمز: إطار يخضرّ لحظة قراءة رمز، والتركيز باللمس،
/// والتقريب بإصبعين وبالشريط، والفلاش، وتبديل الكاميرا.
class ScannerCameraView extends StatefulWidget {
  const ScannerCameraView({required this.controller, super.key});

  final MobileScannerController controller;

  @override
  State<ScannerCameraView> createState() => _ScannerCameraViewState();
}

class _ScannerCameraViewState extends State<ScannerCameraView> {
  double _zoom = 0;
  double _zoomAtStart = 0;
  bool _hit = false;
  Offset? _focus;
  Timer? _hitTimer;
  Timer? _focusTimer;
  StreamSubscription<BarcodeCapture>? _detections;

  MobileScannerController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _detections = _controller.barcodes.listen((capture) {
      if (capture.barcodes.isEmpty || !mounted) return;
      setState(() => _hit = true);
      _hitTimer?.cancel();
      _hitTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _hit = false);
      });
    });
  }

  @override
  void dispose() {
    _hitTimer?.cancel();
    _focusTimer?.cancel();
    unawaited(_detections?.cancel());
    super.dispose();
  }

  Future<void> _setZoom(double value) async {
    final zoom = value.clamp(0.0, 1.0);
    setState(() => _zoom = zoom);
    try {
      await _controller.setZoomScale(zoom);
    } on Object {
      // الكاميرا لم تبدأ بعد أو لا تدعم التقريب.
    }
  }

  Future<void> _focusAt(Offset position, Size size) async {
    setState(() => _focus = position);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focus = null);
    });
    try {
      await _controller.setFocusPoint(
        Offset(position.dx / size.width, position.dy / size.height),
      );
    } on Object {
      // التركيز باللمس غير مدعوم هنا (نسخة الويب).
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, box) {
        final side = math.min(box.maxWidth, box.maxHeight) * 0.7;
        final focus = _focus;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) =>
              unawaited(_focusAt(details.localPosition, box.biggest)),
          onScaleStart: (_) => _zoomAtStart = _zoom,
          onScaleUpdate: (details) {
            if (details.pointerCount < 2) return;
            unawaited(_setZoom(_zoomAtStart + (details.scale - 1) * 0.6));
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              MobileScanner(
                controller: _controller,
                errorBuilder: (context, error) => ClayEmptyView(
                  title: tr('تعذّر تشغيل الكاميرا'),
                  message:
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? tr('اسمح للتطبيق باستعمال الكاميرا من إعدادات الهاتف')
                      : tr(
                          'أغلق التطبيقات التي تستعمل الكاميرا ثم أعد المحاولة',
                        ),
                  icon: ClayIcons.scan,
                ),
              ),
              // إطار إرشادي فقط: الرمز يُقرأ في أي مكان من الصورة.
              Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: _hit ? Colors.greenAccent : Colors.white70,
                      width: _hit ? 5 : 2,
                    ),
                  ),
                ),
              ),
              if (focus != null)
                Positioned(
                  left: focus.dx - 28,
                  top: focus.dy - 28,
                  child: IgnorePointer(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.amberAccent, width: 2),
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                child: IgnorePointer(
                  child: Text(
                    tr(
                      'يُقرأ الرمز في أي مكان من الصورة ولو كان مقلوباً · المس الشاشة للتركيز · قرّب بإصبعين للرمز الصغير',
                    ),
                    textAlign: TextAlign.center,
                    style: text.bodySmall!.copyWith(
                      color: Colors.white,
                      shadows: const [Shadow(blurRadius: 4)],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 4,
                right: 4,
                bottom: 4,
                child: _ScannerToolbar(
                  controller: _controller,
                  zoom: _zoom,
                  onZoom: (value) => unawaited(_setZoom(value)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ScannerToolbar extends StatelessWidget {
  const _ScannerToolbar({
    required this.controller,
    required this.zoom,
    required this.onZoom,
  });

  final MobileScannerController controller;
  final double zoom;
  final ValueChanged<double> onZoom;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(28),
      ),
      child: ValueListenableBuilder<MobileScannerState>(
        valueListenable: controller,
        builder: (context, state, _) {
          final torch = state.torchState;
          return Row(
            children: [
              IconButton(
                tooltip: torch == TorchState.on
                    ? tr('إطفاء الفلاش')
                    : tr('الفلاش'),
                color: Colors.white,
                icon: ClayIcon(
                  torch == TorchState.on
                      ? Icons.flash_on_outlined
                      : Icons.flash_off_outlined,
                ),
                onPressed: torch == TorchState.unavailable
                    ? null
                    : () => unawaited(controller.toggleTorch()),
              ),
              IconButton(
                tooltip: tr('تصغير'),
                color: Colors.white,
                icon: const ClayIcon(Icons.zoom_out_outlined),
                onPressed: () => onZoom(zoom - 0.1),
              ),
              Expanded(
                child: Slider(value: zoom, onChanged: onZoom),
              ),
              IconButton(
                tooltip: tr('تقريب'),
                color: Colors.white,
                icon: const ClayIcon(Icons.zoom_in_outlined),
                onPressed: () => onZoom(zoom + 0.1),
              ),
              IconButton(
                tooltip: tr('تبديل الكاميرا'),
                color: Colors.white,
                icon: const ClayIcon(Icons.cameraswitch_outlined),
                onPressed: () => unawaited(controller.switchCamera()),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// هل يُفعَّل مسح الكاميرا على هذا النظام؟ (Android وiPhone ونسخة الويب على الهاتف؛ على Windows قارئ USB.)
bool get cameraScanningSupported =>
    kIsWeb || Platform.isAndroid || Platform.isIOS;
