import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../widgets/settings_tiles.dart';

/// Settings › Scan languages: which scripts text recognition reads besides
/// Latin.
class ScanLanguagesScreen extends StatefulWidget {
  const ScanLanguagesScreen({super.key});

  static const scripts = <(String, String, String)>[
    ('devanagari', 'Devanagari', 'Hindi, Marathi, Nepali, Sanskrit'),
    ('chinese', 'Chinese', 'Simplified and Traditional'),
    ('japanese', 'Japanese', 'Kana and Kanji'),
    ('korean', 'Korean', 'Hangul'),
  ];

  /// The row subtitle on the Settings screen: "Latin, Korean".
  static String summary(Set<String> chosen) => [
    'Latin',
    for (final (id, name, _) in scripts)
      if (chosen.contains(id)) name,
  ].join(', ');

  @override
  State<ScanLanguagesScreen> createState() => _ScanLanguagesScreenState();
}

class _ScanLanguagesScreenState extends State<ScanLanguagesScreen> {
  Set<String>? _chosen;

  @override
  void initState() {
    super.initState();
    AppSettings.getScanScripts().then((s) {
      if (mounted) setState(() => _chosen = Set.of(s));
    });
  }

  Future<void> _set(String id, bool on) async {
    final chosen = Set.of(_chosen ?? const <String>{});
    on ? chosen.add(id) : chosen.remove(id);
    setState(() => _chosen = chosen);
    await AppSettings.setScanScripts(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final chosen = _chosen;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan languages')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsIntro('Choose the scripts your documents are written in.'),
          SettingsGroup(
            children: [
              const SettingsCheckboxTile(title: 'Latin', subtitle: 'Always on', value: true, onChanged: null),
              for (final (id, name, sub) in ScanLanguagesScreen.scripts)
                SettingsCheckboxTile(
                  title: name,
                  subtitle: sub,
                  value: chosen?.contains(id) ?? false,
                  onChanged: chosen == null ? null : (v) => _set(id, v),
                ),
            ],
          ),
          const SettingsFooter('Languages are read on your phone. More languages make scanning a little slower.'),
        ],
      ),
    );
  }
}
