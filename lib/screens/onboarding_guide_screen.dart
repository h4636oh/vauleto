import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../security/native_bridge.dart';

class OnboardingGuideScreen extends StatefulWidget {
  const OnboardingGuideScreen({super.key});

  static const String _keyHasSeen = 'has_seen_vaulet_onboarding_v2';

  /// Automatically opens the full-page guide on first launch.
  static Future<void> showIfFirstLaunch(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final hasSeen = prefs.getBool(_keyHasSeen) ?? false;
    if (!hasSeen && context.mounted) {
      show(context);
    }
  }

  /// Navigates to the full-page guide screen.
  static void show(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const OnboardingGuideScreen(),
      ),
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

  final List<Map<String, dynamic>> _pages = const [
    {
      'icon': Icons.security_rounded,
      'title': 'Hardware Security & Zero Network',
      'subtitle': 'AES-256-GCM & Complete Offline Isolation',
      'description':
          'Vaulet operates 100% offline without internet permission (android.permission.INTERNET is strictly omitted). Credentials and files are hardware-encrypted via Android KeyStore AES-256-GCM, and protected by FLAG_SECURE window masking against screenshots.',
      'type': 'info',
    },
    {
      'icon': Icons.keyboard_rounded,
      'title': 'Native Custom Keyboard (IME)',
      'subtitle': 'Biometric-Locked Direct Text Pasting',
      'description':
          'Switch to Vaulet Keyboard in any focused input field. After biometric unlock, tap any pinned credential to insert text directly without needing manual clipboard pasting.',
      'type': 'keyboard_setup',
    },
    {
      'icon': Icons.share_rounded,
      'title': 'System Share & Document OCR',
      'subtitle': 'Direct Media Receiver & Offline Text Extraction',
      'description':
          'Share photos (image/*) and PDF documents (application/pdf) directly into Vaulet from Gallery, Files, or Web Browsers. Run on-device OCR text selection to pre-fill vault records.',
      'type': 'info',
    },
    {
      'icon': Icons.style_rounded,
      'title': 'Quick Settings Tile & Offline Backups',
      'subtitle': '1-Tap Tile Copy & Argon2id Encrypted Archives',
      'description':
          'Copy pinned credentials directly from Android Quick Settings with 30s auto-clearing sensitive clipboard metadata. Export or import Argon2id password-protected .vault archives.',
      'type': 'info',
    },
    {
      'icon': Icons.gavel_rounded,
      'title': 'GNU GPL v2 License & Agreement',
      'subtitle': 'Terms of Use & Privacy Policy',
      'description':
          'Vaulet is free open-source software licensed under the GNU General Public License v2 (GPL v2). Software is provided "AS IS" without warranty. The developer is not liable for data loss or forgotten passwords.',
      'type': 'license_agreement',
    },
  ];

  void _finishOnboarding() {
    if (!_agreedToTerms) return;
    OnboardingGuideScreen.markSeen();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLastPage = _currentPage == _pages.length - 1;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false, // Remove back arrow as requested
        title: Text('Vaulet Guide (${_currentPage + 1}/${_pages.length})'),
        actions: [
          if (!isLastPage)
            TextButton(
              onPressed: () {
                _pageController.animateToPage(
                  _pages.length - 1,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                );
              },
              child: const Text('Skip to Terms'),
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
                            if (pageType == 'keyboard_setup') ...[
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
                                  title: const Text('Optional Setup: Enable Keyboard'),
                                  subtitle: const Text('Tap to open Android Settings and toggle Vaulet Keyboard on'),
                                  trailing: const Icon(Icons.chevron_right_rounded),
                                  onTap: () {
                                    NativeBridge.openInputMethodSettings();
                                  },
                                ),
                              ),
                            ],
                            if (pageType == 'license_agreement') ...[
                              const SizedBox(height: 16),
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
                                    'I agree to the GNU GPL v2 License Terms, Privacy Policy & Disclaimer of Liability',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  subtitle: const Text(
                                    'Required before continuing. Vaulet is 100% offline; you maintain sole responsibility for your local vault archives.',
                                  ),
                                  onChanged: (val) {
                                    setState(() {
                                      _agreedToTerms = val ?? false;
                                    });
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
                        _pageController.previousPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        );
                      },
                    )
                  else
                    const SizedBox(width: 90),
                  FilledButton.icon(
                    icon: Icon(
                      isLastPage ? Icons.check_circle_outline_rounded : Icons.arrow_forward_rounded,
                      size: 18,
                    ),
                    label: Text(isLastPage ? 'Agree & Get Started' : 'Next'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: isLastPage
                        ? (_agreedToTerms ? _finishOnboarding : null)
                        : () {
                            _pageController.nextPage(
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeInOut,
                            );
                          },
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
