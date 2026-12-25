import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_controller.dart';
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
    final camera = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text(
                'Pair a new browser',
                style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'In the extension on your computer, choose "Pair with phone". Then scan its code.',
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
            ),
            SettingsTile(icon: LucideIcons.camera, title: 'Scan with camera', onTap: () => Navigator.pop(ctx, true)),
            SettingsTile(
              icon: LucideIcons.image,
              title: 'Choose a picture of the code',
              onTap: () => Navigator.pop(ctx, false),
            ),
            const SettingsFooter(
                'Only scan a code from your own browser. It connects right away; later connections ask you first '
                '(you can turn that off for the browser).'),
          ],
        ),
      ),
    );
    if (camera == null || !mounted) return;
    final PairingScanResult result;
    try {
      result = await scanPairingCode(camera: camera);
    } catch (e) {
      _snack('Could not read the picture');
      return;
    }
    if (!mounted) return;
    switch (result) {
      case PairingScanCancelled():
        return;
      case PairingScanNoCode():
        _snack('No Vauleto pairing code found. Hold the phone steady and fill the frame with the code.');
        return;
      case PairingScanOutdated():
        _snack('This browser extension is out of date. Update Vauleto Link in the browser, then pair again.');
        return;
      case PairingScanFound(:final code):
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
                      if (_escrow.browsers.value.isNotEmpty)
                        SettingsTile(
                          icon: LucideIcons.shieldOff,
                          title: 'Stop all access while locked',
                          subtitle: 'Browsers then work only while Vauleto is unlocked',
                          destructive: true,
                          onTap: _disableAllLocked,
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
