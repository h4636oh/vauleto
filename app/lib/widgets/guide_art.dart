import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Building blocks for the guide's looping clips: small "GIFs" of a
/// simplified Vauleto, drawn with widgets instead of image files so they stay
/// sharp at any size, follow the theme (palette, dark mode, Outfit) and add
/// nothing to the app's size.

/// Plays [builder] from t = 0 to 1 over [duration], again and again, like a
/// GIF. Each clip is drawn so that t = 1 is its finished result: when the
/// system asks for less motion (Settings › Accessibility › Remove
/// animations, read as [MediaQuery.disableAnimations]), that frame is shown
/// still and no ticker runs. One controller per clip; it stops when the clip
/// leaves the tree, and [TickerMode] (off-screen pages) pauses it.
class GuideClip extends StatefulWidget {
  final Widget Function(BuildContext context, double t) builder;
  final Duration duration;

  const GuideClip({
    super.key,
    required this.builder,
    this.duration = const Duration(milliseconds: 3600),
  });

  @override
  State<GuideClip> createState() => _GuideClipState();
}

class _GuideClipState extends State<GuideClip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) return widget.builder(context, 1);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        // A quick dip to blank where the loop wraps, so the jump back to the
        // first frame reads as "again" rather than as a glitch.
        final fade = t < 0.04 ? t / 0.04 : (t > 0.96 ? (1 - t) / 0.04 : 1.0);
        return Opacity(
          opacity: fade.clamp(0.0, 1.0),
          child: widget.builder(context, t),
        );
      },
    );
  }
}

/// The part of a clip between [a] and [b], as 0 → 1 (eased by [curve]).
double guideSeg(
  double t,
  double a,
  double b, [
  Curve curve = Curves.easeInOutCubic,
]) => curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

/// A fixed-size canvas for a clip, scaled to fit the space it is given.
/// Clips lay themselves out on this canvas in logical pixels, so they look
/// the same on every phone. The picture is decoration (the text beside it
/// says the same), so it is hidden from screen readers and from taps, and
/// sits in its own layer so its repaints touch nothing else.
class GuideStage extends StatelessWidget {
  static const double width = 300;
  static const double height = 220;

  final Widget child;

  const GuideStage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 264),
          child: AspectRatio(
            aspectRatio: width / height,
            child: FittedBox(
              child: RepaintBoundary(
                // A picture: it scales as a whole, so the system font size
                // must not reflow it.
                child: MediaQuery.withNoTextScaling(
                  child: SizedBox(width: width, height: height, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A simplified phone: rounded body, a notch dot and a screen.
class GuidePhone extends StatelessWidget {
  final double width;
  final double height;
  final Widget child;
  final Color? screen;

  const GuidePhone({
    super.key,
    this.width = 132,
    this.height = 206,
    required this.child,
    this.screen,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: ColoredBox(
          color: screen ?? cs.surface,
          child: Stack(
            children: [
              Positioned.fill(child: child),
              Positioned(
                top: 5,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: cs.onSurface.withValues(alpha: 0.5),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A fingertip: a soft dot. While [press] runs 0 → 1 it dips and sends out
/// a ring, which is how the clips show a tap.
class GuideFinger extends StatelessWidget {
  final double press;
  final double opacity;

  const GuideFinger({super.key, this.press = 0, this.opacity = 1});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tapping = press > 0 && press < 1;
    final dot = 22 * (1 - 0.18 * math.sin(math.pi * press));
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: SizedBox.square(
        dimension: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (tapping)
              Container(
                width: 22 + 22 * press,
                height: 22 + 22 * press,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: cs.primary.withValues(alpha: 0.6 * (1 - press)),
                    width: 2,
                  ),
                ),
              ),
            Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: cs.primary.withValues(alpha: 0.35),
                border: Border.all(
                  color: cs.primary.withValues(alpha: 0.85),
                  width: 2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A grey bar standing in for a line of text.
class GuideLine extends StatelessWidget {
  final double width;
  final double height;
  final Color? color;

  const GuideLine(this.width, {super.key, this.height = 6, this.color});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color ?? cs.onSurfaceVariant.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
  }
}

/// A small rounded chip with an icon and a label, like a snack or a badge.
class GuideChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool strong;

  const GuideChip(this.icon, this.label, {super.key, this.strong = true});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bg = strong ? cs.inverseSurface : cs.secondaryContainer;
    final fg = strong ? cs.onInverseSurface : cs.onSecondaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
