import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/vaulet_app_icon.dart';

class OnboardingGuideScreen extends StatefulWidget {
  const OnboardingGuideScreen({super.key});

  static const String _keyHasSeen = 'has_seen_vaulet_onboarding_v1';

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

  final List<Map<String, dynamic>> _pages = const [
    {
      'icon': Icons.security_rounded,
      'title': 'Hardware-Backed Security',
      'subtitle': 'Zero Network & Local Encryption',
      'description':
          'Vaulet operates completely offline without internet permissions. Payloads are encrypted using AES-256-GCM with hardware keys stored in Android KeyStore.',
    },
    {
      'icon': Icons.fingerprint_rounded,
      'title': 'Biometric Protection',
      'subtitle': 'App Lock & Secret Reveal Gates',
      'description':
          'Vaulet locks automatically when closed. Biometric authentication or system PIN is required to unlock the application and unmask obscured secret values (••••••••).',
    },
    {
      'icon': Icons.style_rounded,
      'title': 'Quick Settings Tile',
      'subtitle': 'Direct Authenticated Copying',
      'description':
          'Pin credentials directly to your Android Quick Settings tile. Tapping copies items with sensitive clip metadata (EXTRA_IS_SENSITIVE) and auto-clears after 30 seconds.',
    },
    {
      'icon': Icons.schema_rounded,
      'title': 'Structured Schema',
      'subtitle': 'Enforced Up to Depth 2',
      'description':
          'Organize entries into Root Keys (Depth 0), Lists or Sub-Key Groups (Depth 1), and leaf values (Depth 2). Real-time schema validation keeps UI clean.',
    },
    {
      'icon': Icons.import_export_rounded,
      'title': 'Encrypted Backup & Restore',
      'subtitle': 'Argon2id Master Password Derivation',
      'description':
          'Export and import password-protected .vault archives using Argon2id key derivation for safe, consistent offline backup and device migration.',
    },
  ];

  void _finishOnboarding() {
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
        title: Row(
          children: [
            const VauletAppIcon(size: 24),
            const SizedBox(width: 8),
            Text('Vaulet Guide (${_currentPage + 1}/${_pages.length})'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _finishOnboarding,
            child: const Text('Skip'),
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
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(32),
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                item['icon'] as IconData,
                                size: 84,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 36),
                            Text(
                              item['title'] as String,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              item['subtitle'] as String,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Card(
                              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(20.0),
                                child: Text(
                                  item['description'] as String,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ),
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
            const SizedBox(height: 20),
            // Bottom Controls
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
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
                    label: Text(isLastPage ? 'Get Started' : 'Next'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: () {
                      if (isLastPage) {
                        _finishOnboarding();
                      } else {
                        _pageController.nextPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        );
                      }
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
