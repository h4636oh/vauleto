import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import '../widgets/motion.dart';
import '../widgets/settings_tiles.dart';

/// Settings › Theme: light or dark, then the colour palette.
class ThemeScreen extends ConsumerWidget {
  const ThemeScreen({super.key});

  static const _modes = <(ThemeMode, IconData, String, String?)>[
    (ThemeMode.system, LucideIcons.smartphone, 'System', 'Follow the phone'),
    (ThemeMode.light, LucideIcons.sun, 'Light', null),
    (ThemeMode.dark, LucideIcons.moon, 'Dark', null),
  ];

  /// The row subtitle on the Settings screen: "Dynamic · System".
  static String summary(ThemeSettings s) {
    final choices = themeChoices();
    final name = choices.firstWhere((c) => c.$1 == s.themeId, orElse: () => choices.first).$2;
    final mode = _modes.firstWhere((m) => m.$1 == s.mode).$3;
    return '$name · $mode';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeProvider);
    final controller = ref.read(themeProvider.notifier);
    final theme = Theme.of(context);
    final brightness = theme.brightness;

    return Scaffold(
      appBar: AppBar(title: const Text('Theme')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsIntro('Choose light or dark, and the colours of the app.'),
          const SettingsSectionHeader('Mode'),
          SettingsGroup(
            children: [
              for (final (mode, icon, title, subtitle) in _modes)
                SettingsRadioTile(
                  icon: icon,
                  title: title,
                  subtitle: subtitle,
                  selected: settings.mode == mode,
                  onTap: () => controller.setMode(mode),
                ),
            ],
          ),
          const SettingsSectionHeader('Colour'),
          SettingsGroup(
            children: [
              SettingsBlock(
                child: GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.82,
                  children: [
                    for (final (id, name) in themeChoices())
                      _ThemeSwatch(
                        name: name,
                        scheme: id == settings.themeId ? theme.colorScheme : AppTheme.scheme(id, brightness),
                        selected: id == settings.themeId,
                        onTap: () {
                          VauletoMotion.selectionHaptic();
                          controller.setTheme(id);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SettingsFooter('Dynamic uses the colours of your wallpaper.'),
        ],
      ),
    );
  }
}

/// A miniature of the app in a theme: background, a raised card, accent dot.
class _ThemeSwatch extends StatelessWidget {
  final String name;
  final ColorScheme scheme;
  final bool selected;
  final VoidCallback onTap;
  const _ThemeSwatch({required this.name, required this.scheme, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: AnimatedContainer(
                duration: VauletoMotion.fast,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 3 : 1),
                ),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 2; i++) ...[
                      Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(radius: 6, backgroundColor: i == 0 ? scheme.primary : scheme.tertiary),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Container(
                                height: 5,
                                decoration: BoxDecoration(
                                  color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    const Spacer(),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: selected ? Icon(Icons.check_rounded, size: 16, color: scheme.onPrimaryContainer) : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
          ),
        ],
      ),
    );
  }
}
