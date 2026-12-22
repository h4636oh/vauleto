import 'package:flutter/material.dart';

/// Brand mark: coral vault-door ring with a keyhole on a cream disc.
/// Geometry mirrors android/app/src/main/res/drawable/ic_vaulet_wallet_fg.xml.
class VauletAppIcon extends StatelessWidget {
  final double size;

  /// Overrides the coral mark colour (e.g. for monochrome contexts).
  final Color? color;

  static const Color coral = Color(0xFFFA6E5A);
  static const Color cream = Color(0xFFFCEDDA);

  const VauletAppIcon({
    super.key,
    this.size = 24.0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _VauletMarkPainter(mark: color ?? coral, background: cream),
      ),
    );
  }
}

class _VauletMarkPainter extends CustomPainter {
  final Color mark;
  final Color background;

  _VauletMarkPainter({required this.mark, required this.background});

  @override
  void paint(Canvas canvas, Size size) {
    // Work in the adaptive-icon 108 viewport, cropped to the visible 18..90 region.
    final s = size.width / 72;
    double f(double v) => (v - 18) * s;
    final c = Offset(f(54), f(54));

    canvas.drawCircle(c, size.width / 2, Paint()..color = background);

    final markPaint = Paint()..color = mark;
    canvas.drawCircle(c, 30 * s, markPaint);
    canvas.drawCircle(c, 22 * s, Paint()..color = background);

    canvas.drawCircle(Offset(f(54), f(49)), 7 * s, markPaint);
    final stem = Path()
      ..moveTo(f(52.4), f(54))
      ..lineTo(f(55.6), f(54))
      ..lineTo(f(58), f(67.3))
      ..lineTo(f(50), f(67.3))
      ..close();
    canvas.drawPath(stem, markPaint);
  }

  @override
  bool shouldRepaint(_VauletMarkPainter old) =>
      old.mark != mark || old.background != background;
}
