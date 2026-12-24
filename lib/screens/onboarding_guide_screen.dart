import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../security/native_bridge.dart';
import '../widgets/guide_art.dart';
import '../widgets/motion.dart';
import 'guide/walkthrough_screen.dart';

/// The welcome (three short pages) shown on first run. Its last page offers
/// the walkthrough, "How to use Vauleto". From Settings → Guide, [show]
/// opens the walkthrough straight away.
class OnboardingGuideScreen extends StatefulWidget {
  final bool isFirstLaunch;

  const OnboardingGuideScreen({super.key, this.isFirstLaunch = false});

  static const String _keyHasSeen = 'has_seen_vaulet_onboarding_v2';

  /// Opens the welcome on first launch.
  static Future<void> showIfFirstLaunch(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final hasSeen = prefs.getBool(_keyHasSeen) ?? false;
    if (!hasSeen && context.mounted) {
      show(context, isFirstLaunch: true);
    }
  }

  /// First launch: the welcome. Otherwise: the walkthrough, which can
  /// replay the welcome from its first page.
  static void show(BuildContext context, {bool isFirstLaunch = false}) {
    if (isFirstLaunch) {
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
  final WelcomeArt Function() art;
  final String title;
  final String body;

  const _WelcomePage(this.art, this.title, this.body);
}

final _welcomePages = [
  _WelcomePage(
    WelcomeArt.vault,
    'Welcome to Vauleto',
    'Your IDs, cards and papers in one place, ready whenever you need a number.',
  ),
  _WelcomePage(
    WelcomeArt.privacy,
    'Only on this phone',
    'Everything is encrypted and opens with your fingerprint or PIN. No account, no cloud.',
  ),
  _WelcomePage(
    WelcomeArt.scan,
    'Add your first document',
    'Tap Add, then Auto, and scan it. Vauleto fills in the name, numbers and expiry date for you.',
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

  void _goTo(int page) {
    VauletoMotion.selectionHaptic();
    _controller.animateToPage(
      page,
      duration: VauletoMotion.normal,
      curve: Curves.easeOutCubic,
    );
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
              // Skip sits top right until the last page, which has its own choices.
              // On first launch it jumps to that page, where the license is.
              SizedBox(
                height: 56,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: AnimatedOpacity(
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
              Row(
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
        if (widget.isFirstLaunch) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('welcome-accept'),
            value: _accepted,
            onChanged: (v) => setState(() => _accepted = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('I accept the license'),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Vauleto is free software under the GNU GPL v2.',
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
                  'https://www.gnu.org/licenses/gpl-2.0.html',
                ),
                child: const Text('Read the license'),
              ),
            ],
          ),
        ],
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
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: active ? 1 : 0.88,
                duration: VauletoMotion.slow,
                curve: Curves.easeOutCubic,
                child: page.art(),
              ),
              const SizedBox(height: 32),
              Text(
                page.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                page.body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
