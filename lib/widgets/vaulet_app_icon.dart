import 'package:flutter/material.dart';

class VauletAppIcon extends StatelessWidget {
  final double size;

  const VauletAppIcon({
    super.key,
    this.size = 24.0,
  });

  static const Color brandColor = Color(0xFF6750A4);
  static const Color brandColorDark = Color(0xFF4F378B);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [brandColor, brandColorDark],
        ),
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: [
          BoxShadow(
            color: brandColor.withValues(alpha: 0.35),
            blurRadius: size * 0.2,
            offset: Offset(0, size * 0.1),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.shield_rounded,
            size: size * 0.75,
            color: Colors.white,
          ),
          Icon(
            Icons.credit_card_rounded,
            size: size * 0.42,
            color: brandColor,
          ),
        ],
      ),
    );
  }
}
