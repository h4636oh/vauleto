import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../widgets/motion.dart';
import 'guide_steps.dart';

/// "How to use Vauleto": a step-by-step tour of every feature, grouped into
/// sections. Page 0 is a map of the sections; each later page is one step.
class WalkthroughScreen extends StatefulWidget {
  /// 0 opens on the map of sections; 1 starts at the first step.
  final int initialPage;

  /// Called from the map's "See the welcome again". Hidden when null.
  final VoidCallback? onShowWelcome;

  const WalkthroughScreen({
    super.key,
    this.initialPage = 0,
    this.onShowWelcome,
  });

  @override
  State<WalkthroughScreen> createState() => _WalkthroughScreenState();
}

class _WalkthroughScreenState extends State<WalkthroughScreen> {
  late final PageController _controller = PageController(
    initialPage: widget.initialPage,
  );
  late int _page = widget.initialPage;

  int get _pageCount => guideSteps.length + 1;
  bool get _onMap => _page == 0;
  bool get _isLast => _page == _pageCount - 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    if (page < 0 || page >= _pageCount) return;
    VauletoMotion.selectionHaptic();
    if ((page - _page).abs() > 1) {
      // Far jumps: cut straight there rather than scroll past every step.
      _controller.jumpToPage(page);
    } else {
      _controller.animateToPage(
        page,
        duration: VauletoMotion.normal,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _jumpToSection(GuideSection section) {
    final i = guideSteps.indexWhere((s) => s.section == section);
    if (i >= 0) _goTo(i + 1);
  }

  void _close() => Navigator.of(context).maybePop();

  Future<void> _showSections() async {
    final current = _onMap ? null : guideSteps[_page - 1].section;
    final picked = await showModalBottomSheet<GuideSection>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  'Jump to',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final s in guideSections)
                ListTile(
                  leading: Icon(s.icon),
                  title: Text(s.name),
                  selected: s == current,
                  trailing: s == current ? const Icon(LucideIcons.check) : null,
                  onTap: () => Navigator.pop(ctx, s),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) _jumpToSection(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final step = _onMap ? null : guideSteps[_page - 1];
    final progress = _page / (_pageCount - 1);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: _close,
        ),
        title: const Text('How to use Vauleto'),
        actions: [
          IconButton(
            key: const ValueKey('guide-sections'),
            tooltip: 'All sections',
            icon: const Icon(LucideIcons.listTree),
            onPressed: _showSections,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // Where you are: section name, step count and a progress bar.
            AnimatedSize(
              duration: VauletoMotion.normal,
              curve: Curves.easeOutCubic,
              child: step == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: AnimatedSwitcher(
                                    duration: VauletoMotion.fast,
                                    child: _SectionChip(
                                      key: ValueKey(step.section.name),
                                      section: step.section,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Step $_page of ${guideSteps.length}',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TweenAnimationBuilder<double>(
                            tween: Tween(end: progress),
                            duration: VauletoMotion.normal,
                            curve: Curves.easeOutCubic,
                            builder: (context, v, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: v,
                                minHeight: 6,
                                backgroundColor: cs.surfaceContainerHighest,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _pageCount,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return _SectionMap(
                      onPick: _jumpToSection,
                      onShowWelcome: widget.onShowWelcome,
                    );
                  }
                  return _StepPage(
                    key: ValueKey('guide-step-$i'),
                    step: guideSteps[i - 1],
                    active: i == _page,
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: _onMap
                  ? SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const ValueKey('guide-start'),
                        icon: const Icon(Icons.arrow_forward_rounded),
                        label: const Text('Start the tour'),
                        onPressed: () => _goTo(1),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('guide-back'),
                            icon: const Icon(Icons.arrow_back_rounded),
                            label: const Text('Back'),
                            onPressed: () => _goTo(_page - 1),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            key: const ValueKey('guide-next'),
                            icon: Icon(
                              _isLast
                                  ? Icons.check_rounded
                                  : Icons.arrow_forward_rounded,
                            ),
                            label: Text(_isLast ? 'Done' : 'Next'),
                            onPressed: _isLast
                                ? () {
                                    VauletoMotion.mediumHaptic();
                                    _close();
                                  }
                                : () => _goTo(_page + 1),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionChip extends StatelessWidget {
  final GuideSection section;

  const _SectionChip({super.key, required this.section});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: ShapeDecoration(
        color: cs.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(section.icon, size: 16, color: cs.onPrimaryContainer),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              section.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: cs.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The first page: every section, tap one to jump there.
class _SectionMap extends StatelessWidget {
  final ValueChanged<GuideSection> onPick;
  final VoidCallback? onShowWelcome;

  const _SectionMap({required this.onPick, this.onShowWelcome});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      children: [
        Text(
          'A short tour of everything Vauleto can do. Follow it step by step, or tap a topic to go straight there.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: cs.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        for (final (i, s) in guideSections.indexed)
          StaggeredEntrance(
            index: i,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => onPick(s),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            s.icon,
                            size: 20,
                            color: cs.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.name,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                guideSteps
                                    .where((g) => g.section == s)
                                    .map((g) => g.title)
                                    .join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (onShowWelcome != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: onShowWelcome,
                child: const Text('See the welcome again'),
              ),
            ),
          ),
      ],
    );
  }
}

/// One step: a picture of the screen, a title and a short explanation.
class _StepPage extends StatelessWidget {
  final GuideStep step;
  final bool active;

  const _StepPage({super.key, required this.step, required this.active});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight - 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // The picture is decoration; the text below says it all.
              ExcludeSemantics(
                child: IgnorePointer(
                  child: AnimatedScale(
                    scale: active ? 1 : 0.94,
                    duration: VauletoMotion.normal,
                    curve: Curves.easeOutCubic,
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(
                        minHeight: 220,
                        maxWidth: 440,
                      ),
                      padding: const EdgeInsets.all(18),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      // Only the step in view plays its clip.
                      child: TickerMode(enabled: active, child: step.visual()),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                step.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text.rich(
                guideRichText(
                  step.body,
                  theme.textTheme.bodyLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.45,
                  ),
                  cs.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Turns "Tap *Add*" into text with "Add" in bold.
TextSpan guideRichText(String text, TextStyle? style, Color strong) {
  final parts = text.split('*');
  return TextSpan(
    style: style,
    children: [
      for (var i = 0; i < parts.length; i++)
        TextSpan(
          text: parts[i],
          style: i.isOdd
              ? TextStyle(fontWeight: FontWeight.w700, color: strong)
              : null,
        ),
    ],
  );
}
