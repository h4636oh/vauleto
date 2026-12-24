import 'package:flutter/material.dart';

part 'vauleto_mark_geometry.dart';

/// Brand mark: three 60° bands and a detached top-right corner forming a
/// triangle around a small opening; cream fill with a coral outline
/// (lighter on the corner), optically centred, with no tile behind it. Geometry is shared with
/// android/app/src/main/res/drawable/ic_vauleto_wallet_fg.xml.
class VauletoAppIcon extends StatelessWidget {
  final double size;

  /// Overrides the outline colour; the fill becomes a light tint of it
  /// (e.g. for monochrome contexts).
  final Color? color;

  /// Draws the dark launcher tile behind the mark.
  final bool tile;

  static const Color coral = Color(0xFFFA6E5A);
  static const Color cream = Color(0xFFFCEDDA);
  static const Color night = Color(0xFF121212);

  const VauletoAppIcon({
    super.key,
    this.size = 24.0,
    this.color,
    this.tile = false,
  });

  @override
  Widget build(BuildContext context) {
    final line = color ?? coral;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _VauletoMarkPainter(
          line: line,
          fill: color == null ? cream : line.withValues(alpha: 0.35),
          tile: tile,
        ),
      ),
    );
  }
}

class _VauletoMarkPainter extends CustomPainter {
  final Color line;
  final Color fill;
  final bool tile;

  _VauletoMarkPainter({required this.line, required this.fill, required this.tile});

  @override
  void paint(Canvas canvas, Size size) {
    if (tile) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.width * 0.22)),
        Paint()..color = VauletoAppIcon.night,
      );
    }

    // Tiled: show the launcher's visible 72-unit window; bare: fit the circle
    // that holds the whole mark. Either way the triangle stays centred.
    final double span = tile ? 72 : _markRadius * 2;
    final double scale = size.width / span;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-_triangleCentre.dx, -_triangleCentre.dy);

    final fillPaint = Paint()..color = fill;
    final linePaint = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    for (var i = 0; i < _pieces.length; i++) {
      final path = Path()..addPolygon(_pieces[i], true);
      canvas.drawPath(path, fillPaint);
      // The detached corner (last piece) has a lighter outline than the bands.
      linePaint.strokeWidth = i == _pieces.length - 1 ? _cornerOutlineWidth : _outlineWidth;
      canvas.drawPath(path, linePaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VauletoMarkPainter old) =>
      old.line != line || old.fill != fill || old.tile != tile;
}
