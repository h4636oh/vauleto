import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Inverted mark: off-white disc, thick slate-black ring, slate wallet glyph.
class VauletAppIcon extends StatelessWidget {
  final double size;
  final Color? color;

  static const Color slateBlack = Color(0xFF1E293B);
  static const Color offWhite = Color(0xFFF5F5F0);

  const VauletAppIcon({
    super.key,
    this.size = 24.0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final glyph = color ?? slateBlack;
    // Thicker ring than before (~12% of diameter).
    final ringWidth = (size * 0.12).clamp(2.5, 6.0);

    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: offWhite,
          border: Border.all(color: slateBlack, width: ringWidth),
        ),
        child: Center(
          child: Icon(
            LucideIcons.wallet,
            size: size * 0.42,
            color: glyph,
          ),
        ),
      ),
    );
  }
}
