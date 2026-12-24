import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../security/native_bridge.dart';
import '../widgets/motion.dart';

class OnboardingGuideScreen extends StatefulWidget {
  final bool isFirstLaunch;

  const OnboardingGuideScreen({
    super.key,
    this.isFirstLaunch = false,
  });

  static const String _keyHasSeen = 'has_seen_vaulet_onboarding_v2';

  /// Automatically opens the full-page guide on first launch.
  static Future<void> showIfFirstLaunch(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final hasSeen = prefs.getBool(_keyHasSeen) ?? false;
    if (!hasSeen && context.mounted) {
      show(context, isFirstLaunch: true);
    }
  }

  /// Navigates to the full-page guide screen.
  static void show(BuildContext context, {bool isFirstLaunch = false}) {
    VauletoMotion.push(
      context,
      OnboardingGuideScreen(isFirstLaunch: isFirstLaunch),
    );
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyHasSeen, true);
  }

  @override
  State<OnboardingGuideScreen> createState() => _OnboardingGuideScreenState();
}

class _OnboardingGuideScreenState extends State<OnboardingGuideScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _agreedToTerms = false;

  static const List<Map<String, dynamic>> _featurePages = [
    {
      'icon': Icons.document_scanner_rounded,
      'title': 'Scan once, find it forever',
      'subtitle': 'IDs, bills, certificates, policies',
      'description':
          'Tap Add and scan a document or pick a photo or PDF. Vauleto reads the text on your phone so names and numbers become fields you can search and copy.',
      'type': 'info',
    },
    {
      'icon': Icons.content_copy_rounded,
      'title': 'Numbers in one tap',
      'subtitle': 'Search · tap to copy · auto-clearing clipboard',
      'description':
          'Search for “passport” or the last digits of a number. Tap any field to copy it; the clipboard clears itself after 30 seconds.',
      'type': 'info',
    },
    {
      'icon': Icons.keyboard_rounded,
      'title': 'Fill forms from Gboard',
      'subtitle': 'Optional · works with your normal keyboard',
      'description':
          'Turn on Vauleto Autofill and your document fields appear as chips above Gboard in any app. Confirm with fingerprint or screen lock to fill.',
      'type': 'autofill_setup',
    },
    {
      'icon': Icons.lock_rounded,
      'title': 'Private by design',
      'subtitle': 'Encrypted · offline · your backups',
      'description':
          'Everything is encrypted on this phone with AES-256-GCM and never uploaded. Make a password-protected backup from Settings → Backup and restore.',
      'type': 'info',
    },
  ];

  List<Map<String, dynamic>> get _pages {
    if (widget.isFirstLaunch) {
      return [
        const {
          'icon': Icons.gavel_rounded,
          'title': 'GNU GPL v2 License & Agreement',
          'subtitle': 'Terms of Use & Open Source License',
          'type': 'license_agreement',
        },
        ..._featurePages,
      ];
    }
    return _featurePages;
  }

  void _finishOnboarding() {
    OnboardingGuideScreen.markSeen();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _skipOrClose() {
    // Skipping still marks seen so first-launch does not loop forever.
    OnboardingGuideScreen.markSeen();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Widget _buildBulletPoint(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String desc,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLastPage = _currentPage == _pages.length - 1;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text('Vauleto Guide (${_currentPage + 1}/${_pages.length})'),
        actions: [
          TextButton(
            onPressed: _skipOrClose,
            child: Text(widget.isFirstLaunch ? 'Skip' : 'Close'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Full Page Carousel
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _pages.length,
                onPageChanged: (idx) {
                  setState(() {
                    _currentPage = idx;
                  });
                },
                itemBuilder: (ctx, index) {
                  final item = _pages[index];
                  final pageType = item['type'] as String;

                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(28),
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                item['icon'] as IconData,
                                size: 72,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              item['title'] as String,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              item['subtitle'] as String,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            if (pageType == 'license_agreement') ...[
                              Card(
                                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(16.0),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildBulletPoint(
                                        context,
                                        icon: Icons.code_rounded,
                                        title: '1. Free & Open Source (GNU GPL v2)',
                                        desc:
                                            'Vauleto is licensed under the GNU General Public License v2. Free to use, inspect, and modify.',
                                      ),
                                      const SizedBox(height: 12),
                                      _buildBulletPoint(
                                        context,
                                        icon: Icons.wifi_off_rounded,
                                        title: '2. Offline by design',
                                        desc:
                                            'Release builds omit INTERNET. Secrets stay on-device; you are responsible for backups and device security.',
                                      ),
                                      const SizedBox(height: 12),
                                      _buildBulletPoint(
                                        context,
                                        icon: Icons.shield_outlined,
                                        title: '3. Provided "AS IS" Without Warranty',
                                        desc:
                                            'Software is provided without guarantee. Developer is not liable for data loss or lost passcodes.',
                                      ),
                                      const SizedBox(height: 12),
                                      _buildBulletPoint(
                                        context,
                                        icon: Icons.backup_rounded,
                                        title: '4. Local Vault Responsibility',
                                        desc:
                                            'You maintain sole responsibility for exporting and backing up your local encrypted archives.',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                label: const Text('Read Full GNU GPL v2 License'),
                                onPressed: () {
                                  NativeBridge.launchUrl('https://www.gnu.org/licenses/gpl-2.0.html');
                                },
                              ),
                              const SizedBox(height: 12),
                              Card(
                                color: colorScheme.surfaceContainerHigh,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                    color: _agreedToTerms ? colorScheme.primary : colorScheme.outline,
                                    width: _agreedToTerms ? 1.5 : 1.0,
                                  ),
                                ),
                                child: CheckboxListTile(
                                  value: _agreedToTerms,
                                  activeColor: colorScheme.primary,
                                  title: Text(
                                    'I accept the GNU GPL v2 License & Terms',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  onChanged: (val) {
                                    setState(() {
                                      _agreedToTerms = val ?? false;
                                    });
                                  },
                                ),
                              ),
                            ] else ...[
                              Card(
                                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(18.0),
                                  child: Text(
                                    item['description'] as String,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (pageType == 'autofill_setup') ...[
                              const SizedBox(height: 16),
                              Card(
                                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(color: colorScheme.primary.withValues(alpha: 0.4)),
                                ),
                                child: ListTile(
                                  leading: Icon(Icons.touch_app_rounded, color: colorScheme.primary),
                                  title: const Text('Turn on Gboard suggestions'),
                                  subtitle: const Text('Pick “Vauleto Autofill” on the next screen'),
                                  trailing: const Icon(Icons.chevron_right_rounded),
                                  onTap: () {
                                    NativeBridge.openAutofillSettings();
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            // Page Indicator Dots
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                _pages.length,
                (idx) => AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  width: _currentPage == idx ? 24 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _currentPage == idx ? colorScheme.primary : colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Bottom Controls
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (_currentPage > 0)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('Back'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: () {
                        VauletoMotion.selectionHaptic();
                        _pageController.previousPage(
                          duration: VauletoMotion.normal,
                          curve: Curves.easeOutCubic,
                        );
                      },
                    )
                  else
                    const SizedBox(width: 90),
                  FilledButton.icon(
                    icon: Icon(
                      isLastPage ? Icons.check_rounded : Icons.arrow_forward_rounded,
                      size: 18,
                    ),
                    label: Text(isLastPage ? 'Got it' : 'Next'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: (_pages[_currentPage]['type'] == 'license_agreement' && !_agreedToTerms)
                        ? null
                        : (isLastPage
                            ? () {
                                VauletoMotion.mediumHaptic();
                                _finishOnboarding();
                              }
                            : () {
                                VauletoMotion.selectionHaptic();
                                _pageController.nextPage(
                                  duration: VauletoMotion.normal,
                                  curve: Curves.easeOutCubic,
                                );
                              }),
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
