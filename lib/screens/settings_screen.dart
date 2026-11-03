import 'package:flutter/material.dart';
import '../security/native_bridge.dart';
import '../widgets/brand_icons.dart';
import '../widgets/vaulet_app_icon.dart';
import '../widgets/motion.dart';
import 'onboarding_guide_screen.dart';
import 'backup_screen.dart';

class SettingsScreen extends StatefulWidget {
  final bool isEmbedded;
  const SettingsScreen({super.key, this.isEmbedded = false});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: const Text('Settings'),
            ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // App Header Badge
          Card(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const VauletAppIcon(size: 54),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vaulet',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Version 1.0.0 · Local AES-256-GCM vault',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Section: Data & Backup
          Text(
            'Data Management',
            style: theme.textTheme.titleSmall?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.import_export_rounded, color: colorScheme.primary),
                  title: const Text('Offline Backup & Restore'),
                  subtitle: const Text('Export or import Argon2id password-protected .vault archives'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    VauletMotion.selectionHaptic();
                    VauletMotion.push(context, const BackupScreen());
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Section: Help & Information
          Text(
            'Help & Information',
            style: theme.textTheme.titleSmall?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.menu_book_rounded, color: colorScheme.primary),
                  title: const Text('Interactive Vaulet Guide'),
                  subtitle: const Text('Step-by-step tour explaining security & features'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    OnboardingGuideScreen.show(context);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.gavel_rounded, color: colorScheme.primary),
                  title: const Text('GNU GPL v2 License'),
                  subtitle: const Text('View open-source license & terms'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    NativeBridge.launchUrl('https://www.gnu.org/licenses/gpl-2.0.html');
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Section: Developer Info
          Text(
            'Developer Info',
            style: theme.textTheme.titleSmall?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.person_rounded, color: colorScheme.primary),
                  title: const Text('Deepanshu Choudhary'),
                  subtitle: const Text('Developer & Creator'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: GithubIcon(size: 24, color: colorScheme.primary),
                  title: const Text('GitHub'),
                  subtitle: const Text('github.com/h4636oh'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    NativeBridge.launchUrl('https://github.com/h4636oh');
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.language_rounded, color: colorScheme.primary),
                  title: const Text('Website'),
                  subtitle: const Text('h4636oh.com'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    NativeBridge.launchUrl('https://h4636oh.com');
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.email_rounded, color: colorScheme.primary),
                  title: const Text('Email'),
                  subtitle: const Text('the.pan.shu.4636@gmail.com'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    NativeBridge.launchUrl('mailto:the.pan.shu.4636@gmail.com');
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: InstagramIcon(size: 24, color: colorScheme.primary),
                  title: const Text('Instagram'),
                  subtitle: const Text('@the.pan.shu'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    NativeBridge.launchUrl('https://instagram.com/the.pan.shu');
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
