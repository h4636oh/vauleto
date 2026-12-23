import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/app_settings.dart';
import '../widgets/brand_icons.dart';
import '../widgets/vaulet_app_icon.dart';
import '../widgets/motion.dart';
import 'onboarding_guide_screen.dart';
import 'backup_screen.dart';

/// Mihon-inspired flat settings: logo header, icon rows, sparse subtitles, group dividers.
class SettingsScreen extends ConsumerStatefulWidget {
  final bool isEmbedded;
  const SettingsScreen({super.key, this.isEmbedded = false});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _lockTimeoutSeconds = 0;
  bool _loadingLock = true;
  bool? _autofillEnabled;
  late final AppLifecycleListener _lifecycle;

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
    _refreshAutofill();
    _lifecycle = AppLifecycleListener(onResume: _refreshAutofill);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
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
    final vaultState = ref.watch(vaultProvider);
    final notifier = ref.read(vaultProvider.notifier);
    final onSurface = colorScheme.onSurface;
    final muted = colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: const Text('Settings'),
            ),
      body: ListView(
        children: [
          const SizedBox(height: 28),
          const Center(child: VauletAppIcon(size: 72)),
          const SizedBox(height: 20),
          Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.45)),

          _SettingsNavRow(
            icon: LucideIcons.arrowUpDown,
            title: 'Sort documents',
            onTap: () => _pickSortMode(context, vaultState.sortMode, notifier),
          ),
          _SettingsNavRow(
            icon: LucideIcons.timer,
            title: 'Lock after leaving',
            onTap: _loadingLock ? null : () => _pickLockTimeout(context),
          ),
          _SettingsNavRow(
            icon: LucideIcons.keyboard,
            title: 'Suggestions in Gboard',
            subtitle: _autofillEnabled == null
                ? null
                : (_autofillEnabled! ? 'On · tap to change' : 'Off · tap to turn on'),
            onTap: () => _setupAutofill(context),
          ),

          _groupDivider(colorScheme),

          _SettingsNavRow(
            icon: LucideIcons.database,
            title: 'Backup and restore',
            onTap: () {
              VauletMotion.selectionHaptic();
              VauletMotion.push(context, const BackupScreen());
            },
          ),
          _SettingsNavRow(
            icon: LucideIcons.bookOpen,
            title: 'Guide',
            onTap: () => OnboardingGuideScreen.show(context),
          ),
          _SettingsNavRow(
            icon: LucideIcons.scale,
            title: 'License',
            onTap: () => NativeBridge.launchUrl('https://www.gnu.org/licenses/gpl-2.0.html'),
          ),

          _groupDivider(colorScheme),

          _SettingsNavRow(
            icon: LucideIcons.info,
            title: 'About',
            onTap: () => _showAbout(context, theme, muted),
          ),
          _SettingsNavRow(
            icon: LucideIcons.circleHelp,
            title: 'Help',
            onTap: () => OnboardingGuideScreen.show(context),
          ),
          _SettingsNavRow(
            icon: LucideIcons.heartHandshake,
            title: 'Support',
            onTap: () => NativeBridge.launchUrl('https://h4636oh.com'),
          ),

          _groupDivider(colorScheme),

          _SettingsWidgetRow(
            leading: GithubIcon(size: 22, color: onSurface),
            title: 'GitHub',
            onTap: () => NativeBridge.launchUrl('https://github.com/h4636oh'),
          ),
          _SettingsNavRow(
            icon: LucideIcons.globe,
            title: 'Website',
            onTap: () => NativeBridge.launchUrl('https://h4636oh.com'),
          ),
          _SettingsNavRow(
            icon: LucideIcons.mail,
            title: 'Email',
            onTap: () => NativeBridge.launchUrl('mailto:the.pan.shu.4636@gmail.com'),
          ),
          _SettingsWidgetRow(
            leading: InstagramIcon(size: 22, color: onSurface),
            title: 'Instagram',
            onTap: () => NativeBridge.launchUrl('https://instagram.com/the.pan.shu'),
          ),

          const SizedBox(height: 24),
          Center(
            child: Text(
              'Vauleto 1.0.0',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _groupDivider(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Divider(
        height: 1,
        indent: 20,
        endIndent: 20,
        color: colorScheme.outlineVariant.withValues(alpha: 0.4),
      ),
    );
  }

  void _showAbout(BuildContext context, ThemeData theme, Color muted) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const VauletAppIcon(size: 56),
              const SizedBox(height: 16),
              Text(
                'Vauleto',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Private, offline document organizer\nDeepanshu Choudhary',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
              const SizedBox(height: 8),
              Text(
                _lockSubtitle,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _refreshAutofill() async {
    final on = await NativeBridge.isAutofillEnabled();
    if (mounted) setState(() => _autofillEnabled = on);
  }

  Future<void> _setupAutofill(BuildContext context) async {
    final go = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Use your documents while typing',
                    style: t.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                const _Step(n: 1, text: 'Pick “Vauleto Autofill” as the autofill service on the next screen.'),
                const _Step(n: 2, text: 'Tap any text box in any app. Gboard shows your document fields as chips above the keys.'),
                const _Step(n: 3, text: 'Type a few letters (e.g. “pass”, “aad”) to narrow the chips, or tap the Vauleto chip to search.'),
                const _Step(n: 4, text: 'Confirm with fingerprint or screen lock and the value is filled in.'),
                const SizedBox(height: 8),
                Text(
                  'Only field names appear in suggestions. Values stay encrypted on this phone and are released only after you confirm.',
                  style: t.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Open autofill settings'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (go != true) return;
    await NativeBridge.openAutofillSettings();
  }

  String _sortLabel(VaultSortMode mode) {
    switch (mode) {
      case VaultSortMode.recent:
        return 'Recently updated';
      case VaultSortMode.alphabetical:
        return 'A–Z';
      case VaultSortMode.favoritesFirst:
        return 'Favorites first';
    }
  }

  Future<void> _pickSortMode(
    BuildContext context,
    VaultSortMode current,
    VaultNotifier notifier,
  ) async {
    final selected = await showModalBottomSheet<VaultSortMode>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Sort documents',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            for (final mode in VaultSortMode.values)
              ListTile(
                leading: Icon(
                  mode == VaultSortMode.recent
                      ? LucideIcons.clock
                      : mode == VaultSortMode.alphabetical
                          ? LucideIcons.aLargeSmall
                          : LucideIcons.star,
                ),
                title: Text(_sortLabel(mode)),
                trailing: mode == current ? const Icon(LucideIcons.check) : null,
                onTap: () => Navigator.pop(ctx, mode),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null) {
      await notifier.setSortMode(selected);
    }
  }

  Future<void> _pickLockTimeout(BuildContext context) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Lock after leaving',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            for (final option in _lockOptions)
              ListTile(
                leading: const Icon(LucideIcons.timer),
                title: Text(option.$2),
                trailing: option.$1 == _lockTimeoutSeconds ? const Icon(LucideIcons.check) : null,
                onTap: () => Navigator.pop(ctx, option.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected == null) return;
    await AppSettings.setLockTimeoutSeconds(selected);
    if (!mounted) return;
    setState(() => _lockTimeoutSeconds = selected);
  }
}

class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return _SettingsWidgetRow(
      leading: Icon(icon, size: 24, color: colorScheme.onSurface),
      title: title,
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}

class _SettingsWidgetRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  const _SettingsWidgetRow({
    required this.leading,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        minVerticalPadding: 16,
        leading: SizedBox(
          width: 28,
          child: Align(alignment: Alignment.centerLeft, child: leading),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w500,
            color: colorScheme.onSurface,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
        onTap: onTap == null
            ? null
            : () {
                VauletMotion.selectionHaptic();
                onTap!();
              },
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final String text;
  const _Step({required this.n, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: cs.primaryContainer,
            child: Text('$n', style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
