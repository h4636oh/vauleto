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

/// Settings › Browser link: switch the phone↔browser link on or off, show the
/// address to type into the extension, pair and remove browsers.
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
              subtitle: Text('In the browser, click the Vauleto icon, then "Pair with phone", and scan the code it shows.'),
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
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Pair with ${code.name}?'),
            content: const Text(
              'Only pair a browser you just set up yourself. You will still be asked to allow each connection.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pair')),
            ],
          ),
        );
        if (ok != true) return;
        await _server.store.add(PairedBrowser.fromCode(code));
        await _loadPaired();
        if (!_enabled) await _toggle(true);
        _snack('Paired with ${code.name}');
    }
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

    return Scaffold(
      appBar: AppBar(title: const Text('Browser link')),
      // Alone in its row, so full width (app-wide button style).
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _loading ? null : _pair,
            icon: const Icon(LucideIcons.scanQrCode),
            label: const Text('Pair a browser'),
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                SwitchListTile(
                  secondary: const Icon(LucideIcons.monitorSmartphone),
                  title: const Text('Allow browser connections'),
                  subtitle: const Text('Same Wi-Fi only, and only while Vauleto is unlocked'),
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
                ValueListenableBuilder<LinkServerInfo?>(
                  valueListenable: _server.info,
                  builder: (context, info, _) => _AddressCard(
                    enabled: _enabled,
                    info: info,
                    onRefresh: _server.refreshAddresses,
                  ),
                ),
                ValueListenableBuilder<List<LinkConnection>>(
                  valueListenable: _server.connections,
                  builder: (context, conns, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (conns.isNotEmpty) _Header('Connected now'),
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
                _Header('Paired browsers'),
                if (_paired.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                    child: Text(
                      'None yet. Install the Vauleto extension in Chrome or Firefox, click its icon, '
                      'choose "Pair with phone", then tap "Pair a browser" here.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                for (final b in _paired)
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
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                  child: Text(
                    'The browser sees document names, field labels and scan names. Values and scans are sent '
                    'only when you click them in the browser, encrypted end to end. Nothing goes through the internet.',
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
    );
  }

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

class _AddressCard extends StatelessWidget {
  const _AddressCard({required this.enabled, required this.info, required this.onRefresh});
  final bool enabled;
  final LinkServerInfo? info;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final i = info;
    Widget body;
    if (i == null) {
      body = Text('Starting…', style: theme.textTheme.bodyMedium);
    } else if (i.addresses.isEmpty) {
      body = Row(
        children: [
          Icon(LucideIcons.wifiOff, color: cs.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'No Wi-Fi address. Connect this phone to the same Wi-Fi as the computer, or turn on its hotspot.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          IconButton(tooltip: 'Check again', icon: const Icon(LucideIcons.wifi), onPressed: onRefresh),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('In the browser, connect to', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 6),
          for (final a in i.addresses)
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    a,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy address',
                  icon: const Icon(LucideIcons.copy, size: 20),
                  onPressed: () => Clipboard.setData(ClipboardData(text: a)),
                ),
              ],
            ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Card(
        elevation: 0,
        color: cs.surfaceContainerHighest,
        child: Padding(padding: const EdgeInsets.all(16), child: body),
      ),
    );
  }
}
