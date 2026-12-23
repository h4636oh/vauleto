import 'package:flutter/material.dart';

part 'vaulet_mark_geometry.dart';

/// Brand mark: three 60° bands around a triangular opening, in one tone,
/// optically centred on the triangle. Geometry is shared with
/// android/app/src/main/res/drawable/ic_vaulet_wallet_fg.xml.
class VauletAppIcon extends StatelessWidget {
  final double size;

  /// Overrides the mark colour (e.g. for monochrome contexts).
  final Color? color;

  /// Draws the dark launcher tile behind the mark.
  final bool tile;

  static const Color coral = Color(0xFFFA6E5A);
  static const Color night = Color(0xFF121212);

  const VauletAppIcon({
    super.key,
    this.size = 24.0,
    this.color,
    this.tile = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _VauletMarkPainter(colour: color ?? coral, tile: tile),
      ),
    );
  }
}

class _VauletMarkPainter extends CustomPainter {
  final Color colour;
  final bool tile;

  _VauletMarkPainter({required this.colour, required this.tile});

  @override
  void paint(Canvas canvas, Size size) {
    if (tile) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.width * 0.22)),
        Paint()..color = VauletAppIcon.night,
      );
    }

    // Keep the triangle centred: tiled, show the launcher's visible 72-unit
    // window; bare, fit the circle that holds the whole mark.
    final double span = tile ? 72 : _markRadius * 2;
    final double scale = size.width / span;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-_triangleCentre.dx, -_triangleCentre.dy);

    final fill = Paint()..color = colour;
    for (final pts in _bands) {
      canvas.drawPath(Path()..addPolygon(pts, true), fill);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VauletMarkPainter old) => old.colour != colour || old.tile != tile;
}
