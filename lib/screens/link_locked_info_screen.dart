// Browser link › "Use while locked" explained: what it is, how it works,
// what the browser can and cannot do, how it is protected, when to turn it
// off and, when opened for one browser, its status and main action. Every
// statement here mirrors lib/link/link_escrow.dart, LinkEscrowStore.kt,
// lib/link/link_locked_source.dart and the server's ticket cap
// (linkMaxTicketSeconds); change them together.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_escrow.dart';
import '../link/link_locked_ui.dart';
import '../widgets/settings_tiles.dart';

/// "StrongBox", "secure hardware" or "software only" for a copy's key.
String lockedLevelLabel(String? level) => switch (level) {
  'strongbox' => 'StrongBox',
  'software' => 'software only',
  _ => 'secure hardware',
};

class UseWhileLockedInfoScreen extends StatefulWidget {
  /// The general explanation ([browserName] null: no status, no actions), or
  /// one browser's page with its status read from [browsers] by [browserId].
  const UseWhileLockedInfoScreen({
    super.key,
    this.browserName,
    this.browserId,
    this.browsers,
    this.onTurnOn,
    this.onTurnOff,
    this.onChangePin,
    this.onForget,
  });

  final String? browserName;
  final String? browserId;
  final ValueListenable<Map<String, LinkEscrowInfo>>? browsers;
  final Future<void> Function()? onTurnOn;
  final Future<void> Function()? onTurnOff;
  final Future<void> Function()? onChangePin;
  final Future<void> Function()? onForget;

  static const steps = [
    (
      LucideIcons.lockKeyhole,
      'Vauleto is locked',
      'Your phone can be locked too. Vauleto keeps running on the same Wi-Fi as the computer.',
    ),
    (
      LucideIcons.rectangleEllipsis,
      'Type your PIN in the browser',
      'The extension asks for it and your phone checks it',
    ),
    (LucideIcons.copy, 'Copy what you need', 'Your phone shows a notification for each value or scan'),
  ];

  @override
  State<UseWhileLockedInfoScreen> createState() => _UseWhileLockedInfoScreenState();
}

class _UseWhileLockedInfoScreenState extends State<UseWhileLockedInfoScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function()? action) async {
    if (action == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final browser = widget.browserName;
    final browsers = widget.browsers;
    return Scaffold(
      appBar: AppBar(title: const Text('Use while locked')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const _Hero(),
          if (browser != null && browsers != null)
            ValueListenableBuilder<Map<String, LinkEscrowInfo>>(
              valueListenable: browsers,
              builder: (context, all, _) => _status(browser, all[widget.browserId]),
            ),
          const SettingsSectionHeader('How it works'),
          const _StepsArt(),
          SettingsGroup(
            children: [
              for (var i = 0; i < UseWhileLockedInfoScreen.steps.length; i++)
                SettingsTile(
                  leading: _Number(i + 1),
                  title: UseWhileLockedInfoScreen.steps[i].$2,
                  subtitle: UseWhileLockedInfoScreen.steps[i].$3,
                ),
            ],
          ),
          SettingsSectionHeader('What ${browser ?? 'the browser'} can do while locked'),
          const SettingsGroup(
            children: [
              _Can(true, 'See your list of documents', 'Names, people, tags and field names'),
              _Can(true, 'Copy a value', 'One at a time, when you pick it'),
              _Can(true, 'Download scans', 'Photos and PDFs attached to a document'),
            ],
          ),
          const SettingsSectionHeader('What it can\'t do'),
          const SettingsGroup(
            children: [
              _Can(false, 'Change anything', 'No adding, editing or deleting'),
              _Can(false, 'Unlock Vauleto on this phone', 'The app itself stays locked'),
              _Can(false, 'Connect from elsewhere', 'Only on the same Wi-Fi, never over the internet'),
            ],
          ),
          const SettingsSectionHeader('How it\'s protected'),
          const SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.keyRound,
                title: 'A PIN for this browser only',
                subtitle: '$linkPinRule. It is never stored.',
              ),
              SettingsTile(
                icon: LucideIcons.shieldAlert,
                title: '$linkEscrowMaxFailures wrong PINs in a row turn it off',
                subtitle:
                    'Each try waits longer. On Android 12 and later the phone\'s secure hardware counts '
                    'them, so they can\'t be undone. The count starts over after the right PIN.',
              ),
              SettingsTile(
                icon: LucideIcons.smartphone,
                title: 'Works only on this phone',
                subtitle:
                    'The PIN opens a copy of your vault key that also needs this phone\'s secure hardware. '
                    'A copy of the app\'s files is useless elsewhere.',
              ),
              SettingsTile(
                icon: LucideIcons.timer,
                title: 'Turns off by itself',
                subtitle: 'After 1, 7 or 30 days, or never: you choose',
              ),
              SettingsTile(
                icon: LucideIcons.trash2,
                title: 'Deleted when your screen lock is removed',
                subtitle: 'Also when you turn it off or remove the browser',
              ),
              SettingsTile(
                icon: LucideIcons.bell,
                title: 'You see every use',
                subtitle:
                    'A notification for each value or scan and each wrong PIN, '
                    'also listed under Recent activity',
              ),
              SettingsTile(
                icon: LucideIcons.history,
                title: 'Remembered for 7 days at most',
                subtitle: 'The browser can remember the PIN, then it asks again, even if this never expires',
              ),
            ],
          ),
          const SettingsSectionHeader('When to turn it off'),
          const SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.users,
                title: 'Others use that computer',
                subtitle: 'Anyone at it who knows the PIN can read your documents while near this phone',
              ),
              SettingsTile(
                icon: LucideIcons.bug,
                title: 'The computer may be compromised',
                subtitle:
                    'Someone with a copy of the browser profile can connect without the PIN while it is '
                    'remembered (up to 7 days)',
              ),
              SettingsTile(
                icon: LucideIcons.triangleAlert,
                title: 'A notification you don\'t recognise',
                subtitle: 'Turn it off, or remove the browser, and it stops at once',
              ),
            ],
          ),
          const SettingsFooter('Closing Vauleto from Recents also stops it until you next unlock.'),
        ],
      ),
    );
  }

  Widget _status(String browser, LinkEscrowInfo? info) {
    final on = info != null;
    final actions = <Widget>[
      if (!on)
        FilledButton.icon(
          key: const Key('locked-info-turn-on'),
          onPressed: _busy || widget.onTurnOn == null ? null : () => _run(widget.onTurnOn),
          icon: const Icon(LucideIcons.lockKeyholeOpen),
          label: const Text('Turn on'),
        )
      else ...[
        FilledButton.tonalIcon(
          key: const Key('locked-info-change'),
          onPressed: _busy || widget.onChangePin == null ? null : () => _run(widget.onChangePin),
          icon: const Icon(LucideIcons.keyRound),
          label: const Text('Change PIN or expiry'),
        ),
        OutlinedButton.icon(
          key: const Key('locked-info-turn-off'),
          onPressed: _busy || widget.onTurnOff == null ? null : () => _run(widget.onTurnOff),
          icon: const Icon(LucideIcons.lockKeyhole),
          label: const Text('Turn off'),
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(browser),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: on ? LucideIcons.lockKeyholeOpen : LucideIcons.lockKeyhole,
              title: on ? lockedUntil(info) : 'Off',
              subtitle: on ? null : 'Copy only while Vauleto is unlocked',
            ),
            if (on) ...[
              SettingsTile(
                icon: LucideIcons.shieldAlert,
                title: '${linkEscrowMaxFailures - info.failures} of $linkEscrowMaxFailures PIN tries left',
                subtitle: 'Back to $linkEscrowMaxFailures after the right PIN',
              ),
              SettingsTile(
                icon: LucideIcons.cpu,
                title: 'Protected by ${lockedLevelLabel(info.level)}',
                subtitle: info.hardwareLimit
                    ? 'The hardware itself counts wrong PINs'
                    : 'Vauleto counts wrong PINs (a hardware count needs Android 12)',
              ),
              if (info.weakPin != false)
                SettingsTile(
                  icon: LucideIcons.triangleAlert,
                  title: 'Weak PIN — set a new one',
                  subtitle: info.weakPin == true
                      ? 'Use 8+ characters with a letter, or 10+ digits'
                      : 'Set before the stronger PIN rules; it may be easy to guess',
                  chevron: true,
                  onTap: _busy || widget.onChangePin == null ? null : () => _run(widget.onChangePin),
                ),
              if (info.expiresAt == null)
                const SettingsTile(icon: LucideIcons.infinity, title: 'Never expires', subtitle: lockedNeverWarning),
              if (info.remembered > 0)
                SettingsTile(
                  icon: LucideIcons.eraser,
                  title: 'Forget PIN on the browser',
                  subtitle: 'It is remembered there now. Tap to make it ask again.',
                  onTap: _busy || widget.onForget == null ? null : () => _run(widget.onForget),
                ),
            ],
          ],
        ),
        SettingsBlock(top: 12, child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
      ],
    );
  }
}

/// Icon and the one-sentence summary.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(20)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Icon(LucideIcons.lockKeyholeOpen, size: 32, color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Use Vauleto from your browser while your phone is locked, with a PIN you type in the browser.',
            style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurface, height: 1.35),
          ),
        ],
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.n);
  final int n;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: 14,
      backgroundColor: cs.primaryContainer,
      child: Text('$n', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onPrimaryContainer)),
    );
  }
}

/// A row with a check (can) or a cross (can't).
class _Can extends StatelessWidget {
  const _Can(this.can, this.title, this.subtitle);
  final bool can;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SettingsTile(
      leading: Icon(
        can ? LucideIcons.circleCheck : LucideIcons.circleX,
        size: 24,
        color: can ? cs.primary : cs.error,
        semanticLabel: can ? 'Can' : 'Can\'t',
      ),
      title: title,
      subtitle: subtitle,
    );
  }
}

/// Phone locked → PIN in the browser → copied: three bubbles that light up
/// in turn once when the page opens (all lit at once with reduced motion).
class _StepsArt extends StatefulWidget {
  const _StepsArt();

  @override
  State<_StepsArt> createState() => _StepsArtState();
}

class _StepsArtState extends State<_StepsArt> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      unawaited(_c.forward());
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final steps = UseWhileLockedInfoScreen.steps;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            double lit(int i) => Curves.easeOutCubic.transform(((_c.value * 3) - i).clamp(0.0, 1.0));
            final children = <Widget>[];
            for (var i = 0; i < steps.length; i++) {
              final t = lit(i);
              if (i > 0) {
                children.add(
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(
                        LucideIcons.arrowRight,
                        size: 18,
                        color: Color.lerp(cs.outlineVariant, cs.primary, t),
                      ),
                    ),
                  ),
                );
              }
              children.add(
                Transform.scale(
                  scale: 0.9 + 0.1 * t,
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Color.lerp(cs.surfaceContainerHigh, cs.primaryContainer, t),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Icon(
                      steps[i].$1,
                      size: 28,
                      color: Color.lerp(cs.onSurfaceVariant, cs.onPrimaryContainer, t),
                    ),
                  ),
                ),
              );
            }
            return Row(children: children);
          },
        ),
      ),
    );
  }
}
