// Android-Settings-style building blocks: a short intro, a main on/off
// switch, small primary section headers, icon rows (title + one-line
// subtitle, chevron or switch on the right; radio and checkbox rows lead
// with the control) that sit in connected rounded cards when put in a
// [SettingsGroup], padded blocks for fields and buttons, an "ⓘ" footer note,
// and short picker sheets. The Settings screen and every page under it are
// built from these, so they all line up.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'motion.dart';

const _sideInset = 20.0;
const _leadingWidth = 28.0;

/// Width of a radio mark or checkbox at the start of a row.
const _controlWidth = 24.0;

/// Gap between the leading icon or control and the title.
const _titleGap = 16.0;

/// Page margin around a [SettingsGroup], and the side inset inside its rows.
const _groupMargin = 16.0;
const _groupInset = 16.0;
const _groupGap = 2.0;
const _bigRadius = 24.0;
const _smallRadius = 4.0;

/// A section's rows as connected cards (Android 16 settings): each row its
/// own rounded surface, 2 px apart; the first row has large top corners, the
/// last large bottom corners, a lone row is fully rounded. [SettingsTile]s
/// and [SettingsBlock]s inside take the card's inset instead of their own.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});
  final List<Widget> children;

  /// The card colour: surfaceContainer, one step up in dark mode.
  static Color colorOf(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return theme.brightness == Brightness.dark ? cs.surfaceContainerHigh : cs.surfaceContainer;
  }

  static bool _inGroup(BuildContext context) => context.getInheritedWidgetOfExactType<_SettingsGroupScope>() != null;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final colour = colorOf(context);
    final n = children.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _groupMargin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < n; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : _groupGap),
              child: Material(
                color: colour,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(i == 0 ? _bigRadius : _smallRadius),
                    bottom: Radius.circular(i == n - 1 ? _bigRadius : _smallRadius),
                  ),
                ),
                child: _SettingsGroupScope(child: children[i]),
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsGroupScope extends InheritedWidget {
  const _SettingsGroupScope({required super.child});

  @override
  bool updateShouldNotify(_SettingsGroupScope oldWidget) => false;
}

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
      padding: const EdgeInsets.fromLTRB(_groupMargin + _groupInset, 20, _groupMargin, 8),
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
  }) : control = false;

  /// A row led by a selection control (radio mark, checkbox) instead of an
  /// icon; the control sits at the start, the title right after it.
  const SettingsTile._control({
    required Widget this.leading,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.enabled = true,
  }) : icon = null,
       chevron = false,
       destructive = false,
       control = true;

  final IconData? icon;

  /// Instead of [icon].
  final Widget? leading;

  /// [leading] is a selection control, not an icon.
  final bool control;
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
    final inGroup = SettingsGroup._inGroup(context);
    return Padding(
      padding: inGroup ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: _sideInset, vertical: 2),
      child: ListTile(
        enabled: enabled,
        contentPadding: inGroup ? const EdgeInsets.symmetric(horizontal: _groupInset) : EdgeInsets.zero,
        minVerticalPadding: inGroup ? 16 : 14,
        // No icon, no leading slot: the title starts at the row's inset
        // instead of after an empty icon-sized gap.
        leading: lead == null
            ? null
            : SizedBox(
                width: control ? _controlWidth : _leadingWidth,
                child: Align(alignment: Alignment.centerLeft, child: lead),
              ),
        horizontalTitleGap: _titleGap,
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500, color: colour),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        trailing: trailing ?? (chevron ? Icon(LucideIcons.chevronRight, size: 20, color: cs.onSurfaceVariant) : null),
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
      padding: const EdgeInsets.fromLTRB(_groupMargin + _groupInset, 16, _groupMargin + _groupInset, 8),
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

/// A row in a pick-one list (sheets, small pages): a radio mark at the start
/// with the title right after it (Android 16); an [icon], if any, on the right.
class SettingsRadioTile extends StatelessWidget {
  const SettingsRadioTile({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });
  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: SettingsTile._control(
        leading: Icon(
          selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
          size: _controlWidth,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
        title: title,
        subtitle: subtitle,
        enabled: onTap != null,
        onTap: onTap,
        trailing: icon == null ? null : Icon(icon, size: 22, color: cs.onSurfaceVariant),
      ),
    );
  }
}

/// A row in a pick-many list: a checkbox at the start with the title right
/// after it; tapping anywhere toggles it. An [icon], if any, on the right.
class SettingsCheckboxTile extends StatelessWidget {
  const SettingsCheckboxTile({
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
    final cs = Theme.of(context).colorScheme;
    return SettingsTile._control(
      leading: Checkbox(
        value: value,
        onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false),
        // A 24 px box like the radio mark: the row is the tap target.
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: const VisualDensity(
          horizontal: VisualDensity.minimumDensity,
          vertical: VisualDensity.minimumDensity,
        ),
      ),
      title: title,
      subtitle: subtitle,
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: icon == null ? null : Icon(icon, size: 22, color: cs.onSurfaceVariant),
    );
  }
}

/// Fields and buttons inside a page, with the rows' side insets.
class SettingsBlock extends StatelessWidget {
  const SettingsBlock({super.key, required this.child, this.top = 8, this.bottom = 8});
  final Widget child;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final side = SettingsGroup._inGroup(context) ? _groupInset : _sideInset;
    final extra = SettingsGroup._inGroup(context) ? 6.0 : 0.0;
    return Padding(padding: EdgeInsets.fromLTRB(side, top + extra, side, bottom + extra), child: child);
  }
}

/// The heading of a settings sheet: the same words as the row that opened it.
class SettingsSheetTitle extends StatelessWidget {
  const SettingsSheetTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
      child: Text(text, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
    );
  }
}

/// One choice in [showSettingsChoiceSheet].
typedef SettingsChoice<T> = ({T value, String title, String? subtitle, IconData? icon});

/// A short pick-one sheet: a title, radio rows and an optional footer.
/// Returns the picked value, or null when dismissed.
Future<T?> showSettingsChoiceSheet<T>({
  required BuildContext context,
  required String title,
  required List<SettingsChoice<T>> choices,
  required T? selected,
  String? footer,
}) {
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsSheetTitle(title),
            for (final c in choices)
              SettingsRadioTile(
                icon: c.icon,
                title: c.title,
                subtitle: c.subtitle,
                selected: c.value == selected,
                onTap: () => Navigator.pop(ctx, c.value),
              ),
            if (footer != null) SettingsFooter(footer) else const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}
