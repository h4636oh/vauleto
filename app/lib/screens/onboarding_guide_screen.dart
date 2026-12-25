import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../security/native_bridge.dart';
import '../widgets/guide_clips.dart';
import '../widgets/vauleto_app_icon.dart';
import 'backup_screen.dart';
import '../widgets/motion.dart';
import 'guide/walkthrough_screen.dart';

/// The welcome shown on first run: six short pages, each a looping clip of
/// a simplified Vauleto with a title and a line or two. Skip, Back and
/// Next are always there; the last page offers the full walkthrough, "How
/// to use Vauleto". From Settings › Guide, [show] opens the walkthrough
/// straight away (it can replay this welcome).
class OnboardingGuideScreen extends StatefulWidget {
  final bool isFirstLaunch;

  const OnboardingGuideScreen({super.key, this.isFirstLaunch = false});

  static const String _keyHasSeen = 'has_seen_vaulet_onboarding_v2';

  /// True while the first-run welcome is open. Every unlock checks for a
  /// first launch, and unlocking again (say after reopening the app from
  /// the launcher) must not stack a second welcome on the first.
  static bool _welcomeOpen = false;

  @visibleForTesting
  static bool get welcomeOpen => _welcomeOpen;

  /// Opens the welcome on first launch.
  static Future<void> showIfFirstLaunch(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final hasSeen = prefs.getBool(_keyHasSeen) ?? false;
    if (!hasSeen && !_welcomeOpen && context.mounted) {
      show(context, isFirstLaunch: true);
    }
  }

  /// First launch: the welcome. Otherwise: the walkthrough, which can
  /// replay the welcome from its first page.
  static void show(BuildContext context, {bool isFirstLaunch = false}) {
    if (isFirstLaunch) {
      if (_welcomeOpen) return;
      _welcomeOpen = true;
      VauletoMotion.push(
        context,
        const OnboardingGuideScreen(isFirstLaunch: true),
      );
    } else {
      VauletoMotion.push(context, const _WalkthroughWithWelcome());
    }
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyHasSeen, true);
  }

  @override
  State<OnboardingGuideScreen> createState() => _OnboardingGuideScreenState();
}

/// The walkthrough as opened from Settings, with "See the welcome again".
class _WalkthroughWithWelcome extends StatelessWidget {
  const _WalkthroughWithWelcome();

  @override
  Widget build(BuildContext context) {
    return WalkthroughScreen(
      onShowWelcome: () => Navigator.of(
        context,
      ).pushReplacement(_fadeRoute(const OnboardingGuideScreen())),
    );
  }
}

Route<void> _fadeRoute(Widget page) => PageRouteBuilder<void>(
  transitionDuration: VauletoMotion.normal,
  reverseTransitionDuration: VauletoMotion.fast,
  pageBuilder: (context, animation, secondaryAnimation) => page,
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
);

class _WelcomePage {
  final Widget Function() visual;
  final String title;
  final String body;

  /// Marks a page about something most people can skip.
  final bool optional;

  const _WelcomePage(
    this.visual,
    this.title,
    this.body, {
    this.optional = false,
  });
}

/// First run: value and the privacy promise first, then the four things
/// people do most, each as a short looping clip, then the choices. The rest lives in the full
/// tour ("Show me around", or Settings › Guide) and in each screen's own help.
final _welcomePages = [
  _WelcomePage(
    () => const GuideWelcomeClip(),
    'Welcome to Vauleto',
    'Your IDs and papers in one place, encrypted on this phone. No account, no cloud.',
  ),
  _WelcomePage(
    () => const GuideScanClip(),
    'Scan to add',
    'Tap *+*, then *Auto*, and scan. The name, numbers and expiry date fill in.',
  ),
  _WelcomePage(
    () => const GuideFindCopyClip(),
    'Find it, copy it',
    'Search at the top. Swipe a document right and tap *Copy*.',
  ),
  _WelcomePage(
    () => const GuideMaskShareClip(),
    'Share only what\'s needed',
    'Tick the parts to send, and black out numbers with *Mask*.',
  ),
  _WelcomePage(
    () => const GuideKeepSafeClip(),
    'Locked and backed up',
    'Vauleto locks when you leave. Backups are files only your password opens.',
  ),
  _WelcomePage(
    () => const GuideLinkClip(),
    'Use it on your computer',
    'Pair a browser in *Settings* › *Browser link* to send fields over Wi-Fi.',
    optional: true,
  ),
  // The choices get a page of their own: start fresh, take the tour, or
  // bring documents over from a backup (and, on first launch, the license).
  _WelcomePage(
    () => const Padding(
      padding: EdgeInsets.symmetric(vertical: 28),
      child: VauletoAppIcon(size: 120),
    ),
    'You\'re all set',
    'Start with an empty vault, or bring your documents over from a backup.',
  ),
];

class _OnboardingGuideScreenState extends State<OnboardingGuideScreen> {
  final PageController _controller = PageController();
  int _page = 0;

  /// On first launch the license must be accepted before the app opens.
  bool _accepted = false;

  bool get _isLast => _page == _welcomePages.length - 1;
  bool get _needsAccept => widget.isFirstLaunch && !_accepted;

  @override
  void dispose() {
    if (widget.isFirstLaunch) OnboardingGuideScreen._welcomeOpen = false;
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    // Skipping counts as seen too, so the welcome never loops.
    OnboardingGuideScreen.markSeen();
    Navigator.of(context).maybePop();
  }

  void _showMeAround() {
    OnboardingGuideScreen.markSeen();
    VauletoMotion.mediumHaptic();
    Navigator.of(
      context,
    ).pushReplacement(_fadeRoute(const WalkthroughScreen(initialPage: 1)));
  }

  /// Starting on a new phone: go straight to restoring a backup.
  void _restore() {
    OnboardingGuideScreen.markSeen();
    VauletoMotion.mediumHaptic();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const BackupScreen(restoreOnly: true),
      ),
    );
  }

  void _goTo(int page) {
    if (page < 0 || page >= _welcomePages.length) return;
    VauletoMotion.selectionHaptic();
    if ((page - _page).abs() > 1) {
      // Skip: cut straight there rather than scroll past every page.
      _controller.jumpToPage(page);
    } else {
      _controller.animateToPage(
        page,
        duration: VauletoMotion.normal,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return PopScope(
      canPop: !_needsAccept,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Back (top left) from the second page on; Skip (top right)
              // until the last page, which has its own choices. On first
              // launch Skip jumps to that page, where the license is.
              SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      AnimatedOpacity(
                        opacity: _page > 0 ? 1 : 0,
                        duration: VauletoMotion.fast,
                        child: IgnorePointer(
                          ignoring: _page == 0,
                          child: IconButton(
                            key: const ValueKey('welcome-back'),
                            tooltip: 'Back',
                            icon: const Icon(Icons.arrow_back_rounded),
                            onPressed: () => _goTo(_page - 1),
                          ),
                        ),
                      ),
                      const Spacer(),
                      AnimatedOpacity(
                        opacity: _isLast ? 0 : 1,
                        duration: VauletoMotion.fast,
                        child: IgnorePointer(
                          ignoring: _isLast,
                          child: TextButton(
                            key: const ValueKey('welcome-skip'),
                            onPressed: widget.isFirstLaunch
                                ? () => _goTo(_welcomePages.length - 1)
                                : _close,
                            child: const Text('Skip'),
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
                  itemCount: _welcomePages.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (context, i) {
                    final p = _welcomePages[i];
                    return _WelcomeBody(page: p, active: i == _page);
                  },
                ),
              ),
              Semantics(
                label: 'Page ${_page + 1} of ${_welcomePages.length}',
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _welcomePages.length; i++)
                        AnimatedContainer(
                          duration: VauletoMotion.fast,
                          curve: Curves.easeOutCubic,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          width: i == _page ? 24 : 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: i == _page ? cs.primary : cs.outlineVariant,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: AnimatedSwitcher(
                  duration: VauletoMotion.normal,
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SizeTransition(
                      sizeFactor: animation,
                      alignment: Alignment.bottomCenter,
                      child: child,
                    ),
                  ),
                  child: _isLast ? _lastButtons(theme) : _nextButton(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nextButton() {
    return SizedBox(
      key: const ValueKey('next'),
      width: double.infinity,
      child: FilledButton.icon(
        key: const ValueKey('welcome-next'),
        icon: const Icon(Icons.arrow_forward_rounded),
        label: const Text('Next'),
        onPressed: () => _goTo(_page + 1),
      ),
    );
  }

  Widget _lastButtons(ThemeData theme) {
    final cs = theme.colorScheme;
    return Column(
      key: const ValueKey('last'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Read, accept, then choose: the choices stay off until accepted.
        if (widget.isFirstLaunch) ...[
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Vauleto is free software under the GNU GPL v3.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => NativeBridge.launchUrl(
                  'https://www.gnu.org/licenses/gpl-3.0.html',
                ),
                child: const Text('Read the license'),
              ),
            ],
          ),
          CheckboxListTile(
            key: const ValueKey('welcome-accept'),
            value: _accepted,
            onChanged: (v) => setState(() => _accepted = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('I accept the license'),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('welcome-get-started'),
            onPressed: _needsAccept
                ? null
                : () {
                    VauletoMotion.mediumHaptic();
                    _close();
                  },
            child: const Text('Get started'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const ValueKey('welcome-show-around'),
            icon: const Icon(Icons.map_outlined),
            label: const Text('Show me around'),
            onPressed: _needsAccept ? null : _showMeAround,
          ),
        ),
        if (widget.isFirstLaunch)
          TextButton.icon(
            key: const ValueKey('welcome-restore'),
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Restore from a backup'),
            onPressed: _needsAccept ? null : _restore,
          ),
      ],
    );
  }
}

class _WelcomeBody extends StatelessWidget {
  final _WelcomePage page;
  final bool active;

  const _WelcomeBody({required this.page, required this.active});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Only the page in view plays its clip.
              TickerMode(
                enabled: active,
                child: AnimatedScale(
                  scale: active ? 1 : 0.92,
                  duration: VauletoMotion.slow,
                  curve: Curves.easeOutCubic,
                  child: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxWidth: 440),
                    padding: const EdgeInsets.all(12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: page.visual(),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              if (page.optional) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: ShapeDecoration(
                    color: cs.secondaryContainer,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    'Optional',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cs.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                page.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Text.rich(
                  guideRichText(
                    page.body,
                    theme.textTheme.bodyLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                    cs.onSurface,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
