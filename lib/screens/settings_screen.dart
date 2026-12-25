import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../link/link_pairing.dart';
import '../security/native_bridge.dart';
import '../services/app_settings.dart';
import '../services/error_log.dart';
import '../theme/theme_controller.dart';
import '../widgets/brand_icons.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/vauleto_app_icon.dart';
import '../widgets/motion.dart';
import 'onboarding_guide_screen.dart';
import 'backup_screen.dart';
import 'error_log_screen.dart';
import 'link_screen.dart';
import 'lock_settings_screen.dart';
import 'scan_languages_screen.dart';
import 'theme_screen.dart';

/// The installed app's version name (e.g. "0.1.0"), read from the platform.
/// Flutter's build sets Android's versionName from `version:` in pubspec.yaml,
/// so that line is the one place to change it (the browser extension's build
/// stamps the same value). Empty if the platform cannot say.
Future<String> appVersion() async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    return '';
  }
}

/// Font family of the "Vauleto" wordmark (bundled Mouse Memoirs, OFL).
const vauletoWordmarkFont = 'VauletoWordmark';

/// Settings, laid out like Android's settings: grouped sections under small
/// headers, and icon rows with the current value underneath. Rows that open a
/// page have a chevron.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _lockTimeoutSeconds = 0;
  bool _loadingLock = true;
  DateTime? _lastBackupAt;
  bool _lastBackupLoaded = false;
  bool? _linkEnabled;

  @override
  void initState() {
    super.initState();
    _loadLockTimeout();
    _loadScanScripts();
    _loadStatus();
    _loadErrorSummary();
    _version = appVersion();
  }

  String? _errorSummary;

  Future<void> _loadErrorSummary() async {
    final summary = await ErrorLog.summary();
    if (mounted) setState(() => _errorSummary = summary);
  }

  late final Future<String> _version;

  Set<String>? _scanScripts;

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
    if (!mounted) return;
    await Future.wait([_loadStatus(), _loadLockTimeout(), _loadScanScripts(), _loadErrorSummary()]);
  }

  Future<void> _loadLockTimeout() async {
    final seconds = await AppSettings.getLockTimeoutSeconds();
    if (!mounted) return;
    setState(() {
      _lockTimeoutSeconds = seconds;
      _loadingLock = false;
    });
  }

  String get _lockSubtitle => _loadingLock ? '…' : LockSettingsScreen.summary(_lockTimeoutSeconds);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeSettings = ref.watch(themeProvider);
    final onSurface = colorScheme.onSurface;
    final muted = colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 20),
          const Center(child: VauletoAppIcon(size: 72)),
          const SizedBox(height: 12),
          Text(
            'Vauleto',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontFamily: vauletoWordmarkFont,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 2),
          FutureBuilder<String>(
            future: _version,
            builder: (context, snap) => Text(
              // A blank line until the platform answers, so nothing moves.
              (snap.data ?? '').isEmpty ? ' ' : 'Version ${snap.data}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ),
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
                chevron: true,
                onTap: () => _open(const LockSettingsScreen()),
              ),
            ],
          ),

          const SettingsSectionHeader('Scanning'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.languages,
                title: 'Scan languages',
                subtitle: _scanScripts == null ? null : ScanLanguagesScreen.summary(_scanScripts!),
                chevron: true,
                onTap: () => _open(const ScanLanguagesScreen()),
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
                subtitle: 'GNU GPL v3 · free software',
                onTap: () => NativeBridge.launchUrl('https://www.gnu.org/licenses/gpl-3.0.html'),
              ),
              SettingsTile(
                icon: LucideIcons.bug,
                title: 'Error log',
                subtitle: _errorSummary,
                chevron: true,
                onTap: () => _open(const ErrorLogScreen()),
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
        ],
      ),
    );
  }
}
