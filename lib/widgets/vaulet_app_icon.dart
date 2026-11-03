import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'lucide_filled_icon.dart';

/// Lucide wallet mark — outline or filled, no background plate.
class VauletAppIcon extends StatelessWidget {
  final double size;
  final Color? color;
  final bool filled;

  const VauletAppIcon({
    super.key,
    this.size = 24.0,
    this.color,
    this.filled = false,
  });

  static const IconData icon = LucideIcons.wallet;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final resolved = color ??
        (brightness == Brightness.dark
            ? Colors.white
            : Theme.of(context).colorScheme.onSurface);

    return LucideFilledIcon(
      glyph: LucideFilledGlyph.wallet,
      size: size,
      color: resolved,
      filled: filled,
    );
  }
}
