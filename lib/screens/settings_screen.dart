import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../link/link_pairing.dart';
import '../security/native_bridge.dart';
import '../services/app_settings.dart';
import '../theme/theme_controller.dart';
import '../widgets/brand_icons.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/vauleto_app_icon.dart';
import '../widgets/motion.dart';
import 'onboarding_guide_screen.dart';
import 'backup_screen.dart';
import 'link_screen.dart';
import 'theme_screen.dart';

const _version = '1.0.0';

/// Settings, laid out like Android's settings: grouped sections under small
/// headers, and icon rows with the current value underneath. Rows that open a
/// page have a chevron; short pickers open a sheet.
class SettingsScreen extends ConsumerStatefulWidget {
  final bool isEmbedded;
  const SettingsScreen({super.key, this.isEmbedded = false});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _lockTimeoutSeconds = 0;
  bool _loadingLock = true;
  DateTime? _lastBackupAt;
  bool _lastBackupLoaded = false;
  bool? _linkEnabled;

  static const _lockOptions = <(int, String)>[
    (0, 'Immediately'),
    (30, 'After 30 seconds'),
    (60, 'After 1 minute'),
    (300, 'After 5 minutes'),
  ];

  @override
  void initState() {
    super.initState();
    _loadLockTimeout();
    _loadScanScripts();
    _loadStatus();
  }

  static const _scriptOptions = [
    ('devanagari', 'Devanagari', 'Hindi, Marathi, Nepali, Sanskrit'),
    ('chinese', 'Chinese', 'Simplified and Traditional'),
    ('japanese', 'Japanese', 'Kana and Kanji'),
    ('korean', 'Korean', 'Hangul'),
  ];

  Set<String>? _scanScripts;

  String? get _scanScriptsLabel {
    final s = _scanScripts;
    if (s == null) return null;
    return [
      'Latin',
      for (final (id, name, _) in _scriptOptions)
        if (s.contains(id)) name,
    ].join(', ');
  }

  Future<void> _loadScanScripts() async {
    final scripts = await AppSettings.getScanScripts();
    if (mounted) setState(() => _scanScripts = scripts);
  }

  /// The "Your data" subtitles: last backup, and whether Browser link is on.
  Future<void> _loadStatus() async {
    final at = await AppSettings.getLastBackupAt();
    bool? link;
    try {
      link = await SecurePairingStore.isEnabled();
    } catch (_) {
      link = null;
    }
    if (!mounted) return;
    setState(() {
      _lastBackupAt = at;
      _lastBackupLoaded = true;
      _linkEnabled = link;
    });
  }

  String? get _backupSubtitle {
    if (!_lastBackupLoaded) return null;
    final at = _lastBackupAt;
    if (at == null) return 'Never backed up';
    return 'Last backup ${relativeBackupDate(at, DateTime.now())}';
  }

  Future<void> _open(Widget page) async {
    await VauletoMotion.push(context, page);
    if (mounted) await _loadStatus();
  }

  Future<void> _pickScanScripts(BuildContext context) async {
    final chosen = Set.of(_scanScripts ?? await AppSettings.getScanScripts());
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SettingsSheetTitle('Scan languages'),
                  const SettingsCheckboxTile(title: 'Latin', subtitle: 'Always on', value: true, onChanged: null),
                  for (final (id, name, sub) in _scriptOptions)
                    SettingsCheckboxTile(
                      title: name,
                      subtitle: sub,
                      value: chosen.contains(id),
                      onChanged: (v) {
                        setSheet(() => v ? chosen.add(id) : chosen.remove(id));
                        AppSettings.setScanScripts(chosen);
                        setState(() => _scanScripts = Set.of(chosen));
                      },
                    ),
                  const SettingsFooter('Latin letters are always read. Add the scripts your documents use.'),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _loadLockTimeout() async {
    final seconds = await AppSettings.getLockTimeoutSeconds();
    if (!mounted) return;
    setState(() {
      _lockTimeoutSeconds = seconds;
      _loadingLock = false;
    });
  }

  String get _lockSubtitle {
    if (_loadingLock) return '…';
    return _lockOptions
        .firstWhere(
          (o) => o.$1 == _lockTimeoutSeconds,
          orElse: () => (_lockTimeoutSeconds, 'After $_lockTimeoutSeconds seconds'),
        )
        .$2;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeSettings = ref.watch(themeProvider);
    final onSurface = colorScheme.onSurface;
    final muted = colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: widget.isEmbedded ? null : AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 20),
          const Center(child: VauletoAppIcon(size: 72)),
          const SizedBox(height: 8),

          const SettingsSectionHeader('Appearance'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.palette,
                title: 'Theme',
                subtitle: ThemeScreen.summary(themeSettings),
                chevron: true,
                onTap: () => _open(const ThemeScreen()),
              ),
            ],
          ),

          const SettingsSectionHeader('Security'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.timer,
                title: 'Lock after leaving',
                subtitle: _lockSubtitle,
                onTap: _loadingLock ? null : () => _pickLockTimeout(context),
              ),
            ],
          ),

          const SettingsSectionHeader('Scanning'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.languages,
                title: 'Scan languages',
                subtitle: _scanScriptsLabel,
                onTap: () => _pickScanScripts(context),
              ),
            ],
          ),

          const SettingsSectionHeader('Your data'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.archive,
                title: 'Backup and restore',
                subtitle: _backupSubtitle,
                chevron: true,
                onTap: () => _open(const BackupScreen()),
              ),
              SettingsTile(
                icon: LucideIcons.monitorSmartphone,
                title: 'Browser link',
                subtitle: switch (_linkEnabled) {
                  true => 'On',
                  false => 'Off',
                  null => null,
                },
                chevron: true,
                onTap: () => _open(const LinkScreen()),
              ),
            ],
          ),

          const SettingsSectionHeader('About'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.bookOpen,
                title: 'Guide',
                subtitle: 'How Vauleto works',
                chevron: true,
                onTap: () => OnboardingGuideScreen.show(context),
              ),
              SettingsTile(
                icon: LucideIcons.scale,
                title: 'License',
                subtitle: 'GNU GPL v2',
                onTap: () => NativeBridge.launchUrl('https://www.gnu.org/licenses/gpl-2.0.html'),
              ),
              SettingsTile(
                icon: LucideIcons.info,
                title: 'About',
                subtitle: 'Version $_version',
                onTap: () => _showAbout(context, theme, muted),
              ),
            ],
          ),

          const SettingsSectionHeader('Connect'),
          SettingsGroup(
            children: [
              SettingsTile(
                leading: GithubIcon(size: 22, color: onSurface),
                title: 'GitHub',
                subtitle: 'h4636oh',
                onTap: () => NativeBridge.launchUrl('https://github.com/h4636oh'),
              ),
              SettingsTile(
                icon: LucideIcons.globe,
                title: 'Website',
                subtitle: 'h4636oh.com',
                onTap: () => NativeBridge.launchUrl('https://h4636oh.com'),
              ),
              SettingsTile(
                icon: LucideIcons.mail,
                title: 'Email',
                subtitle: 'the.pan.shu.4636@gmail.com',
                onTap: () => NativeBridge.launchUrl('mailto:the.pan.shu.4636@gmail.com'),
              ),
              SettingsTile(
                leading: InstagramIcon(size: 22, color: onSurface),
                title: 'Instagram',
                subtitle: '@the.pan.shu',
                onTap: () => NativeBridge.launchUrl('https://instagram.com/the.pan.shu'),
              ),
            ],
          ),

          const SettingsFooter('Vauleto $_version · Your documents stay on this phone.'),
        ],
      ),
    );
  }

  void _showAbout(BuildContext context, ThemeData theme, Color muted) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const VauletoAppIcon(size: 56),
              const SizedBox(height: 16),
              Text('Vauleto', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(
                'Private, offline document organizer\nDeepanshu Choudhary',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
              const SizedBox(height: 8),
              Text('Version $_version', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickLockTimeout(BuildContext context) async {
    final selected = await showSettingsChoiceSheet<int>(
      context: context,
      title: 'Lock after leaving',
      selected: _lockTimeoutSeconds,
      choices: [
        for (final (seconds, label) in _lockOptions) (value: seconds, title: label, subtitle: null, icon: null),
      ],
      footer: 'How long Vauleto stays unlocked after you switch to another app.',
    );
    if (selected == null) return;
    await AppSettings.setLockTimeoutSeconds(selected);
    if (!mounted) return;
    setState(() => _lockTimeoutSeconds = selected);
  }
}
