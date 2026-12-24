import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'vauleto_app_icon.dart';

/// Lightweight look-alikes of real Vauleto screens, used by the guide.
/// They are pictures only: nothing here is tappable or reads the vault.

/// Repeats a 0→1→0 animation for a mock. Holds still at [still] when the
/// system asks for reduced motion (and in tests that set it).
class GuideLoop extends StatefulWidget {
  final Widget Function(BuildContext context, double t) builder;
  final Duration duration;
  final double still;
  final Curve curve;

  const GuideLoop({
    super.key,
    required this.builder,
    this.duration = const Duration(milliseconds: 2400),
    this.still = 1,
    this.curve = Curves.easeInOutCubic,
  });

  @override
  State<GuideLoop> createState() => _GuideLoopState();
}

class _GuideLoopState extends State<GuideLoop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) return widget.builder(context, widget.still);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => widget.builder(context, widget.curve.transform(_c.value)),
    );
  }
}

/// A rounded tile holding an icon, like the document icons in the list.
class MockIconTile extends StatelessWidget {
  final IconData icon;
  final Color? color;
  final double size;

  const MockIconTile(this.icon, {super.key, this.color, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(icon, size: size * 0.5, color: c),
    );
  }
}

/// A document card from the list.
class MockDocCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color? color;
  final Widget? trailing;

  const MockDocCard({
    super.key,
    this.title = 'Passport',
    this.subtitle = 'X1234567',
    this.icon = LucideIcons.bookUser,
    this.color,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          MockIconTile(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(subtitle, maxLines: 1, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;

  const _ActionPill(this.icon, this.label, this.bg, this.fg);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(height: 2),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg)),
        ],
      ),
    );
  }
}

/// A card sliding aside to show its swipe actions. [toRight] reveals
/// Copy and Share; otherwise Edit and Delete.
class MockSwipeCard extends StatelessWidget {
  final bool toRight;

  const MockSwipeCard({super.key, required this.toRight});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final neutral = cs.surfaceContainerHighest;
    final actions = toRight
        ? [
            _ActionPill(Icons.copy_rounded, 'Copy', neutral, cs.onSurface),
            const SizedBox(width: 6),
            _ActionPill(Icons.share_rounded, 'Share', neutral, cs.onSurface),
          ]
        : [
            _ActionPill(Icons.edit_outlined, 'Edit', neutral, cs.onSurface),
            const SizedBox(width: 6),
            _ActionPill(
              Icons.delete_outline_rounded,
              'Delete',
              Color.alphaBlend(cs.error.withValues(alpha: 0.16), cs.surfaceContainerHigh),
              cs.error,
            ),
          ];
    return GuideLoop(
      still: 1,
      builder: (context, t) {
        // Hold open for a beat at the end of each swing.
        final open = Curves.easeOutBack.transform(math.min(1.0, t * 1.25));
        return SizedBox(
          height: 64,
          child: Stack(
            children: [
              Positioned.fill(
                child: Row(
                  mainAxisAlignment: toRight ? MainAxisAlignment.start : MainAxisAlignment.end,
                  children: actions,
                ),
              ),
              Transform.translate(offset: Offset((toRight ? 1 : -1) * 140 * open, 0), child: const MockDocCard()),
              Positioned(
                top: 18,
                left: toRight ? 150 + 60 * open : null,
                right: toRight ? null : 150 + 60 * open,
                child: Opacity(
                  opacity: (1 - t).clamp(0.0, 1.0),
                  child: Icon(LucideIcons.pointer, color: cs.primary, size: 26),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A bottom sheet with a list of actions.
class MockSheet extends StatelessWidget {
  final String? title;
  final List<(IconData, String)> items;
  final int? highlight;

  const MockSheet({super.key, this.title, required this.items, this.highlight});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 16, offset: const Offset(0, -2)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 32,
              height: 4,
              decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
              child: Text(title!, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 4),
          for (var i = 0; i < items.length; i++)
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: i == highlight ? cs.primaryContainer : null,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(items[i].$1, size: 18, color: i == highlight ? cs.onPrimaryContainer : cs.onSurfaceVariant),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Text(
                      items[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: i == highlight ? cs.onPrimaryContainer : cs.onSurface,
                        fontWeight: i == highlight ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A rounded pill, like the app's buttons.
class MockPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool filled;
  final Color? color;
  final Color? onColor;

  const MockPill(this.label, {super.key, this.icon, this.filled = true, this.color, this.onColor});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = filled ? (color ?? cs.primary) : Colors.transparent;
    final fg = filled ? (onColor ?? cs.onPrimary) : (color ?? cs.primary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: ShapeDecoration(
        color: bg,
        shape: StadiumBorder(side: filled ? BorderSide.none : BorderSide(color: cs.outline)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 8)],
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// The Add button and the Auto / Manual choice it opens.
class MockAddChoice extends StatelessWidget {
  const MockAddChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget option(IconData icon, String label, bool primary) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: primary ? cs.primaryContainer : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          children: [
            Icon(icon, size: 28, color: primary ? cs.onPrimaryContainer : cs.onSurface),
            const SizedBox(height: 6),
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: primary ? cs.onPrimaryContainer : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            option(LucideIcons.scanLine, 'Auto', true),
            const SizedBox(width: 10),
            option(LucideIcons.pencilLine, 'Manual', false),
          ],
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 3)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.plus, size: 20, color: cs.onPrimaryContainer),
                const SizedBox(width: 8),
                Text(
                  'Add',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: cs.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A paper being scanned and turning into fields.
class MockScan extends StatelessWidget {
  const MockScan({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GuideLoop(
      duration: const Duration(milliseconds: 2600),
      still: 1,
      curve: Curves.easeInOut,
      builder: (context, t) {
        return Row(
          children: [
            // The paper, with a moving scan line.
            Container(
              width: 110,
              height: 140,
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 28,
                              height: 34,
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(children: [_line(cs, 1), const SizedBox(height: 6), _line(cs, 0.7)]),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _line(cs, 0.9),
                        const SizedBox(height: 6),
                        _line(cs, 0.6),
                        const Spacer(),
                        Text(
                          'P<IND<<DOE<<JANE<<<',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: TextStyle(fontFamily: 'monospace', fontSize: 7, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 6,
                    right: 6,
                    top: 8 + 120 * t,
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(2),
                        boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: 0.5), blurRadius: 8)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(LucideIcons.arrowRight, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (i, (l, v)) in const [
                    ('Name', 'Jane Doe'),
                    ('Passport number', 'X1234567'),
                    ('Expiry date', '12 Mar 2031'),
                  ].indexed)
                    Opacity(
                      opacity: ((t * 3) - i).clamp(0.0, 1.0),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: MockField(label: l, value: v, dense: true),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  static Widget _line(ColorScheme cs, double w) => FractionallySizedBox(
    widthFactor: w,
    child: Container(
      height: 5,
      decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(3)),
    ),
  );
}

/// A field (label above value), like on a document page.
class MockField extends StatelessWidget {
  final String label;
  final String value;
  final bool dense;
  final bool highlighted;

  const MockField({super.key, required this.label, required this.value, this.dense = false, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 6 : 10),
      decoration: BoxDecoration(
        color: highlighted ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: highlighted ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (dense ? theme.textTheme.bodySmall : theme.textTheme.bodyLarge)?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: highlighted ? cs.onPrimaryContainer : cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
          if (!dense)
            Icon(
              highlighted ? Icons.check_rounded : Icons.copy_rounded,
              size: 18,
              color: highlighted ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
        ],
      ),
    );
  }
}

/// Tap a field: it copies, and a note says it clears in 30 s.
class MockCopyField extends StatelessWidget {
  const MockCopyField({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideLoop(
      duration: const Duration(milliseconds: 1800),
      still: 1,
      builder: (context, t) {
        final copied = t > 0.5;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MockField(label: 'Name', value: 'Jane Doe'),
            const SizedBox(height: 8),
            MockField(label: 'Passport number', value: 'X1234567', highlighted: copied),
            const SizedBox(height: 14),
            AnimatedOpacity(
              opacity: copied ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: cs.inverseSurface, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  'Copied passport number · clears in 30 s',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onInverseSurface),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The search bar with text being typed.
class MockSearch extends StatelessWidget {
  const MockSearch({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const query = '4567';
    return GuideLoop(
      duration: const Duration(milliseconds: 2000),
      still: 1,
      curve: Curves.linear,
      builder: (context, t) {
        final n = (t * (query.length + 1)).floor().clamp(0, query.length);
        final typed = query.substring(0, n);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: ShapeDecoration(color: cs.surfaceContainerHigh, shape: const StadiumBorder()),
              child: Row(
                children: [
                  Icon(LucideIcons.search, size: 20, color: cs.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Text(
                    typed.isEmpty ? 'Search names, numbers, text…' : typed,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: typed.isEmpty ? cs.onSurfaceVariant : cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            AnimatedOpacity(
              opacity: n == query.length ? 1 : 0.35,
              duration: const Duration(milliseconds: 200),
              child: const MockDocCard(title: 'Passport', subtitle: 'X1234567'),
            ),
          ],
        );
      },
    );
  }
}

/// The top bar with the filter button beside Settings, above a short list.
class MockFilterSort extends StatelessWidget {
  const MockFilterSort({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Vauleto', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            ),
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(LucideIcons.funnel, size: 19, color: cs.onPrimaryContainer),
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Icon(LucideIcons.arrowDownUp, size: 12, color: cs.onPrimaryContainer),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(LucideIcons.settings, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
          ],
        ),
        const SizedBox(height: 12),
        const MockDocCard(title: 'Driving licence', subtitle: 'Expires in 20 days', icon: LucideIcons.idCard),
        const SizedBox(height: 8),
        const MockDocCard(title: 'Health insurance', subtitle: 'Policy 88-2210', icon: LucideIcons.heart),
      ],
    );
  }
}

/// The pages at the top of a document, with dots.
class MockPages extends StatelessWidget {
  const MockPages({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GuideLoop(
      duration: const Duration(milliseconds: 2600),
      still: 0,
      builder: (context, t) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 130,
              child: LayoutBuilder(
                builder: (context, c) {
                  final w = c.maxWidth * 0.62;
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      for (var i = 0; i < 2; i++)
                        Positioned(
                          left: (c.maxWidth - w) / 2 + (i - t) * (w + 12),
                          width: w,
                          top: 0,
                          bottom: 0,
                          child: Container(
                            decoration: BoxDecoration(
                              color: i == 0 ? cs.primaryContainer : cs.tertiaryContainer,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Center(
                              child: Icon(
                                i == 0 ? LucideIcons.idCard : LucideIcons.fileText,
                                size: 44,
                                color: i == 0 ? cs.onPrimaryContainer : cs.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 2; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: (t.round() == i) ? 18 : 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: (t.round() == i) ? cs.primary : cs.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A field with its press-and-hold menu.
class MockFieldMenu extends StatelessWidget {
  const MockFieldMenu({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MockField(label: 'Passport number', value: 'X1234567'),
        SizedBox(height: 12),
        MockSheet(
          items: [
            (Icons.copy_rounded, 'Copy value'),
            (Icons.share_outlined, 'Share field'),
            (LucideIcons.monitorUp, 'Send to computer'),
          ],
          highlight: 2,
        ),
      ],
    );
  }
}

/// A document's top bar, pointing at one of its buttons.
class MockDocTopBar extends StatelessWidget {
  /// 'present', 'star' or 'menu'.
  final String point;

  const MockDocTopBar({super.key, required this.point});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget btn(String id, IconData icon) {
      final on = id == point;
      return Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(shape: BoxShape.circle, color: on ? cs.primaryContainer : null),
        child: Icon(icon, size: 20, color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant),
      );
    }

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Icon(Icons.arrow_back_rounded, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Passport', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          btn('present', LucideIcons.presentation),
          btn('star', Icons.star_outline_rounded),
          btn('edit', Icons.edit_outlined),
          btn('menu', Icons.more_vert_rounded),
        ],
      ),
    );
  }
}

/// Present mode: big, black, with "Hold to exit".
class MockPresent extends StatelessWidget {
  const MockPresent({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const MockDocTopBar(point: 'present'),
        const SizedBox(height: 10),
        Container(
          height: 120,
          width: double.infinity,
          decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(18)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('Passport number', style: TextStyle(color: Colors.white60, fontSize: 12)),
              const Text(
                'X1234567',
                style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 2),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: const ShapeDecoration(color: Colors.white12, shape: StadiumBorder()),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.fingerprint_rounded, size: 14, color: Colors.white70),
                    SizedBox(width: 6),
                    Text('Hold to exit', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The share sheet: pick parts, mask a photo.
class MockShareSheet extends StatelessWidget {
  const MockShareSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget row(IconData icon, String label, bool on, {bool mask = false}) => SizedBox(
      height: 36,
      child: Row(
        children: [
          Icon(
            on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
            size: 20,
            color: on ? cs.primary : cs.outline,
          ),
          const SizedBox(width: 10),
          Icon(icon, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          if (mask)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: ShapeDecoration(color: cs.tertiaryContainer, shape: const StadiumBorder()),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.squareDashed, size: 14, color: cs.onTertiaryContainer),
                  const SizedBox(width: 4),
                  Text('Mask', style: theme.textTheme.labelSmall?.copyWith(color: cs.onTertiaryContainer)),
                ],
              ),
            ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(24)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Share', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          row(LucideIcons.text, 'Text', true),
          row(LucideIcons.image, 'Photo 1', true, mask: true),
          row(LucideIcons.fileText, 'PDF 1', false),
          const SizedBox(height: 8),
          const SizedBox(
            width: double.infinity,
            child: Center(child: MockPill('Share 2', icon: Icons.share_rounded)),
          ),
        ],
      ),
    );
  }
}

/// A photo getting a black box drawn over part of it.
class MockMask extends StatelessWidget {
  const MockMask({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GuideLoop(
      duration: const Duration(milliseconds: 2200),
      still: 1,
      builder: (context, t) {
        return Center(
          child: Container(
            width: 230,
            height: 140,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 56,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final w in [0.9, 0.6, 0.75])
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: FractionallySizedBox(
                                widthFactor: w,
                                child: Container(
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: cs.onPrimaryContainer.withValues(alpha: 0.3),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                Positioned(
                  left: 0,
                  bottom: 6,
                  child: Text(
                    '1234 5678 9012',
                    style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.5, color: cs.onPrimaryContainer),
                  ),
                ),
                Positioned(
                  left: -4,
                  bottom: 2,
                  child: Container(
                    width: 150 * t,
                    height: 26,
                    decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(3)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Pages becoming one PDF file.
class MockPdf extends StatelessWidget {
  const MockPdf({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget page(IconData icon, Color c) => Container(
      width: 56,
      height: 72,
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
      child: Icon(icon, size: 24, color: cs.onSurface.withValues(alpha: 0.6)),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const MockDocTopBar(point: 'menu'),
        const SizedBox(height: 16),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              page(LucideIcons.idCard, cs.primaryContainer),
              const SizedBox(width: 6),
              page(LucideIcons.fileText, cs.tertiaryContainer),
              const SizedBox(width: 6),
              page(LucideIcons.list, cs.surfaceContainerHighest),
              const SizedBox(width: 12),
              Icon(LucideIcons.arrowRight, color: cs.primary),
              const SizedBox(width: 12),
              MockIconTile(LucideIcons.fileText, size: 64, color: cs.error),
            ],
          ),
        ),
      ],
    );
  }
}

/// Tags and a favourite star.
class MockTags extends StatelessWidget {
  const MockTags({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget chip(String t) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: ShapeDecoration(color: cs.secondaryContainer, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.tag, size: 14, color: cs.onSecondaryContainer),
          const SizedBox(width: 6),
          Text(t, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSecondaryContainer)),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MockDocCard(
          title: 'Passport',
          subtitle: 'Travel · ID',
          trailing: Icon(Icons.star_rounded, color: Colors.amber.shade600),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [chip('Travel'), chip('ID'), chip('Bills')],
        ),
      ],
    );
  }
}

/// The Dates section: expiry and reminder.
class MockDates extends StatelessWidget {
  const MockDates({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget tile(IconData icon, String title, String sub) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Icon(icon, size: 20, color: cs.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        tile(LucideIcons.calendarClock, 'Expiry date', '12 Mar 2031'),
        tile(LucideIcons.bellRing, 'Reminder', '1 Feb 2031 · Reminder at 9:00'),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: ShapeDecoration(color: cs.errorContainer, shape: const StadiumBorder()),
            child: Text('Expiring · 1', style: theme.textTheme.labelMedium?.copyWith(color: cs.onErrorContainer)),
          ),
        ),
      ],
    );
  }
}

/// People chips at the top of the list.
class MockPeople extends StatelessWidget {
  const MockPeople({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget chip(String t, bool on) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: ShapeDecoration(
        color: on ? cs.primaryContainer : null,
        shape: StadiumBorder(side: on ? BorderSide.none : BorderSide(color: cs.outlineVariant)),
      ),
      child: Text(t, style: theme.textTheme.labelLarge?.copyWith(color: on ? cs.onPrimaryContainer : cs.onSurface)),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [chip('Everyone', false), chip('Me', false), chip('Mum', true)],
        ),
        const SizedBox(height: 14),
        const MockDocCard(title: 'Mum’s pension card', subtitle: 'Belongs to Mum', icon: LucideIcons.userRound),
      ],
    );
  }
}

/// Backup and restore, with its two tabs.
class MockBackup extends StatelessWidget {
  /// Shows the Restore tab instead of Back up.
  final bool restore;

  const MockBackup({super.key, this.restore = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget tab(IconData icon, String label, bool on) => Expanded(
      child: Container(
        padding: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: on ? cs.primary : Colors.transparent, width: 3)),
        ),
        child: Column(
          children: [
            Icon(icon, size: 20, color: on ? cs.primary : cs.onSurfaceVariant),
            Text(label, style: theme.textTheme.labelMedium?.copyWith(color: on ? cs.primary : cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [tab(LucideIcons.fileUp, 'Back up', !restore), tab(LucideIcons.fileDown, 'Restore', restore)]),
        const SizedBox(height: 14),
        if (restore) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(color: cs.outline),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.archive, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'vauleto-backup.vlt',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: cs.outline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.keyRound, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Backup password',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              Text('••••••', style: theme.textTheme.bodyMedium?.copyWith(letterSpacing: 2)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: Center(
            child: MockPill(
              restore ? 'Restore' : 'Create backup',
              icon: restore ? LucideIcons.fileDown : LucideIcons.fileUp,
            ),
          ),
        ),
      ],
    );
  }
}

/// The automatic backups card.
class MockAutoBackup extends StatelessWidget {
  const MockAutoBackup({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.folderSync, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Automatic backups',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text('On', style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(LucideIcons.folderOpen, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Text('Documents/Backups', style: theme.textTheme.bodyMedium)),
              Text('Folder', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(LucideIcons.history, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Last backup: today',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A phone talking to a computer's browser.
class MockBrowserLink extends StatelessWidget {
  /// Shows a QR code for pairing instead of fields being copied.
  final bool pairing;

  const MockBrowserLink({super.key, this.pairing = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideLoop(
      duration: const Duration(milliseconds: 1800),
      still: 0.5,
      curve: Curves.linear,
      builder: (context, t) {
        return Row(
          children: [
            // Phone
            Container(
              width: 70,
              height: 120,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.outline, width: 2),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const VauletoAppIcon(size: 30),
                  const SizedBox(height: 6),
                  Icon(pairing ? LucideIcons.scanQrCode : LucideIcons.monitorUp, size: 18, color: cs.primary),
                ],
              ),
            ),
            Expanded(
              child: SizedBox(
                height: 20,
                child: LayoutBuilder(
                  builder: (context, c) => Stack(
                    children: [
                      Positioned.fill(
                        child: Center(
                          child: Container(
                            height: 2,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            color: cs.outlineVariant,
                          ),
                        ),
                      ),
                      Positioned(
                        left: (c.maxWidth - 20) * (pairing ? 1 - t : t),
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary),
                          child: Icon(
                            pairing ? LucideIcons.qrCode : LucideIcons.lockKeyhole,
                            size: 12,
                            color: cs.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Computer with the extension's popup
            Container(
              width: 130,
              height: 96,
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: cs.outline, width: 2),
              ),
              child: Column(
                children: [
                  Container(
                    height: 16,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < 3; i++)
                          Container(
                            margin: const EdgeInsets.only(right: 3),
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: cs.outline),
                          ),
                        const Spacer(),
                        const VauletoAppIcon(size: 11),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: pairing
                          ? Icon(LucideIcons.qrCode, size: 52, color: cs.onSurface)
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Passport number',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 9,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  Text(
                                    'X1234567',
                                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: ShapeDecoration(color: cs.primary, shape: const StadiumBorder()),
                                    child: Text(
                                      'Copy',
                                      style: theme.textTheme.labelSmall?.copyWith(color: cs.onPrimary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The lock screen with its Unlock button.
class MockUnlock extends StatelessWidget {
  const MockUnlock({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24),
      decoration: BoxDecoration(color: const Color(0xFF1C1412), borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GuideLoop(
            duration: const Duration(milliseconds: 2200),
            still: 0,
            builder: (context, t) =>
                Transform.translate(offset: Offset(0, -5 * t), child: const VauletoAppIcon(size: 52)),
          ),
          const SizedBox(height: 10),
          const Text(
            'Vauleto is locked',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 14),
          const MockPill('Unlock', icon: Icons.fingerprint_rounded, color: VauletoAppIcon.coral, onColor: Colors.white),
        ],
      ),
    );
  }
}

/// A lock surrounded by the privacy promises.
class MockPrivacy extends StatelessWidget {
  const MockPrivacy({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget badge(IconData icon, String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: ShapeDecoration(color: cs.surfaceContainerHigh, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: cs.primary),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelMedium),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primaryContainer),
          child: Icon(LucideIcons.lockKeyhole, size: 44, color: cs.onPrimaryContainer),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            badge(LucideIcons.shieldCheck, 'Encrypted'),
            badge(LucideIcons.userX, 'No account'),
            badge(LucideIcons.cloudOff, 'No cloud'),
          ],
        ),
      ],
    );
  }
}
