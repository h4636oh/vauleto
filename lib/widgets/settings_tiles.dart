// Android-Settings-style building blocks: a short intro, a main on/off
// switch, small primary section headers, icon rows (title + one-line
// subtitle, chevron or switch on the right) and an "ⓘ" footer note. Rows use
// the same insets and type as the rows on the Settings screen, so pages built
// from these line up with it.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'motion.dart';

const _sideInset = 20.0;
const _leadingWidth = 28.0;

/// One plain paragraph at the top of a page that says what it is for.
class SettingsIntro extends StatelessWidget {
  const SettingsIntro(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// The page's main on/off ("Use …"): a large rounded tile, filled with the
/// primary container colour while on.
class SettingsMainSwitch extends StatelessWidget {
  const SettingsMainSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final bool value;

  /// Null disables the tile.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final on = value;
    final fg = on ? cs.onPrimaryContainer : cs.onSurface;
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: on ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled
              ? () {
                  VauletoMotion.selectionHaptic();
                  onChanged!(!value);
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 16, 18),
            child: Row(
              children: [
                Expanded(
                  child: Opacity(
                    opacity: enabled ? 1 : 0.6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleLarge?.copyWith(color: fg)),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Switch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small primary-coloured heading above a group of rows.
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_sideInset + _leadingWidth + 16, 20, _sideInset, 4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// An icon row: title, optional one-line subtitle, and a chevron when it
/// opens another page ([chevron]) or any [trailing] widget.
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.chevron = false,
    this.destructive = false,
    this.enabled = true,
  });
  final IconData? icon;

  /// Instead of [icon].
  final Widget? leading;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// Shows a chevron: the row opens another page.
  final bool chevron;

  /// Red title and icon (remove, forget, stop).
  final bool destructive;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final colour = destructive ? cs.error : cs.onSurface;
    final lead = leading ?? (icon == null ? null : Icon(icon, size: 24, color: colour));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _sideInset, vertical: 2),
      child: ListTile(
        enabled: enabled,
        contentPadding: EdgeInsets.zero,
        minVerticalPadding: 14,
        leading: SizedBox(
          width: _leadingWidth,
          child: lead == null ? null : Align(alignment: Alignment.centerLeft, child: lead),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500, color: colour),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        trailing: trailing ??
            (chevron ? Icon(LucideIcons.chevronRight, size: 20, color: cs.onSurfaceVariant) : null),
        onTap: onTap == null
            ? null
            : () {
                VauletoMotion.selectionHaptic();
                onTap!();
              },
      ),
    );
  }
}

/// An icon row with a switch on the right; tapping anywhere toggles it.
class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: Switch(value: value, onChanged: onChanged),
    );
  }
}

/// Android's "ⓘ" footer: a small note at the bottom of a page or group.
class SettingsFooter extends StatelessWidget {
  const SettingsFooter(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_sideInset, 20, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.info, size: 20, color: muted),
          const SizedBox(height: 12),
          Text(text, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        ],
      ),
    );
  }
}
