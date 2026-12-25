import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../widgets/settings_tiles.dart';

/// Settings › Lock after leaving: how long Vauleto stays unlocked in the
/// background.
class LockSettingsScreen extends StatefulWidget {
  const LockSettingsScreen({super.key});

  static const options = <(int, String)>[
    (0, 'Immediately'),
    (30, 'After 30 seconds'),
    (60, 'After 1 minute'),
    (300, 'After 5 minutes'),
  ];

  /// The row subtitle on the Settings screen.
  static String summary(int seconds) =>
      options.firstWhere((o) => o.$1 == seconds, orElse: () => (seconds, 'After $seconds seconds')).$2;

  @override
  State<LockSettingsScreen> createState() => _LockSettingsScreenState();
}

class _LockSettingsScreenState extends State<LockSettingsScreen> {
  int? _seconds;

  @override
  void initState() {
    super.initState();
    AppSettings.getLockTimeoutSeconds().then((s) {
      if (mounted) setState(() => _seconds = s);
    });
  }

  Future<void> _choose(int seconds) async {
    setState(() => _seconds = seconds);
    await AppSettings.setLockTimeoutSeconds(seconds);
  }

  @override
  Widget build(BuildContext context) {
    final seconds = _seconds;
    return Scaffold(
      appBar: AppBar(title: const Text('Lock after leaving')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsIntro('How long Vauleto stays unlocked after you switch to another app.'),
          SettingsGroup(
            children: [
              for (final (value, label) in LockSettingsScreen.options)
                SettingsRadioTile(
                  title: label,
                  selected: seconds == value,
                  onTap: seconds == null ? null : () => _choose(value),
                ),
            ],
          ),
          const SettingsFooter('Turning off the screen counts as leaving, so the same wait applies.'),
        ],
      ),
    );
  }
}
