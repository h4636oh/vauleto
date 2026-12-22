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

          // Toggles group
          _SettingsSwitchRow(
            icon: LucideIcons.rows3,
            title: 'Compact list',
            subtitle: 'Denser cards on the home screen',
            value: vaultState.isCompactMode,
            onChanged: (_) => notifier.toggleCompactMode(),
          ),
          _SettingsSwitchRow(
            icon: LucideIcons.star,
            title: 'Favorites only',
            subtitle: 'Hide entries that are not starred',
            value: vaultState.favoritesOnly,
            onChanged: (v) => notifier.setFavoritesOnly(v),
          ),

          _groupDivider(colorScheme),

          _SettingsNavRow(
            icon: LucideIcons.arrowUpDown,
            title: 'Sort entries',
            onTap: () => _pickSortMode(context, vaultState.sortMode, notifier),
          ),
          _SettingsNavRow(
            icon: LucideIcons.timer,
            title: 'Lock after leaving',
            onTap: _loadingLock ? null : () => _pickLockTimeout(context),
          ),
          _SettingsNavRow(
            icon: LucideIcons.keyboard,
            title: 'Vaulet Keyboard',
            onTap: () => _enableKeyboard(context),
          ),
          _SettingsNavRow(
            icon: LucideIcons.keyRound,
            title: 'Change keyboard PIN',
            onTap: () => _changeKeyboardPin(context),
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
              'Vaulet 1.0.0',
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
                'Vaulet',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Local AES-256-GCM vault\nDeepanshu Choudhary',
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

  Future<void> _enableKeyboard(BuildContext context) async {
    final hasPin = await NativeBridge.hasKeyboardPin();
    if (!context.mounted) return;
    if (!hasPin) {
      final created = await _promptCreateKeyboardPin(context);
      if (!created || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keyboard PIN saved — enable Vaulet Keyboard in system settings')),
      );
    }
    await NativeBridge.openInputMethodSettings();
  }

  Future<void> _changeKeyboardPin(BuildContext context) async {
    final hasPin = await NativeBridge.hasKeyboardPin();
    if (!context.mounted) return;
    if (!hasPin) {
      final created = await _promptCreateKeyboardPin(context);
      if (created && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Keyboard PIN created')),
        );
      }
      return;
    }

    final current = await _promptPinField(
      context,
      title: 'Current keyboard PIN',
      hint: 'Enter current PIN',
    );
    if (current == null || !context.mounted) return;
    final ok = await NativeBridge.verifyKeyboardPin(current);
    if (!ok) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Incorrect PIN')),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final created = await _promptCreateKeyboardPin(context, title: 'New keyboard PIN');
    if (created && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keyboard PIN updated')),
      );
    }
  }

  Future<bool> _promptCreateKeyboardPin(
    BuildContext context, {
    String title = 'Create keyboard PIN',
  }) async {
    final pin = await _promptPinField(
      context,
      title: title,
      hint: 'At least 4 digits',
    );
    if (pin == null || !context.mounted) return false;
    if (pin.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PIN must be at least 4 digits')),
      );
      return false;
    }
    final confirm = await _promptPinField(
      context,
      title: 'Confirm keyboard PIN',
      hint: 'Re-enter PIN',
    );
    if (confirm == null || !context.mounted) return false;
    if (pin != confirm) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PINs do not match')),
      );
      return false;
    }
    final ok = await NativeBridge.setupKeyboardPin(pin);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save keyboard PIN')),
      );
    }
    return ok;
  }

  Future<String?> _promptPinField(
    BuildContext context, {
    required String title,
    required String hint,
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => _KeyboardPinPromptDialog(title: title, hint: hint),
    );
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
                  'Sort entries',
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

/// Owns its [TextEditingController] so dispose happens with the route,
/// not while the dialog exit animation still listens to it.
class _KeyboardPinPromptDialog extends StatefulWidget {
  final String title;
  final String hint;

  const _KeyboardPinPromptDialog({
    required this.title,
    required this.hint,
  });

  @override
  State<_KeyboardPinPromptDialog> createState() => _KeyboardPinPromptDialogState();
}

class _KeyboardPinPromptDialogState extends State<_KeyboardPinPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        obscureText: true,
        keyboardType: TextInputType.number,
        autofocus: true,
        scrollPadding: EdgeInsets.zero,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SettingsSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        minVerticalPadding: 14,
        leading: Icon(icon, size: 24, color: colorScheme.onSurface),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w500,
            color: colorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: Switch.adaptive(
          value: value,
          onChanged: onChanged,
        ),
        onTap: () => onChanged(!value),
      ),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final VoidCallback? onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.title,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return _SettingsWidgetRow(
      leading: Icon(icon, size: 24, color: colorScheme.onSurface),
      title: title,
      onTap: onTap,
    );
  }
}

class _SettingsWidgetRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final VoidCallback? onTap;

  const _SettingsWidgetRow({
    required this.leading,
    required this.title,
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
