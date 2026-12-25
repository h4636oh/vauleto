import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_controller.dart';
import '../link/link_overlay.dart';
import '../link/link_pairing.dart';
import '../link/link_qr_scan.dart';
import '../link/link_server.dart';
import '../providers/vault_provider.dart';

/// Settings › Browser link: switch the phone↔browser link on or off, pair
/// and remove browsers. The extension finds the phone by itself; the address
/// is only shown under "Having trouble?". Pairing is only offered while the
/// link is on. Scanning a browser's code pairs it at once (the scan is the
/// approval); paired browsers then connect by themselves, each with an
/// optional "Ask before connecting".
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

  @override
  void initState() {
    super.initState();
    _events = _server.events.listen((e) {
      if (!mounted) return;
      if (e is LinkConnectedEvent || e is LinkDisconnectedEvent) _loadPaired();
      if (!LinkOverlay.isMounted) showLinkEventSnackBar(context, e);
    });
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  ProviderContainer get _container => ProviderScope.containerOf(context, listen: false);

  Future<void> _load() async {
    final enabled = await SecurePairingStore.isEnabled();
    await _loadPaired();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _loading = false;
    });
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
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pair() async {
    final camera = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Pair a browser'),
              subtitle: Text(
                'On your computer, open the Vauleto Link extension, choose "Pair with phone", and scan the code it '
                'shows. Only scan a code from your own browser: once paired, it connects by itself.',
              ),
            ),
            ListTile(
              leading: const Icon(LucideIcons.camera),
              title: const Text('Scan with camera'),
              onTap: () => Navigator.pop(ctx, true),
            ),
            ListTile(
              leading: const Icon(LucideIcons.image),
              title: const Text('Choose a picture of the code'),
              onTap: () => Navigator.pop(ctx, false),
            ),
            const SizedBox(height: 8),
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
      case PairingScanFound(:final code):
        // Scanning the code is the approval: no extra dialog, and the
        // browser's first connection goes through without an Allow tap.
        await _server.store.add(PairedBrowser.fromCode(code));
        _server.pairingsChanged();
        await _loadPaired();
        _snack('Paired with ${code.name}. It connects in a moment.');
    }
  }

  Future<void> _setAsk(PairedBrowser b, bool ask) async {
    await _server.store.setAsk(b.id, ask);
    _server.pairingsChanged();
    await _loadPaired();
  }

  Future<void> _remove(PairedBrowser b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${b.name}?'),
        content: const Text('It will no longer be able to connect. To use it again, pair it again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await _server.store.remove(b.id);
    _server.pairingsChanged();
    for (final c in _server.connections.value) {
      if (c.browserId == b.id) _server.disconnect(c.sessionId);
    }
    await _loadPaired();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final unlocked = ref.watch(vaultProvider.select((s) => s.isAppUnlocked));
    final hasPaired = _paired.isNotEmpty;
    final canPair = !_loading && !_busy && _enabled;

    final pairButton = SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: canPair ? _pair : null,
        icon: const Icon(LucideIcons.scanQrCode),
        label: const Text('Pair a browser'),
      ),
    );

    final privacy = Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.shieldCheck, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Stays on your Wi-Fi and is encrypted. Works only while Vauleto is unlocked and Browser link is on. '
              'Only browsers you paired can connect, and you see when one does.',
              style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );

    // Only when the phone has no LAN address: then nothing can find it.
    final wifiWarning = ValueListenableBuilder<LinkServerInfo?>(
      valueListenable: _server.info,
      builder: (context, info, _) => info != null && info.addresses.isEmpty
          ? _NoWifiCard(onRefresh: _server.refreshAddresses)
          : const SizedBox.shrink(),
    );

    final trouble = Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        leading: const Icon(LucideIcons.lifeBuoy),
        title: const Text('Having trouble?'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ValueListenableBuilder<LinkServerInfo?>(
            valueListenable: _server.info,
            builder: (context, info, _) => _AddressCard(
              info: info,
              onCopied: () => _snack('Address copied'),
            ),
          ),
        ],
      ),
    );

    final List<Widget> content;
    if (!_enabled) {
      content = [
        const _Header('How it works'),
        const _Steps(_howItWorks),
        privacy,
        if (hasPaired) ..._pairedSection(cs),
      ];
    } else if (!hasPaired) {
      content = [
        wifiWarning,
        const _Header('Pair your browser'),
        const _Steps(_howItWorks),
        privacy,
        const SizedBox(height: 8),
        trouble,
      ];
    } else {
      content = [
        ValueListenableBuilder<List<LinkConnection>>(
          valueListenable: _server.connections,
          builder: (context, conns, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (conns.isNotEmpty) const _Header('Connected now'),
              for (final c in conns)
                ListTile(
                  leading: Icon(LucideIcons.plug, color: cs.primary),
                  title: Text(c.name),
                  subtitle: Text('Since ${DateFormat.Hm().format(c.since)}'),
                  trailing: TextButton(
                    onPressed: () => _server.disconnect(c.sessionId),
                    child: const Text('Disconnect'),
                  ),
                ),
            ],
          ),
        ),
        ..._pairedSection(cs),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: canPair ? _pair : null,
              icon: const Icon(LucideIcons.scanQrCode, size: 18),
              label: const Text('Pair another browser'),
            ),
          ),
        ),
        wifiWarning,
        Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: const ExpansionTile(
            leading: Icon(LucideIcons.circleHelp),
            title: Text('How to use'),
            childrenPadding: EdgeInsets.only(bottom: 8),
            children: [_Steps(_howItWorks)],
          ),
        ),
        trouble,
        privacy,
      ];
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Browser link')),
      // Alone in its row, so full width. Shown until a browser is paired;
      // after that, a smaller "Pair another browser" sits in the list.
      bottomNavigationBar: _loading || (_enabled && hasPaired)
          ? null
          : SafeArea(minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16), child: pairButton),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                SwitchListTile(
                  secondary: const Icon(LucideIcons.monitorSmartphone),
                  title: const Text('Browser link'),
                  subtitle: Text(
                    unlocked
                        ? 'Copy fields and scans from this phone into Chrome or Firefox on the same Wi-Fi'
                        : 'Unlock Vauleto to change this',
                  ),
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
                ...content,
              ],
            ),
    );
  }

  List<Widget> _pairedSection(ColorScheme cs) => [
        const _Header('Paired browsers'),
        for (final b in _paired) ...[
          ListTile(
            leading: const Icon(LucideIcons.laptop),
            title: Text(b.name),
            subtitle: Text(_pairedSubtitle(b)),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(LucideIcons.trash2),
              onPressed: () => _remove(b),
            ),
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            dense: true,
            title: const Text('Ask before connecting'),
            subtitle: Text(b.ask ? 'You tap Allow each time' : 'Connects by itself; you see a notice'),
            value: b.ask,
            onChanged: (v) => _setAsk(b, v),
          ),
        ],
      ];

  static const _howItWorks = [
    'Turn on Browser link.',
    'On your computer, open the Vauleto Link extension (Chrome or Firefox) and choose "Pair with phone".',
    'Tap "Pair a browser" and scan the code. That\'s it: the extension finds this phone and connects by itself.',
  ];

  static String _pairedSubtitle(PairedBrowser b) {
    final fmt = DateFormat.yMMMd();
    final paired = 'Paired ${fmt.format(DateTime.fromMillisecondsSinceEpoch(b.created))}';
    final used = b.lastUsed;
    return used == null ? paired : '$paired · last used ${fmt.format(DateTime.fromMillisecondsSinceEpoch(used))}';
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps(this.steps);
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      child: Column(
        children: [
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: cs.primaryContainer,
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(steps[i], style: theme.textTheme.bodyMedium),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _NoWifiCard extends StatelessWidget {
  const _NoWifiCard({required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Card(
        elevation: 0,
        color: cs.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(LucideIcons.wifiOff, color: cs.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Not on Wi-Fi. Connect this phone to the same Wi-Fi as your computer, or turn on its hotspot.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              IconButton(tooltip: 'Check again', icon: const Icon(LucideIcons.refreshCw), onPressed: onRefresh),
            ],
          ),
        ),
      ),
    );
  }
}

/// Under "Having trouble?": tips and this phone's address for the
/// extension's hidden manual entry.
class _AddressCard extends StatelessWidget {
  const _AddressCard({required this.info, required this.onCopied});
  final LinkServerInfo? info;
  final VoidCallback onCopied;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant);
    final i = info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Keep Vauleto open and unlocked, and use the same Wi-Fi on both devices (guest Wi-Fi often keeps '
          'devices apart). If the extension still can\'t find this phone, choose "Can\'t find your phone?" '
          'there and enter:',
          style: muted,
        ),
        const SizedBox(height: 6),
        if (i == null)
          Text('Starting…', style: theme.textTheme.bodyMedium)
        else if (i.addresses.isEmpty)
          Text('No Wi-Fi address yet.', style: theme.textTheme.bodyMedium)
        else
          for (final a in i.addresses)
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    a,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy address',
                  icon: const Icon(LucideIcons.copy, size: 20),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: a));
                    onCopied();
                  },
                ),
              ],
            ),
      ],
    );
  }
}
