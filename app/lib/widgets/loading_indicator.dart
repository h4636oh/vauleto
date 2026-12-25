import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Material 3 Expressive loading indicator: a rounded shape that spins and
/// morphs through soft-burst, cookie, pentagon, pill and sunny forms.
/// [contained] draws it on a tonal circle, as M3 does over content.
class LoadingIndicator extends StatefulWidget {
  final double size;
  final bool contained;
  final Color? color;

  const LoadingIndicator({super.key, this.size = 48, this.contained = false, this.color});

  /// For buttons and thumbnails.
  const LoadingIndicator.small({super.key, this.contained = false, this.color}) : size = 22;

  @override
  State<LoadingIndicator> createState() => _LoadingIndicatorState();
}

class _LoadingIndicatorState extends State<LoadingIndicator> with SingleTickerProviderStateMixin {
  // One full cycle visits every shape once.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _shapes.length * 650),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.color ?? (widget.contained ? cs.onPrimaryContainer : cs.primary);
    return Semantics(
      label: 'Loading',
      child: SizedBox.square(
        dimension: widget.size,
        child: DecoratedBox(
          decoration: widget.contained
              ? BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle)
              : const BoxDecoration(),
          child: Padding(
            padding: EdgeInsets.all(widget.size * (widget.contained ? 0.2 : 0.08)),
            child: RepaintBoundary(
              child: CustomPaint(painter: _ShapePainter(_c, color)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Polar shapes: lobes and how deep they are.
const _shapes = [
  (10, 0.10), // soft burst
  (9, 0.07), // cookie
  (5, 0.10), // pentagon
  (2, 0.16), // pill
  (12, 0.05), // sunny
  (4, 0.12), // four-leaf cookie
];

class _ShapePainter extends CustomPainter {
  final Animation<double> t;
  final Color color;
  _ShapePainter(this.t, this.color) : super(repaint: t);

  static const _points = 120;

  double _radius((int, double) shape, double theta) {
    final (lobes, depth) = shape;
    return (1 + depth * math.cos(lobes * theta)) / (1 + depth);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = _shapes.length;
    final phase = t.value * n;
    final i = phase.floor() % n;
    final local = phase - phase.floor();
    // Hold each shape briefly, then morph quickly with a springy ease.
    final morph = Curves.easeInOutBack.transform(((local - 0.35) / 0.65).clamp(0.0, 1.0)).clamp(-0.08, 1.08);
    final a = _shapes[i];
    final b = _shapes[(i + 1) % n];

    // Continuous spin that speeds up while morphing.
    final spin = t.value * 2 * math.pi * 3 + morph * math.pi / 2;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;

    final path = Path();
    for (var k = 0; k <= _points; k++) {
      final theta = k / _points * 2 * math.pi;
      final rad = r * (_radius(a, theta) * (1 - morph) + _radius(b, theta) * morph);
      final p = c + Offset(math.cos(theta + spin), math.sin(theta + spin)) * rad;
      k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(_ShapePainter old) => old.color != color;
}
