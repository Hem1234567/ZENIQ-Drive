import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

/// Full-screen QR scanner. Pops with the raw QR text when a code is found.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  late final MobileScannerController _controller;
  bool _handled = false;
  bool _torchOn = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.noDuplicates,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(raw);
        return;
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {
      // Torch may be unavailable on some devices.
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan QR code'),
        actions: [
          IconButton(
            tooltip: _torchOn ? 'Turn off light' : 'Turn on light',
            onPressed: _toggleTorch,
            icon: Icon(
              _torchOn
                  ? Icons.flashlight_off_rounded
                  : Icons.flashlight_on_rounded,
            ),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          // Dim overlay with a clear square window.
          IgnorePointer(child: CustomPaint(painter: _ScanOverlayPainter())),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ZeniqLogo(size: 34, onDark: true),
                  const SizedBox(height: 10),
                  const Text(
                    'Point the camera at the QR code on your computer',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Windows app: Connection > Pair new device',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: dark ? 0.7 : 0.8),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width < size.height
        ? size.width * 0.72
        : size.height * 0.55;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.42),
      width: side,
      height: side,
    );
    final overlay = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(24)))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      overlay,
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(24)),
      border,
    );
    // Corner accents.
    final accent = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    const len = 26.0;
    final r = rect;
    canvas.drawLine(
      r.topLeft + const Offset(0, 18),
      r.topLeft + const Offset(0, len),
      accent,
    );
    canvas.drawLine(
      r.topLeft + const Offset(18, 0),
      r.topLeft + const Offset(len, 0),
      accent,
    );
    canvas.drawLine(
      r.topRight + const Offset(0, 18),
      r.topRight + const Offset(0, len),
      accent,
    );
    canvas.drawLine(
      r.topRight + const Offset(-18, 0),
      r.topRight + const Offset(-len, 0),
      accent,
    );
    canvas.drawLine(
      r.bottomLeft + const Offset(0, -18),
      r.bottomLeft + const Offset(0, -len),
      accent,
    );
    canvas.drawLine(
      r.bottomLeft + const Offset(18, 0),
      r.bottomLeft + const Offset(len, 0),
      accent,
    );
    canvas.drawLine(
      r.bottomRight + const Offset(0, -18),
      r.bottomRight + const Offset(0, -len),
      accent,
    );
    canvas.drawLine(
      r.bottomRight + const Offset(-18, 0),
      r.bottomRight + const Offset(-len, 0),
      accent,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
