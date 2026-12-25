// The screen shown while Vauleto is locked, in the style of Android's own
// lock pages (Files "Safe folder", Wallet): the app mark and wordmark in the
// middle, "Locked" under them, and one large tonal fingerprint button near
// the thumb. It only draws; when to prompt and what unlocking does stay with
// the caller (VaultHomeScreen).
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../screens/settings_screen.dart' show vauletoWordmarkFont;
import 'motion.dart';
import 'vauleto_app_icon.dart';

class VauletoLockScreen extends StatelessWidget {
  const VauletoLockScreen({super.key, required this.onUnlock, this.busy = false, this.error});

  /// Asks for the fingerprint or screen lock (the system prompt offers both).
  final VoidCallback onUnlock;

  /// An unlock is in progress (prompt open or vault decrypting).
  final bool busy;

  /// Shown above the button, in the theme's error colours.
  final String? error;

  /// Diameter of the unlock button.
  static const buttonSize = 88.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget enter(int index, Widget child) => still ? child : _Entrance(index: index, child: child);

    return Scaffold(
      key: const ValueKey('locked'),
      backgroundColor: cs.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        const SizedBox(height: 56),
                        enter(
                          0,
                          Semantics(
                            label: 'Vauleto',
                            image: true,
                            excludeSemantics: true,
                            child: const VauletoAppIcon(size: 72),
                          ),
                        ),
                        const SizedBox(height: 16),
                        enter(
                          1,
                          Text(
                            'Vauleto',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.displaySmall?.copyWith(
                              fontFamily: vauletoWordmarkFont,
                              fontWeight: FontWeight.w400,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        enter(
                          2,
                          Semantics(
                            header: true,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(LucideIcons.lock, size: 16, color: cs.onSurfaceVariant),
                                const SizedBox(width: 6),
                                Text(
                                  'Locked',
                                  style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        const SizedBox(height: 48),
                        AnimatedSize(
                          duration: still ? Duration.zero : VauletoMotion.normal,
                          curve: Curves.easeOutCubic,
                          child: error == null
                              ? const SizedBox(width: double.infinity)
                              : Padding(padding: const EdgeInsets.only(bottom: 24), child: _ErrorCard(error!)),
                        ),
                        enter(3, _UnlockButton(busy: busy, onUnlock: onUnlock, still: still)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The large round tonal button with "Unlock" under it; a spinner in the
/// circle while [busy].
class _UnlockButton extends StatelessWidget {
  const _UnlockButton({required this.busy, required this.onUnlock, required this.still});
  final bool busy;
  final VoidCallback onUnlock;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const size = VauletoLockScreen.buttonSize;
    return Semantics(
      button: true,
      enabled: !busy,
      label: busy ? 'Unlocking' : 'Unlock with fingerprint or screen lock',
      excludeSemantics: true,
      onTap: busy ? null : onUnlock,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: size,
            child: IconButton.filledTonal(
              key: const ValueKey('lock-unlock-button'),
              tooltip: 'Unlock',
              // Keeps its tonal colour while unlocking instead of greying out.
              onPressed: busy
                  ? () {}
                  : () {
                      VauletoMotion.selectionHaptic();
                      onUnlock();
                    },
              style: IconButton.styleFrom(
                fixedSize: const Size.square(size),
                shape: const CircleBorder(),
                backgroundColor: cs.secondaryContainer,
                foregroundColor: cs.onSecondaryContainer,
              ),
              icon: AnimatedSwitcher(
                duration: still ? Duration.zero : VauletoMotion.normal,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(scale: Tween<double>(begin: 0.8, end: 1).animate(anim), child: child),
                ),
                child: busy
                    ? SizedBox.square(
                        key: const ValueKey('unlocking'),
                        dimension: 36,
                        child: CircularProgressIndicator(strokeWidth: 3.5, color: cs.onSecondaryContainer),
                      )
                    : const Icon(Icons.fingerprint_rounded, key: ValueKey('unlock'), size: 44),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(busy ? 'Unlocking…' : 'Unlock', style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// An unlock or load error: error-container card, announced when it appears.
class _ErrorCard extends StatelessWidget {
  const _ErrorCard(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey('lock-error'),
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 20, color: cs.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One-shot fade and rise, staggered by [index].
class _Entrance extends StatelessWidget {
  const _Entrance({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: VauletoMotion.slow + Duration(milliseconds: 60 * index),
      curve: Interval((60 * index) / (VauletoMotion.slow.inMilliseconds + 60 * index), 1, curve: Curves.easeOutCubic),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 20), child: child),
      ),
      child: child,
    );
  }
}
