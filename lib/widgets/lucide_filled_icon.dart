import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Outline Lucide glyph, or a solid filled mark for selected nav states.
class LucideFilledIcon extends StatelessWidget {
  final LucideFilledGlyph glyph;
  final double size;
  final Color? color;
  final bool filled;

  const LucideFilledIcon({
    super.key,
    required this.glyph,
    this.size = 24,
    this.color,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final resolved =
        color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    if (!filled) {
      return Icon(glyph.outline, size: size, color: resolved);
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FilledLucidePainter(glyph: glyph, color: resolved),
      ),
    );
  }
}

enum LucideFilledGlyph {
  circlePlus(LucideIcons.circlePlus),
  settings(LucideIcons.settings);

  const LucideFilledGlyph(this.outline);
  final IconData outline;
}

class _FilledLucidePainter extends CustomPainter {
  final LucideFilledGlyph glyph;
  final Color color;

  _FilledLucidePainter({required this.glyph, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (glyph) {
      case LucideFilledGlyph.circlePlus:
        _paintCirclePlus(canvas, s, paint);
      case LucideFilledGlyph.settings:
        _paintSettings(canvas, s, paint);
    }
  }

  void _paintCirclePlus(Canvas canvas, double s, Paint paint) {
    final circle = Path()
      ..addOval(Rect.fromCircle(center: Offset(12 * s, 12 * s), radius: 10 * s));
    final plus = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(12 * s, 12 * s), width: 2.4 * s, height: 10 * s),
          Radius.circular(1.1 * s),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(12 * s, 12 * s), width: 10 * s, height: 2.4 * s),
          Radius.circular(1.1 * s),
        ),
      );
    canvas.drawPath(Path.combine(PathOperation.difference, circle, plus), paint);
  }

  void _paintSettings(Canvas canvas, double s, Paint paint) {
    final center = Offset(12 * s, 12 * s);
    final outer = Path();
    const teeth = 8;
    for (var i = 0; i < teeth; i++) {
      final a0 = (i / teeth) * math.pi * 2 - 0.22;
      final a1 = ((i + 0.35) / teeth) * math.pi * 2;
      final a2 = ((i + 0.65) / teeth) * math.pi * 2;
      final a3 = ((i + 1) / teeth) * math.pi * 2 - 0.22;
      final rOuter = 10.2 * s;
      final rInner = 7.6 * s;
      Offset p(double a, double r) =>
          Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a));
      if (i == 0) {
        outer.moveTo(p(a0, rInner).dx, p(a0, rInner).dy);
      }
      outer
        ..lineTo(p(a1, rOuter).dx, p(a1, rOuter).dy)
        ..lineTo(p(a2, rOuter).dx, p(a2, rOuter).dy)
        ..lineTo(p(a3, rInner).dx, p(a3, rInner).dy);
    }
    outer.close();
    final hole = Path()..addOval(Rect.fromCircle(center: center, radius: 3.2 * s));
    canvas.drawPath(Path.combine(PathOperation.difference, outer, hole), paint);
  }

  @override
  bool shouldRepaint(covariant _FilledLucidePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.glyph != glyph;
}
