import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'guide_mocks.dart' show GuideLoop;
import 'vauleto_app_icon.dart';

/// Big friendly pictures for the welcome pages: a centre piece inside a soft
/// circle, with small badges floating around it.
class WelcomeArt extends StatelessWidget {
  final Widget centre;
  final List<IconData> badges;
  final double size;

  const WelcomeArt({super.key, required this.centre, required this.badges, this.size = 240});

  /// Vauleto keeps your papers: the mark, with documents around it.
  factory WelcomeArt.vault() => const WelcomeArt(
    centre: VauletoAppIcon(size: 104),
    badges: [LucideIcons.bookUser, LucideIcons.creditCard, LucideIcons.fileText, LucideIcons.idCard],
  );

  /// Private: a lock, with fingerprint, no cloud and a shield.
  factory WelcomeArt.privacy() => const WelcomeArt(
    centre: _CentreIcon(LucideIcons.lockKeyhole),
    badges: [Icons.fingerprint_rounded, LucideIcons.cloudOff, LucideIcons.shieldCheck, LucideIcons.smartphone],
  );

  /// Adding: a scan frame, with the things it fills in.
  factory WelcomeArt.scan() => const WelcomeArt(
    centre: _CentreIcon(LucideIcons.scanLine),
    badges: [LucideIcons.plus, LucideIcons.calendarClock, LucideIcons.scanText, LucideIcons.sparkles],
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tints = [cs.primaryContainer, cs.secondaryContainer, cs.tertiaryContainer, cs.surfaceContainerHighest];
    final inks = [cs.onPrimaryContainer, cs.onSecondaryContainer, cs.onTertiaryContainer, cs.onSurface];
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: GuideLoop(
          duration: const Duration(milliseconds: 3200),
          still: 0.5,
          curve: Curves.easeInOut,
          builder: (context, t) {
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: size * 0.78,
                  height: size * 0.78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [cs.primaryContainer.withValues(alpha: 0.9), cs.primaryContainer.withValues(alpha: 0.25)],
                    ),
                  ),
                ),
                Transform.translate(offset: Offset(0, -4 + 8 * t), child: centre),
                for (var i = 0; i < badges.length; i++) _badge(i, t, tints[i % tints.length], inks[i % inks.length]),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _badge(int i, double t, Color bg, Color fg) {
    // Spread the badges round the circle, each bobbing a little out of step.
    final angle = -math.pi * 3 / 4 + i * (math.pi * 2 / badges.length);
    final r = size * 0.4;
    final bob = math.sin((t + i * 0.25) * math.pi) * 5;
    final d = size * 0.2;
    return Positioned(
      left: size / 2 + r * math.cos(angle) - d / 2,
      top: size / 2 + r * math.sin(angle) - d / 2 + bob,
      child: Container(
        width: d,
        height: d,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 10, offset: const Offset(0, 3)),
          ],
        ),
        child: Icon(badges[i], size: d * 0.48, color: fg),
      ),
    );
  }
}

class _CentreIcon extends StatelessWidget {
  final IconData icon;

  const _CentreIcon(this.icon);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 112,
      height: 112,
      decoration: BoxDecoration(
        color: cs.primary,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: Icon(icon, size: 54, color: cs.onPrimary),
    );
  }
}
