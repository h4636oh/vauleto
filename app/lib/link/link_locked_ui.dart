// Browser link › a paired browser › "Use while locked": the step-by-step
// setup page (what it allows, PIN, expiry), the row subtitles and the access
// log. The escrow itself is lib/link/link_escrow.dart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../widgets/settings_tiles.dart';
import 'link_escrow.dart';

/// What the user chose in [showUseWhileLockedSetup].
class LockedSetupChoice {
  const LockedSetupChoice(this.pin, this.lifetime);
  final String pin;

  /// Null: never expires.
  final Duration? lifetime;
}

const lockedLifetimes = <(String, Duration?)>[
  ('1 day', Duration(days: 1)),
  ('7 days', Duration(days: 7)),
  ('30 days', Duration(days: 30)),
  ('Never', null),
];

/// Three steps on a full page: what it allows, a PIN (typed twice), and when
/// it turns off. Returns null when cancelled.
Future<LockedSetupChoice?> showUseWhileLockedSetup(BuildContext context, {required String browserName}) =>
    Navigator.of(context).push<LockedSetupChoice>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _SetupPage(browserName: browserName)),
    );

class _SetupPage extends StatefulWidget {
  const _SetupPage({required this.browserName});
  final String browserName;

  @override
  State<_SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<_SetupPage> {
  static const _titles = ['Before you turn it on', 'Choose a PIN', 'Turn off by itself after'];

  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  final _pinFocus = FocusNode();
  int _step = 0;

  /// Letters and numbers (the default), or numbers only: only picks the
  /// keyboard and the hint; [linkPinProblem] accepts either kind of PIN.
  bool _letters = true;
  bool _show = false;
  int _lifetime = 1; // 7 days
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    _pinFocus.dispose();
    super.dispose();
  }

  void _next() {
    switch (_step) {
      case 0:
        setState(() => _step = 1);
        _pinFocus.requestFocus();
      case 1:
        final pin = _pin.text;
        final problem = linkPinProblem(pin);
        if (problem != null) return setState(() => _error = problem);
        if (_confirm.text != pin) return setState(() => _error = 'The two PINs differ');
        FocusScope.of(context).unfocus();
        setState(() {
          _error = null;
          _step = 2;
        });
      default:
        Navigator.pop(context, LockedSetupChoice(_pin.text, lockedLifetimes[_lifetime].$2));
    }
  }

  void _back() {
    if (_step == 0) return Navigator.pop(context);
    setState(() {
      _error = null;
      _step--;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final last = _step == _titles.length - 1;
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Cancel',
            icon: const Icon(LucideIcons.x),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('Use while locked'),
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Text(
                'Step ${_step + 1} of ${_titles.length}',
                style: theme.textTheme.labelLarge?.copyWith(color: cs.primary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
              child: Text(_titles[_step], style: theme.textTheme.headlineSmall),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: (_step + 1) / _titles.length, minHeight: 4),
              ),
            ),
            ...switch (_step) {
              0 => _allows(),
              1 => _pinStep(theme),
              _ => _expiryStep(cs),
            },
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Row(
            children: [
              TextButton(onPressed: _back, child: Text(_step == 0 ? 'Cancel' : 'Back')),
              const Spacer(),
              FilledButton.icon(
                onPressed: _next,
                icon: Icon(last ? LucideIcons.fingerprint : LucideIcons.arrowRight),
                label: Text(last ? 'Turn on' : 'Next'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Step 1: what turning it on allows, as connected cards.
  List<Widget> _allows() => [
    const SizedBox(height: 8),
    SettingsGroup(
      children: [
        SettingsTile(
          icon: LucideIcons.lockKeyholeOpen,
          title: '${widget.browserName} can copy while Vauleto is locked',
          subtitle: 'Documents and scans',
        ),
        const SettingsTile(
          icon: LucideIcons.keyRound,
          title: 'Only after typing a PIN',
          subtitle: 'You type it in the extension',
        ),
        const SettingsTile(
          icon: LucideIcons.triangleAlert,
          title: 'Anyone with that computer and the PIN can too',
          subtitle: 'While it is on the same Wi-Fi as this phone',
        ),
        const SettingsTile(icon: LucideIcons.bell, title: 'Your phone shows a notification each time'),
        const SettingsTile(
          icon: LucideIcons.shieldOff,
          title: '5 wrong PINs turn this off',
          subtitle: 'Counted by this phone\'s secure hardware (Android 12 and later)',
        ),
        const SettingsTile(icon: LucideIcons.x, title: 'Closing Vauleto from Recents stops it'),
      ],
    ),
  ];

  /// Switches the keyboard; a PIN typed with letters does not fit "Numbers
  /// only", so both fields start over then.
  void _setLetters(bool letters) {
    if (letters == _letters) return;
    final digits = RegExp(r'^\d*$');
    setState(() {
      _letters = letters;
      _error = null;
      if (!letters && !(digits.hasMatch(_pin.text) && digits.hasMatch(_confirm.text))) {
        _pin.clear();
        _confirm.clear();
      }
    });
    _pinFocus.requestFocus();
  }

  List<Widget> _pinStep(ThemeData theme) {
    final cs = theme.colorScheme;
    final pin = _pin.text;
    final strength = pin.isEmpty ? null : linkPinStrength(pin);
    final (hint, hintColor) = switch (strength) {
      null => (_letters ? lockedPinRuleLetters : lockedPinRuleDigits, cs.onSurfaceVariant),
      0 => (linkPinProblem(pin) ?? linkPinRule, cs.error),
      1 => ('Good. Longer is stronger.', cs.tertiary),
      _ => ('Strong.', cs.primary),
    };
    final keyboard = _letters ? TextInputType.visiblePassword : TextInputType.number;
    final formatters = _letters ? null : [FilteringTextInputFormatter.digitsOnly];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'You type this PIN in the extension. It is only for ${widget.browserName}.',
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                key: const Key('locked-pin-kind'),
                segments: const [
                  ButtonSegment(value: true, icon: Icon(LucideIcons.caseSensitive), label: Text('Letters & numbers')),
                  ButtonSegment(value: false, icon: Icon(LucideIcons.hash), label: Text('Numbers only')),
                ],
                selected: {_letters},
                showSelectedIcon: false,
                onSelectionChanged: (v) => _setLetters(v.first),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('locked-pin'),
              controller: _pin,
              focusNode: _pinFocus,
              obscureText: !_show,
              keyboardType: keyboard,
              inputFormatters: formatters,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 64,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'PIN',
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide' : 'Show',
                  icon: Icon(_show ? LucideIcons.eyeOff : LucideIcons.eye),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text(hint, style: theme.textTheme.bodySmall?.copyWith(color: hintColor)),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('locked-pin-confirm'),
              controller: _confirm,
              obscureText: !_show,
              keyboardType: keyboard,
              inputFormatters: formatters,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 64,
              decoration: const InputDecoration(labelText: 'Same PIN again', counterText: ''),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _next(),
            ),
          ],
        ),
      ),
    ];
  }

  /// Step 3: when it turns off by itself, as radio rows in connected cards.
  List<Widget> _expiryStep(ColorScheme cs) => [
    const SizedBox(height: 8),
    SettingsGroup(
      children: [
        for (var i = 0; i < lockedLifetimes.length; i++)
          SettingsRadioTile(
            key: ValueKey('locked-lifetime-$i'),
            icon: lockedLifetimes[i].$2 == null ? LucideIcons.infinity : LucideIcons.timer,
            title: lockedLifetimes[i].$1,
            subtitle: lockedLifetimes[i].$2 == null ? 'Stays on until you turn it off here.' : null,
            selected: i == _lifetime,
            onTap: () => setState(() => _lifetime = i),
          ),
      ],
    ),
    if (lockedLifetimes[_lifetime].$2 == null) ...[
      const SizedBox(height: 16),
      SettingsGroup(
        children: [
          SettingsTile(
            leading: Icon(LucideIcons.triangleAlert, size: 24, color: cs.error),
            title: 'Never expires',
            subtitle: lockedNeverWarning,
          ),
        ],
      ),
    ],
    const SettingsFooter(
      'You confirm with your fingerprint or phone PIN. The PIN is never stored: it opens a copy of the vault '
      'key that only this phone\'s secure hardware can use.',
    ),
  ];
}

/// The PIN hint for each keyboard (both kinds are always accepted).
const lockedPinRuleLetters = 'At least 8 characters, including a letter.';
const lockedPinRuleDigits = 'At least 10 digits, not a run like 1234567890.';

/// The short warning shown wherever "Never" expiry is chosen or on.
const lockedNeverWarning =
    'Until you turn it off, anyone with this phone and that computer is only the PIN away from your documents.';

/// "On until 3 Jan, 14:00" for the browser's "Use while locked" row.
String lockedSubtitle(LinkEscrowInfo? i) {
  if (i == null) return 'Off. Copy only while Vauleto is unlocked';
  final parts = [lockedUntil(i)];
  if (i.failures > 0) parts.add('${linkEscrowMaxFailures - i.failures} tries left');
  if (i.weakPin == true) parts.add('Weak PIN');
  return parts.join(' · ');
}

/// "On until 3 Jan, 14:00" or "On · Never expires".
String lockedUntil(LinkEscrowInfo i) {
  final exp = i.expiresAt;
  if (exp == null) return 'On · Never expires';
  return 'On until ${DateFormat.MMMd().add_Hm().format(DateTime.fromMillisecondsSinceEpoch(exp))}';
}

/// "Expires 3 Jan" (or "never expires") for the paired browser's list row.
String lockedShort(LinkEscrowInfo i) {
  final exp = i.expiresAt;
  if (exp == null) return 'Use while locked, never expires';
  return 'Use while locked until ${DateFormat.MMMd().format(DateTime.fromMillisecondsSinceEpoch(exp))}';
}

/// The last uses while locked (newest first), as settings rows.
class LockedAccessLog extends StatelessWidget {
  const LockedAccessLog({super.key, required this.entries, this.showBrowser = true});
  final List<LinkAccessEntry> entries;

  /// Off on a browser's own page, where the name is the page title.
  final bool showBrowser;

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat.MMMd().add_Hm();
    if (entries.isEmpty) {
      return const SettingsTile(icon: LucideIcons.history, title: 'Nothing yet', enabled: false);
    }
    return Column(
      children: [
        for (final e in entries)
          SettingsTile(
            icon: LucideIcons.history,
            title: e.what,
            subtitle: [if (showBrowser) e.browser, fmt.format(DateTime.fromMillisecondsSinceEpoch(e.at))].join(' · '),
          ),
      ],
    );
  }
}
