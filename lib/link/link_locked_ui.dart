// Browser link › a paired browser › "Use while locked": the setup sheet
// (warning, PIN, expiry) and the access log. The escrow itself is
// lib/link/link_escrow.dart.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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

/// Asks for a PIN (twice) and an expiry. Returns null when cancelled.
Future<LockedSetupChoice?> showUseWhileLockedSetup(BuildContext context, {required String browserName}) =>
    showModalBottomSheet<LockedSetupChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _SetupSheet(browserName: browserName),
      ),
    );

class _SetupSheet extends StatefulWidget {
  const _SetupSheet({required this.browserName});
  final String browserName;

  @override
  State<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends State<_SetupSheet> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  bool _letters = false;
  bool _show = false;
  int _lifetime = 1; // 7 days
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _pin.text;
    final problem = linkPinProblem(pin);
    if (problem != null) return setState(() => _error = problem);
    if (_confirm.text != pin) return setState(() => _error = 'The two PINs differ');
    Navigator.pop(context, LockedSetupChoice(pin, lockedLifetimes[_lifetime].$2));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final pin = _pin.text;
    final strength = pin.isEmpty ? null : linkPinStrength(pin);
    final (hint, hintColor) = switch (strength) {
      null => ('At least 6 digits. Longer, or with letters, is safer.', cs.onSurfaceVariant),
      0 when linkPinProblem(pin) != null => (linkPinProblem(pin)!, cs.error),
      0 => ('Weak: fine for a day or so. Use 8+ digits or letters for longer.', cs.error),
      1 => ('Fair. Letters and 10+ characters make it strong.', cs.tertiary),
      _ => ('Strong.', cs.primary),
    };
    final keyboard = _letters ? TextInputType.visiblePassword : TextInputType.number;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Use while locked', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: cs.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(LucideIcons.triangleAlert, color: cs.onErrorContainer, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${widget.browserName} will be able to copy your documents and scans while Vauleto is '
                        'locked, after typing this PIN in the extension. So can anyone who has that computer and '
                        'the PIN while it is on the same Wi-Fi as this phone. Your phone shows a notification '
                        'each time. 5 wrong PINs turn this off. Closing Vauleto from Recents stops it.',
                        style: theme.textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('locked-pin'),
              controller: _pin,
              obscureText: !_show,
              keyboardType: keyboard,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 64,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'New PIN for this browser',
                border: const OutlineInputBorder(),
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
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _letters = !_letters),
                icon: Icon(_letters ? LucideIcons.hash : LucideIcons.caseSensitive, size: 18),
                label: Text(_letters ? 'Digits only' : 'Use letters too'),
              ),
            ),
            TextField(
              key: const Key('locked-pin-confirm'),
              controller: _confirm,
              obscureText: !_show,
              keyboardType: keyboard,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 64,
              decoration: const InputDecoration(
                labelText: 'Same PIN again',
                border: OutlineInputBorder(),
                counterText: '',
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            Text('Turns off by itself after', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: [
                  for (var i = 0; i < lockedLifetimes.length; i++)
                    ButtonSegment(value: i, label: Text(lockedLifetimes[i].$1)),
                ],
                selected: {_lifetime},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _lifetime = s.first),
              ),
            ),
            if (lockedLifetimes[_lifetime].$2 == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                child: Text('Stays on until you turn it off here.',
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _submit,
                icon: const Icon(LucideIcons.fingerprint),
                label: const Text('Turn on'),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'You confirm with your fingerprint or phone PIN. The PIN is never stored: it opens a copy of the '
              'vault key that only this phone\'s secure hardware can use.',
              style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// "On · until 1 Jan · 1 remembered" for the browser's tile.
String lockedSubtitle(LinkEscrowInfo? i) {
  if (i == null) return 'Off · copy only while Vauleto is unlocked';
  final exp = i.expiresAt;
  final until = exp == null
      ? 'never expires'
      : 'until ${DateFormat.MMMd().add_Hm().format(DateTime.fromMillisecondsSinceEpoch(exp))}';
  final parts = ['On with a PIN', until];
  if (i.remembered > 0) parts.add('remembered on the browser');
  if (i.failures > 0) parts.add('${linkEscrowMaxFailures - i.failures} tries left');
  return parts.join(' · ');
}

/// The last uses while locked (newest first).
class LockedAccessLog extends StatelessWidget {
  const LockedAccessLog({super.key, required this.entries});
  final List<LinkAccessEntry> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fmt = DateFormat.MMMd().add_Hm();
    if (entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Nothing yet.', style: theme.textTheme.bodyMedium),
      );
    }
    return Column(
      children: [
        for (final e in entries)
          ListTile(
            dense: true,
            leading: const Icon(LucideIcons.history, size: 18),
            title: Text(e.what),
            subtitle: Text('${e.browser} · ${fmt.format(DateTime.fromMillisecondsSinceEpoch(e.at))}'),
          ),
      ],
    );
  }
}
