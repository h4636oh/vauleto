// Browser link's help pages: how to set up, having trouble, and how it keeps
// data safe. Plain settings rows, one idea per line.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_server.dart';
import '../security/native_bridge.dart';
import '../widgets/app_snack.dart';
import '../widgets/motion.dart';
import '../widgets/settings_tiles.dart';
import 'link_locked_info_screen.dart';

/// The three steps, as numbered rows.
class LinkSetupScreen extends StatelessWidget {
  const LinkSetupScreen({super.key});

  static const steps = [
    ('Turn on Browser link', 'On this page'),
    ('Open the extension on your computer', 'Vauleto Link for Chrome or Firefox. Choose "Pair with phone".'),
    ('Tap "Pair a new browser" and scan the code', 'The extension then finds this phone by itself'),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final number = Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onPrimaryContainer);
    return Scaffold(
      appBar: AppBar(title: const Text('How to set up')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsIntro('Pair once. After that, the browser connects by itself.'),
          SettingsGroup(
            children: [
              for (var i = 0; i < steps.length; i++)
                SettingsTile(
                  leading: CircleAvatar(
                    radius: 14,
                    backgroundColor: cs.primaryContainer,
                    child: Text('${i + 1}', style: number),
                  ),
                  title: steps[i].$1,
                  subtitle: steps[i].$2,
                ),
            ],
          ),
          const SettingsFooter('Both devices need to be on the same Wi-Fi, and Vauleto needs to be unlocked.'),
        ],
      ),
    );
  }
}

/// Tips, and this phone's address for the extension's manual entry.
class LinkTroubleScreen extends StatelessWidget {
  const LinkTroubleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final server = LinkServer.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Having trouble?')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsSectionHeader('Check these first'),
          const SettingsGroup(
            children: [
              SettingsTile(icon: LucideIcons.lockKeyholeOpen, title: 'Keep Vauleto open and unlocked'),
              SettingsTile(
                icon: LucideIcons.wifi,
                title: 'Use the same Wi-Fi on both',
                subtitle: 'Guest Wi-Fi often keeps devices apart',
              ),
              SettingsTile(
                icon: LucideIcons.monitorSmartphone,
                title: 'Still not found?',
                subtitle: 'In the extension, choose "Can\'t find your phone?" and enter the address below',
              ),
            ],
          ),
          const SettingsSectionHeader('This phone\'s address'),
          ValueListenableBuilder<LinkServerInfo?>(
            valueListenable: server.info,
            builder: (context, info, _) {
              if (info == null) {
                return const SettingsGroup(
                  children: [
                    SettingsTile(
                      icon: LucideIcons.wifiOff,
                      title: 'Browser link is off',
                      subtitle: 'Turn it on to get an address',
                    ),
                  ],
                );
              }
              if (info.addresses.isEmpty) {
                return SettingsGroup(
                  children: [
                    SettingsTile(
                      icon: LucideIcons.wifiOff,
                      title: 'Not on Wi-Fi',
                      subtitle: 'Join the same Wi-Fi as your computer, or turn on the hotspot',
                      trailing: IconButton(
                        tooltip: 'Check again',
                        icon: const Icon(LucideIcons.refreshCw),
                        onPressed: server.refreshAddresses,
                      ),
                    ),
                  ],
                );
              }
              return SettingsGroup(
                children: [
                  for (final a in info.addresses)
                    SettingsTile(
                      icon: LucideIcons.network,
                      title: a,
                      trailing: IconButton(
                        tooltip: 'Copy address',
                        icon: const Icon(LucideIcons.copy, size: 20),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: a));
                          await VauletoMotion.selectionHaptic();
                          if (!context.mounted) return;
                          // Android 13+ confirms clipboard writes itself.
                          final messenger = ScaffoldMessenger.of(context);
                          if (await NativeBridge.systemConfirmsCopy()) return;
                          showAppSnackOn(messenger, 'Address copied', icon: Icons.check_rounded);
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// What keeps the link private, one idea per row.
class LinkSafetyScreen extends StatelessWidget {
  const LinkSafetyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('How it keeps your data safe')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SettingsGroup(
            children: [
              const SettingsTile(
                icon: LucideIcons.wifi,
                title: 'Stays on your Wi-Fi',
                subtitle: 'Nothing goes through the internet',
              ),
              const SettingsTile(icon: LucideIcons.lock, title: 'Encrypted', subtitle: 'Every connection is encrypted'),
              const SettingsTile(
                icon: LucideIcons.scanQrCode,
                title: 'Only browsers you pair',
                subtitle: 'Pairing needs the code shown in your browser',
              ),
              const SettingsTile(
                icon: LucideIcons.bell,
                title: 'You see every connection',
                subtitle: 'A notice shows when a browser connects',
              ),
              const SettingsTile(
                icon: LucideIcons.lockKeyhole,
                title: 'Off while Vauleto is locked',
                subtitle: 'Unless you turn on Use while locked for a browser',
              ),
              SettingsTile(
                icon: LucideIcons.keyRound,
                title: 'Use while locked needs a PIN',
                subtitle: '5 wrong PINs turn it off. It can expire by itself.',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const UseWhileLockedInfoScreen()),
                ),
              ),
            ],
          ),
          const SettingsFooter('You can remove a browser or stop all access while locked at any time.'),
        ],
      ),
    );
  }
}
