import 'package:flutter/material.dart';
import '../widgets/vaulet_app_icon.dart';
import 'onboarding_guide_screen.dart';
import 'backup_screen.dart';

class SettingsScreen extends StatelessWidget {
  final bool isEmbedded;
  const SettingsScreen({super.key, this.isEmbedded = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: isEmbedded ? null : AppBar(
        title: const Text('Settings & Info'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // App Header Badge
          Card(
            color: colorScheme.surfaceContainerHigh,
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
                          'Version 1.0.0 (Offline Security)',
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
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const BackupScreen()),
                    );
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
                  leading: Icon(Icons.security_rounded, color: colorScheme.primary),
                  title: const Text('Hardware-Backed Security'),
                  subtitle: const Text('Android KeyStore AES-256-GCM & FLAG_SECURE window protection'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.wifi_off_rounded, color: colorScheme.primary),
                  title: const Text('Zero Network Boundary'),
                  subtitle: const Text('android.permission.INTERNET is strictly omitted'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
