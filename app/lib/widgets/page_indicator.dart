import 'package:flutter/material.dart';

import 'motion.dart';

/// The one page indicator used wherever a document's pages are swiped: the
/// detail header, the full-screen viewer and present mode. Small dots for a
/// few pages, otherwise a compact "3 / 12"; nothing at all for one page.
/// Meant to sit bottom-centre over the pages.
class PageIndicator extends StatelessWidget {
  /// Beyond this many pages the indicator shows "n / N" instead of dots.
  static const maxDots = 8;

  final int count;
  final int current;

  /// For pages on black (present mode): white on a faint white pill.
  final bool onDark;

  const PageIndicator({
    super.key,
    required this.count,
    required this.current,
    this.onDark = false,
  });

  @override
  Widget build(BuildContext context) {
    if (count <= 1) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final fg = onDark ? Colors.white : cs.onInverseSurface;
    final bg = onDark
        ? Colors.white.withValues(alpha: 0.14)
        : cs.inverseSurface.withValues(alpha: 0.5);
    final page = current.clamp(0, count - 1);
    final dots = count <= maxDots;

    // Center loosens the constraints so the pill only takes the width it
    // needs, even when the parent stretches it across the screen.
    return Center(
      heightFactor: 1,
      child: IgnorePointer(
        child: Semantics(
          label: 'Page ${page + 1} of $count',
          excludeSemantics: true,
          child: Container(
            height: 22,
            padding: EdgeInsets.symmetric(horizontal: dots ? 7 : 9),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(11),
            ),
            // No Container alignment: with one, the pill would stretch to the
            // full width it is offered. widthFactor 1 keeps it to its content.
            child: Center(
              widthFactor: 1,
              child: dots
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < count; i++)
                          AnimatedContainer(
                            duration: VauletoMotion.fast,
                            margin: const EdgeInsets.symmetric(horizontal: 2.5),
                            width: i == page ? 14 : 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: i == page
                                  ? fg
                                  : fg.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(2.5),
                            ),
                          ),
                      ],
                    )
                  : Text(
                      '${page + 1} / $count',
                      style: TextStyle(
                        color: fg,
                        fontSize: 12,
                        height: 1,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
