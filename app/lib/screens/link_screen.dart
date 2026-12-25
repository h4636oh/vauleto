import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_controller.dart';
import '../link/link_crypto.dart';
import '../link/link_escrow.dart';
import '../link/link_locked_ui.dart';
import '../link/link_overlay.dart';
import '../link/link_pairing.dart';
import '../link/link_qr_scan.dart';
import '../link/link_server.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../widgets/app_snack.dart';
import '../widgets/motion.dart';
import '../widgets/settings_tiles.dart';
import 'link_browser_screen.dart';
import 'link_help_screens.dart';

/// Settings › Browser link, laid out like Android's settings pages: a short
/// description, the main "Use Browser link" switch, then grouped rows
/// (connected now, paired browsers, security, help). Each paired browser
/// opens its own page (lib/screens/link_browser_screen.dart) with "Ask
/// before connecting", "Use while locked" and Remove. Scanning a browser's
/// code pairs it at once (the scan is the approval); paired browsers then
/// connect by themselves.
class LinkScreen extends ConsumerStatefulWidget {
  const LinkScreen({super.key});

  @override
  ConsumerState<LinkScreen> createState() => _LinkScreenState();
}

class _LinkScreenState extends ConsumerState<LinkScreen> {
  LinkServer get _server => LinkServer.instance;
  bool _enabled = false;
  bool _loading = true;
  bool _busy = false;
  List<PairedBrowser> _paired = const [];
  StreamSubscription<LinkEvent>? _events;
  LinkEscrow get _escrow => LinkController.escrow;

  @override
  void initState() {
    super.initState();
    _events = _server.events.listen((e) {
      if (!mounted) return;
      if (e is LinkConnectedEvent || e is LinkDisconnectedEvent) _loadPaired();
      if (!LinkOverlay.isMounted) showLinkEventSnackBar(context, e);
    });
    _escrow.browsers.addListener(_onEscrow);
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    _escrow.browsers.removeListener(_onEscrow);
    super.dispose();
  }

  void _onEscrow() {
    if (mounted) setState(() {});
  }

  ProviderContainer get _container => ProviderScope.containerOf(context, listen: false);

  Future<void> _load() async {
    final enabled = await SecurePairingStore.isEnabled();
    await _loadPaired();
    await _escrow.load(paired: {for (final b in _paired) b.id});
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _loading = false;
    });
    // Already on from before notifications were asked for: ask once now.
    if (enabled) unawaited(NativeBridge.requestNotificationPermission());
    if (enabled && !_server.isRunning) await _start();
    if (_server.isRunning) await _server.refreshAddresses();
  }

  Future<void> _loadPaired() async {
    final list = await _server.store.all();
    if (!mounted) return;
    setState(() => _paired = list..sort((a, b) => b.created.compareTo(a.created)));
  }

  Future<void> _start() async {
    try {
      await LinkController.start(_container);
    } catch (e) {
      _snack('Could not start the link: $e');
    }
  }

  Future<void> _toggle(bool on) async {
    setState(() {
      _enabled = on;
      _busy = true;
    });
    // The "Connected to …" notification (with Stop) needs this on Android 13+.
    if (on) unawaited(NativeBridge.requestNotificationPermission());
    try {
      await LinkController.setEnabled(_container, on);
    } catch (e) {
      _snack('Could not start the link: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    showAppSnack(context, text);
  }

  Future<void> _open(Widget page) async {
    await VauletoMotion.push(context, page);
    if (mounted) await _loadPaired();
  }

  Future<void> _pair() async {
    final picked = await showModalBottomSheet<_PairSheetResult>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => const PairBrowserSheet(),
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case _PairSheetHelp():
        await _open(const LinkSetupScreen());
      case _PairSheetCode(:final code):
        // Scanning the code is the approval: no extra dialog, and the
        // browser's first connection goes through without an Allow tap.
        // Later connections ask first ("Ask before connecting", on by
        // default; the user can turn it off per browser).
        await LinkController.pairBrowser(PairedBrowser.fromCode(code));
        await _loadPaired();
        _snack('Paired with ${code.name}. It connects in a moment.');
    }
  }

  Future<void> _disableAllLocked() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(LucideIcons.shieldOff),
        title: const Text('Stop all access while locked?'),
        content: const Text(
          'Every browser then works only while Vauleto is unlocked.\n'
          'To allow one again, turn it on with a new PIN.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Stop')),
        ],
      ),
    );
    if (ok != true) return;
    await _escrow.disableAll();
    _snack('Browsers now work only while Vauleto is unlocked');
  }

  /// The Security section's "Use while locked" row: which browsers have it.
  String _lockedSummary() {
    final on = _escrow.browsers.value;
    if (on.isEmpty) return 'Off for every browser';
    if (on.length == 1) {
      final name = _paired.where((b) => on.containsKey(b.id)).firstOrNull?.name;
      if (name != null) return 'On for $name';
    }
    return 'On for ${on.length} browsers';
  }

  /// Off: stops it for every browser (after asking). On needs a PIN per
  /// browser, set on that browser's page.
  Future<void> _toggleLocked(bool on) async {
    if (!on) return _disableAllLocked();
    final usable = _paired.where((b) => !b.outdated).toList();
    if (usable.length == 1) {
      await _open(LinkBrowserScreen(browser: usable.single));
    } else {
      _snack('Open a browser below to turn it on with a PIN');
    }
  }

  /// "Connected · Use while locked until 3 Jan" or "Last used 2 h ago".
  String _browserSubtitle(PairedBrowser b, bool connected) {
    final used = b.lastUsed;
    if (b.outdated) return 'Update needed: remove it and pair the browser again';
    final parts = <String>[
      if (connected) 'Connected' else if (used != null) 'Last used ${linkAgo(used)}' else 'Not used yet',
      if (_escrow.browsers.value[b.id] case final info?) lockedShort(info),
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = ref.watch(vaultProvider.select((s) => s.isAppUnlocked));
    final canPair = !_loading && !_busy && _enabled;

    return Scaffold(
      appBar: AppBar(title: const Text('Browser link')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ValueListenableBuilder<List<LinkConnection>>(
              valueListenable: _server.connections,
              builder: (context, conns, _) => ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  const SettingsIntro('Copy fields and scans from this phone into Chrome or Firefox on your computer.'),
                  SettingsMainSwitch(
                    title: 'Use Browser link',
                    subtitle: unlocked ? null : 'Unlock Vauleto to change this',
                    value: _enabled,
                    onChanged: _busy || !unlocked ? null : _toggle,
                  ),
                  if (!LinkOverlay.isMounted)
                    ValueListenableBuilder<List<LinkApprovalRequest>>(
                      valueListenable: _server.approvals,
                      builder: (context, reqs, _) => reqs.isEmpty
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                              child: LinkApprovalCard(key: ObjectKey(reqs.first), request: reqs.first),
                            ),
                    ),
                  // Only when the phone has no Wi-Fi address: then nothing can find it.
                  if (_enabled)
                    ValueListenableBuilder<LinkServerInfo?>(
                      valueListenable: _server.info,
                      builder: (context, info, _) => info != null && info.addresses.isEmpty
                          ? SettingsGroup(
                              children: [
                                SettingsTile(
                                  icon: LucideIcons.wifiOff,
                                  title: 'Not on Wi-Fi',
                                  subtitle: 'Join the same Wi-Fi as your computer',
                                  trailing: IconButton(
                                    tooltip: 'Check again',
                                    icon: const Icon(LucideIcons.refreshCw),
                                    onPressed: _server.refreshAddresses,
                                  ),
                                ),
                              ],
                            )
                          : const SizedBox.shrink(),
                    ),
                  if (conns.isNotEmpty) ...[
                    const SettingsSectionHeader('Connected now'),
                    SettingsGroup(
                      children: [
                        for (final c in conns)
                          SettingsTile(
                            icon: LucideIcons.plug,
                            title: c.name,
                            subtitle: '${c.locked ? 'With PIN · ' : ''}Since ${DateFormat.Hm().format(c.since)}',
                            trailing: TextButton(
                              onPressed: () => _server.disconnect(c.sessionId),
                              child: const Text('Disconnect'),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SettingsSectionHeader('Paired browsers'),
                  SettingsGroup(
                    children: [
                      for (final b in _paired)
                        SettingsTile(
                          icon: LucideIcons.laptop,
                          title: b.name,
                          subtitle: _browserSubtitle(b, conns.any((c) => c.browserId == b.id)),
                          chevron: true,
                          onTap: () => _open(LinkBrowserScreen(browser: b)),
                        ),
                      SettingsTile(
                        icon: LucideIcons.plus,
                        title: 'Pair a new browser',
                        subtitle: _enabled ? 'Scan the code shown in the extension' : 'Turn on Browser link first',
                        enabled: canPair,
                        onTap: canPair ? _pair : null,
                      ),
                    ],
                  ),
                  const SettingsSectionHeader('Security'),
                  SettingsGroup(
                    children: [
                      if (_paired.isNotEmpty)
                        SettingsSwitchTile(
                          icon: LucideIcons.lockKeyhole,
                          title: 'Use while locked',
                          subtitle: _lockedSummary(),
                          value: _escrow.browsers.value.isNotEmpty,
                          onChanged: _toggleLocked,
                        ),
                      SettingsTile(
                        icon: LucideIcons.shieldCheck,
                        title: 'How it keeps your data safe',
                        subtitle: 'Wi-Fi only, encrypted, paired browsers only',
                        chevron: true,
                        onTap: () => _open(const LinkSafetyScreen()),
                      ),
                    ],
                  ),
                  const SettingsSectionHeader('Help'),
                  SettingsGroup(
                    children: [
                      SettingsTile(
                        icon: LucideIcons.circleHelp,
                        title: 'How to set up',
                        subtitle: 'Three steps',
                        chevron: true,
                        onTap: () => _open(const LinkSetupScreen()),
                      ),
                      SettingsTile(
                        icon: LucideIcons.lifeBuoy,
                        title: 'Having trouble?',
                        subtitle: 'Tips, and this phone\'s address',
                        chevron: true,
                        onTap: () => _open(const LinkTroubleScreen()),
                      ),
                    ],
                  ),
                  const SettingsFooter('Works while Vauleto is unlocked and both devices are on the same Wi-Fi.'),
                ],
              ),
            ),
    );
  }
}

/// What [PairBrowserSheet] closes with: a scanned code, or "How to set up".
sealed class _PairSheetResult {
  const _PairSheetResult();
}

class _PairSheetCode extends _PairSheetResult {
  const _PairSheetCode(this.code);
  final LinkPairingCode code;
}

class _PairSheetHelp extends _PairSheetResult {
  const _PairSheetHelp();
}

/// The "Pair a browser" sheet: a short how-to, "Scan code" (live scanner)
/// and "Choose a photo" (a screenshot or picture of the code). Problems
/// (no code, outdated extension) show in the sheet so the user can try
/// again; a found code closes it and the screen pairs the browser.
@visibleForTesting
class PairBrowserSheet extends StatefulWidget {
  const PairBrowserSheet({super.key});

  @override
  State<PairBrowserSheet> createState() => _PairBrowserSheetState();
}

class _PairBrowserSheetState extends State<PairBrowserSheet> {
  bool _busy = false;
  String? _status; // progress line
  String? _error; // last problem

  Future<void> _run(Future<PairingScanResult> Function() scan, {required bool live}) async {
    setState(() {
      _busy = true;
      _status = null;
      _error = null;
    });
    final PairingScanResult result;
    try {
      result = await scan();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
          _error = live ? 'Could not scan. Try again, or choose a photo of the code.' : 'Could not read the picture.';
        });
      }
      return;
    }
    if (!mounted) return;
    if (result case PairingScanFound(:final code)) {
      Navigator.pop(context, _PairSheetCode(code));
      return;
    }
    setState(() {
      _busy = false;
      _status = null;
      _error = switch (result) {
        PairingScanNoCode() =>
          live
              ? 'That isn\'t a Vauleto pairing code. Scan the code shown by Vauleto Link in your browser.'
              : 'No Vauleto pairing code found in the picture. Use a clear screenshot of the whole code.',
        PairingScanOutdated() =>
          'This browser extension is out of date. Update Vauleto Link in the browser, then pair again.',
        _ => null, // cancelled
      };
    });
  }

  void _scan() => _run(
    () => scanPairingCodeLive(
      onPreparing: () {
        if (mounted) setState(() => _status = 'Getting the scanner ready…');
      },
    ),
    live: true,
  );

  void _photo() => _run(() => scanPairingCode(camera: false), live: false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SettingsSheetTitle('Pair a browser'),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Text(
                'Open Vauleto Link in your browser and choose "Pair with phone". Then scan the code it shows.',
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.icon(
                key: const ValueKey('pair-scan'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _busy ? null : _scan,
                icon: const Icon(LucideIcons.scanQrCode),
                label: const Text('Scan code'),
              ),
            ),
            const SizedBox(height: 8),
            SettingsGroup(
              children: [
                SettingsTile(
                  icon: LucideIcons.image,
                  title: 'Choose a photo',
                  subtitle: 'A screenshot or picture of the code',
                  enabled: !_busy,
                  onTap: _busy ? null : _photo,
                ),
              ],
            ),
            if (_status != null || _error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_status != null)
                      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    else
                      Icon(LucideIcons.circleAlert, size: 18, color: cs.error),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _status ?? _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: _status != null ? cs.onSurfaceVariant : cs.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SettingsFooter(
              'Only scan a code from your own browser. It connects right away; later connections ask you first '
              '(you can turn that off for the browser).',
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton.icon(
                  onPressed: _busy ? null : () => Navigator.pop(context, const _PairSheetHelp()),
                  icon: const Icon(LucideIcons.circleHelp, size: 18),
                  label: const Text('How to set up'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
