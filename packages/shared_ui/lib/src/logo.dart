import 'package:flutter/material.dart';

import 'theme.dart';

/// Original ZENIQ Drive logo: a rounded drive tile with a lightning "Z".
class ZeniqLogo extends StatelessWidget {
  const ZeniqLogo({
    super.key,
    this.size = 72,
    this.showWordmark = false,
    this.onDark,
  });

  final double size;
  final bool showWordmark;

  /// Forces the dark or light variant. When null the theme brightness is used.
  final bool? onDark;

  @override
  Widget build(BuildContext context) {
    final dark = onDark ?? Theme.of(context).brightness == Brightness.dark;
    final tile = _LogoMark(size: size, dark: dark);
    if (!showWordmark) return tile;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        tile,
        SizedBox(width: size * 0.22),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ZENIQ',
              style: TextStyle(
                fontSize: size * 0.34,
                fontWeight: FontWeight.w800,
                letterSpacing: size * 0.06,
                height: 1.0,
                color: dark ? ZeniqColors.white : ZeniqColors.black,
              ),
            ),
            Text(
              'DRIVE',
              style: TextStyle(
                fontSize: size * 0.22,
                fontWeight: FontWeight.w500,
                letterSpacing: size * 0.14,
                height: 1.3,
                color: dark
                    ? ZeniqColors.darkTextSecondary
                    : ZeniqColors.lightTextSecondary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LogoMark extends StatelessWidget {
  const _LogoMark({required this.size, required this.dark});

  final double size;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFFFFFFFF), Color(0xFFCFCFD6)]
              : const [Color(0xFF1C1C1E), Color(0xFF000000)],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.45 : 0.18),
            blurRadius: size * 0.2,
            offset: Offset(0, size * 0.06),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _ZPainter(color: dark ? ZeniqColors.black : ZeniqColors.white),
      ),
    );
  }
}

class _ZPainter extends CustomPainter {
  _ZPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.105
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Stylised "Z" made of three strokes with a speed cut.
    final top = Offset(w * 0.27, h * 0.31);
    final topRight = Offset(w * 0.73, h * 0.31);
    final bottomLeft = Offset(w * 0.27, h * 0.63);
    final bottomRight = Offset(w * 0.73, h * 0.63);
    final path = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(topRight.dx, topRight.dy)
      ..lineTo(bottomLeft.dx, bottomLeft.dy)
      ..lineTo(bottomRight.dx, bottomRight.dy);
    canvas.drawPath(path, stroke);

    // Drive indicator dot, like an activity LED.
    final dot = Paint()..color = color;
    canvas.drawCircle(Offset(w * 0.738, h * 0.745), w * 0.045, dot);
  }

  @override
  bool shouldRepaint(covariant _ZPainter oldDelegate) =>
      oldDelegate.color != color;
}
