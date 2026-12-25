import 'package:flutter/material.dart';
import '../theme/expressive_shapes.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Still look-alikes of real Vauleto screens, used by the guide for steps
/// that need no gesture (the animated ones are in guide_clips.dart). They
/// are pictures only: nothing here is tappable or reads the vault.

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

class _GuideLoopState extends State<GuideLoop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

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
      builder: (context, _) =>
          widget.builder(context, widget.curve.transform(_c.value)),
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
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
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
                Text(
                  title,
                  maxLines: 1,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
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
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, -2),
          ),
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
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
              child: Text(
                title!,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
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
                  Icon(
                    items[i].$1,
                    size: 18,
                    color: i == highlight
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Text(
                      items[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: i == highlight
                            ? cs.onPrimaryContainer
                            : cs.onSurface,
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

  const MockPill(
    this.label, {
    super.key,
    this.icon,
    this.filled = true,
    this.color,
    this.onColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = filled ? (color ?? cs.primary) : Colors.transparent;
    final fg = filled ? (onColor ?? cs.onPrimary) : (color ?? cs.primary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: ShapeDecoration(
        color: bg,
        shape: StadiumBorder(
          side: filled ? BorderSide.none : BorderSide(color: cs.outline),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The round + button and the Auto / Manual choice it opens.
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
            Icon(
              icon,
              size: 28,
              color: primary ? cs.onPrimaryContainer : cs.onSurface,
            ),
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
            width: 64,
            height: 64,
            decoration: ShapeDecoration(
              color: cs.primaryContainer,
              shape: PolarBorder.cookie12,
              shadows: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Icon(LucideIcons.plus, size: 30, color: cs.onPrimaryContainer),
          ),
        ),
      ],
    );
  }
}

/// A field (label above value), like on a document page.
class MockField extends StatelessWidget {
  final String label;
  final String value;
  final bool dense;
  final bool highlighted;

  const MockField({
    super.key,
    required this.label,
    required this.value,
    this.dense = false,
    this.highlighted = false,
  });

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
                    color: highlighted
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (dense
                              ? theme.textTheme.bodySmall
                              : theme.textTheme.bodyLarge)
                          ?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: highlighted
                                ? cs.onPrimaryContainer
                                : cs.onSurface,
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
              decoration: ShapeDecoration(
                color: cs.surfaceContainerHigh,
                shape: const StadiumBorder(),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.search,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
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
                              color: i == 0
                                  ? cs.primaryContainer
                                  : cs.tertiaryContainer,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Center(
                              child: Icon(
                                i == 0
                                    ? LucideIcons.idCard
                                    : LucideIcons.fileText,
                                size: 44,
                                color: i == 0
                                    ? cs.onPrimaryContainer
                                    : cs.onTertiaryContainer,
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

/// A selection bar with a count and actions, as on the home page and a
/// document page while picking.
class _MockSelectionBar extends StatelessWidget {
  final String label;
  final List<IconData> actions;
  final int highlight;

  const _MockSelectionBar(this.label, this.actions, {this.highlight = -1});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(Icons.close_rounded, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          for (var i = 0; i < actions.length; i++)
            Container(
              width: 34,
              height: 34,
              margin: const EdgeInsets.only(left: 2),
              decoration: BoxDecoration(
                color: i == highlight ? cs.primaryContainer : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: Icon(
                actions[i],
                size: 18,
                color: i == highlight ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

Widget _mockCheck(ColorScheme cs, bool on) => Icon(
  on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
  size: 22,
  color: on ? cs.primary : cs.onSurfaceVariant,
);

/// The home list while selecting several documents.
class MockSelectDocs extends StatelessWidget {
  const MockSelectDocs({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _MockSelectionBar('2 selected', [
          Icons.share_outlined,
          Icons.star_outline_rounded,
          Icons.delete_outline_rounded,
        ], highlight: 0),
        const SizedBox(height: 10),
        MockDocCard(trailing: _mockCheck(cs, true)),
        const SizedBox(height: 6),
        MockDocCard(
          title: 'Driving licence',
          subtitle: 'DL-0000-1234',
          icon: LucideIcons.car,
          trailing: _mockCheck(cs, true),
        ),
        const SizedBox(height: 6),
        MockDocCard(
          title: 'Health card',
          subtitle: 'HC 9876 5432',
          icon: LucideIcons.heartPulse,
          trailing: _mockCheck(cs, false),
        ),
      ],
    );
  }
}

/// A document page while picking fields to copy, share or send.
class MockFieldSelect extends StatelessWidget {
  const MockFieldSelect({super.key});

  @override
  Widget build(BuildContext context) {
    Widget field(String label, String value, bool on) =>
        MockField(label: label, value: value, highlighted: on);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _MockSelectionBar('2 selected', [
          Icons.copy_rounded,
          Icons.share_outlined,
          LucideIcons.monitorUp,
        ], highlight: 2),
        const SizedBox(height: 10),
        field('Name', 'Alex Rivera', true),
        const SizedBox(height: 6),
        field('Passport number', 'X1234567', true),
        const SizedBox(height: 6),
        field('Nationality', 'Utopian', false),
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
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? cs.primaryContainer : null,
        ),
        child: Icon(
          icon,
          size: 20,
          color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      );
    }

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.arrow_back_rounded, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Passport',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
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

/// The share sheet: pick parts, mask a photo.
class MockShareSheet extends StatelessWidget {
  const MockShareSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget row(IconData icon, String label, bool on, {bool mask = false}) =>
        SizedBox(
          height: 36,
          child: Row(
            children: [
              Icon(
                on
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                size: 20,
                color: on ? cs.primary : cs.outline,
              ),
              const SizedBox(width: 10),
              Icon(icon, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
              if (mask)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: ShapeDecoration(
                    color: cs.tertiaryContainer,
                    shape: const StadiumBorder(),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.squareDashed,
                        size: 14,
                        color: cs.onTertiaryContainer,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Mask',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onTertiaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Share',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          row(LucideIcons.text, 'Text', true),
          row(LucideIcons.image, 'Photo 1', true, mask: true),
          row(LucideIcons.fileText, 'PDF 1', false),
          const SizedBox(height: 8),
          const SizedBox(
            width: double.infinity,
            child: Center(
              child: MockPill('Share 2', icon: Icons.share_rounded),
            ),
          ),
        ],
      ),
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
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(8),
      ),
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
      decoration: ShapeDecoration(
        color: cs.secondaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.tag, size: 14, color: cs.onSecondaryContainer),
          const SizedBox(width: 6),
          Text(
            t,
            style: theme.textTheme.labelMedium?.copyWith(
              color: cs.onSecondaryContainer,
            ),
          ),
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
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: cs.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  sub,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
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
            decoration: ShapeDecoration(
              color: cs.errorContainer,
              shape: const StadiumBorder(),
            ),
            child: Text(
              'Expiring · 1',
              style: theme.textTheme.labelMedium?.copyWith(
                color: cs.onErrorContainer,
              ),
            ),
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
        shape: StadiumBorder(
          side: on ? BorderSide.none : BorderSide(color: cs.outlineVariant),
        ),
      ),
      child: Text(
        t,
        style: theme.textTheme.labelLarge?.copyWith(
          color: on ? cs.onPrimaryContainer : cs.onSurface,
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            chip('Everyone', false),
            chip('Me', false),
            chip('Mum', true),
          ],
        ),
        const SizedBox(height: 14),
        const MockDocCard(
          title: 'Mum’s pension card',
          subtitle: 'Belongs to Mum',
          icon: LucideIcons.userRound,
        ),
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
          border: Border(
            bottom: BorderSide(
              color: on ? cs.primary : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Column(
          children: [
            Icon(icon, size: 20, color: on ? cs.primary : cs.onSurfaceVariant),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: on ? cs.primary : cs.onSurfaceVariant,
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
            tab(LucideIcons.fileUp, 'Back up', !restore),
            tab(LucideIcons.fileDown, 'Restore', restore),
          ],
        ),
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
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '••••••',
                style: theme.textTheme.bodyMedium?.copyWith(letterSpacing: 2),
              ),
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
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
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
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                'On',
                style: theme.textTheme.labelLarge?.copyWith(color: cs.primary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(
                LucideIcons.folderOpen,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Documents/Backups',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Text(
                'Folder',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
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
