import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../link/link_controller.dart';
import '../link/link_escrow.dart';
import '../link/link_locked_ui.dart';
import '../link/link_pairing.dart';
import '../link/link_server.dart';
import '../providers/vault_provider.dart';
import '../security/biometric_service.dart';
import '../security/crypto_service.dart';
import '../security/native_bridge.dart';
import '../widgets/app_snack.dart';
import '../widgets/settings_tiles.dart';
import 'link_locked_info_screen.dart';

/// "2 h ago", "Yesterday", "3 Jan" for when a browser was last used.
String linkAgo(int ms, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(ms);
  final n = now ?? DateTime.now();
  final d = n.difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 2) return 'yesterday';
  return at.year == n.year ? DateFormat.MMMd().format(at) : DateFormat.yMMMd().format(at);
}

/// Browser link › a paired browser: how it connects, "Use while locked",
/// its recent activity and Remove.
class LinkBrowserScreen extends ConsumerStatefulWidget {
  const LinkBrowserScreen({super.key, required this.browser});
  final PairedBrowser browser;

  @override
  ConsumerState<LinkBrowserScreen> createState() => _LinkBrowserScreenState();
}

class _LinkBrowserScreenState extends ConsumerState<LinkBrowserScreen> {
  LinkServer get _server => LinkServer.instance;
  LinkEscrow get _escrow => LinkController.escrow;
  late PairedBrowser _b = widget.browser;
  List<LinkAccessEntry> _log = const [];
  bool _busy = false;
  StreamSubscription<LinkEvent>? _events;

  @override
  void initState() {
    super.initState();
    _escrow.browsers.addListener(_onEscrow);
    _events = _server.events.listen((e) {
      if (e is LinkConnectedEvent || e is LinkDisconnectedEvent) _reload();
      if (e is LinkConnectedEvent || e is LinkValueSentEvent) _loadLog();
    });
    _loadLog();
  }

  @override
  void dispose() {
    _events?.cancel();
    _escrow.browsers.removeListener(_onEscrow);
    super.dispose();
  }

  void _onEscrow() {
    if (!mounted) return;
    setState(() {});
    _loadLog();
  }

  Future<void> _reload() async {
    final all = await _server.store.all();
    if (!mounted) return;
    final b = all.where((x) => x.id == _b.id).firstOrNull;
    if (b == null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _b = b);
  }

  Future<void> _loadLog() async {
    final log = await _escrow.log.all();
    if (!mounted) return;
    setState(
      () => _log = [
        for (final e in log)
          if (e.browser == _b.name || e.browser == 'All browsers') e,
      ],
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    showAppSnack(context, text);
  }

  Future<void> _setAsk(bool ask) async {
    setState(() => _b = _b.copyWith(ask: ask));
    await _server.store.setAsk(_b.id, ask);
    _server.pairingsChanged();
    await _reload();
  }

  Future<void> _setLocked(bool on) async {
    if (on) return _enableLocked();
    await _escrow.disable(_b.id, browserName: _b.name);
    _snack('${_b.name} now works only while Vauleto is unlocked');
  }

  Future<void> _enableLocked() async {
    if (!ref.read(vaultProvider).isAppUnlocked) {
      _snack('Unlock Vauleto first');
      return;
    }
    final choice = await showUseWhileLockedSetup(context, browserName: _b.name);
    if (choice == null || !mounted) return;
    // Proves the owner is here (someone holding an unlocked phone is not
    // enough), and KeyGuard then releases the vault key for the copy.
    final ok = await BiometricService.authenticate(reason: 'Let ${_b.name} use Vauleto while it is locked');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final key = await CryptoService.keyBytesForLinkEscrow();
      final info = await _escrow.enable(
        browserId: _b.id,
        browserName: _b.name,
        pin: choice.pin,
        dbKey: key,
        lifetime: choice.lifetime,
      );
      unawaited(NativeBridge.requestNotificationPermission());
      _snack(
        info.level == 'software'
            ? 'On. Warning: this phone has no secure hardware for the key.'
            : 'On. Type the PIN in the extension when Vauleto is locked.',
      );
    } catch (e) {
      _snack('Could not turn it on: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    await _escrow.forgetRemembered(_b.id);
    _snack('${_b.name} will ask for the PIN again');
  }

  /// The explanation page, with this browser's status and main action.
  void _openInfo() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => UseWhileLockedInfoScreen(
        browserName: _b.name,
        browserId: _b.id,
        browsers: _escrow.browsers,
        onTurnOn: _enableLocked,
        onChangePin: _enableLocked,
        onTurnOff: () => _setLocked(false),
        onForget: _forget,
      ),
    ));
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(LucideIcons.trash2),
        title: Text('Remove ${_b.name}?'),
        content: const Text('It can no longer connect, also not while locked.\nTo use it again, pair it again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await LinkController.removeBrowser(_b);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final locked = _escrow.browsers.value[_b.id];
    final fmt = DateFormat.yMMMd();
    final used = _b.lastUsed;
    return Scaffold(
      appBar: AppBar(title: Text(_b.name)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SettingsIntro(
            'Paired ${fmt.format(DateTime.fromMillisecondsSinceEpoch(_b.created))}.\n'
            '${used == null ? 'Not used yet.' : 'Last used ${linkAgo(used)}.'}',
          ),
          ValueListenableBuilder<List<LinkConnection>>(
            valueListenable: _server.connections,
            builder: (context, conns, _) {
              final mine = conns.where((c) => c.browserId == _b.id).toList();
              if (mine.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SettingsSectionHeader('Connected now'),
                  SettingsGroup(
                    children: [
                      for (final c in mine)
                        SettingsTile(
                          icon: LucideIcons.plug,
                          title: c.locked ? 'Connected with PIN' : 'Connected',
                          subtitle: 'Since ${DateFormat.Hm().format(c.since)}',
                          trailing: TextButton(
                            onPressed: () => _server.disconnect(c.sessionId),
                            child: const Text('Disconnect'),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SettingsSectionHeader('Connecting'),
          SettingsGroup(
            children: [
              SettingsSwitchTile(
                icon: LucideIcons.handshake,
                title: 'Ask before connecting',
                subtitle: _b.ask ? 'You tap Allow each time' : 'Connects by itself and shows a notice',
                value: _b.ask,
                onChanged: _setAsk,
              ),
            ],
          ),
          const SettingsSectionHeader('While Vauleto is locked'),
          SettingsGroup(
            children: [
              SettingsSwitchTile(
                icon: LucideIcons.lockKeyholeOpen,
                title: 'Use while locked',
                subtitle: lockedSubtitle(locked),
                value: locked != null,
                onChanged: _busy ? null : _setLocked,
              ),
              if (locked != null) ...[
                if (locked.weakPin != false)
                  SettingsTile(
                    icon: LucideIcons.triangleAlert,
                    title: 'Weak PIN — set a new one',
                    subtitle: locked.weakPin == true
                        ? 'Use 8+ characters with a letter, or 10+ digits'
                        : 'Set before the stronger PIN rules; it may be easy to guess',
                    chevron: true,
                    onTap: _busy ? null : _enableLocked,
                  ),
                if (locked.expiresAt == null)
                  const SettingsTile(
                    icon: LucideIcons.infinity,
                    title: 'Never expires',
                    subtitle: lockedNeverWarning,
                  ),
                SettingsTile(
                  icon: LucideIcons.shieldCheck,
                  title: 'Protected by ${switch (locked.level) {
                    'strongbox' => 'StrongBox',
                    'software' => 'software only',
                    _ => 'secure hardware',
                  }}',
                  subtitle: locked.hardwareLimit
                      ? 'The phone\'s Keystore allows at most 5 PIN tries'
                      : 'PIN tries are counted by Vauleto (needs Android 12 for a hardware limit)',
                ),
                SettingsTile(
                  icon: LucideIcons.keyRound,
                  title: 'Change PIN or expiry',
                  subtitle: 'Set a new PIN for this browser',
                  chevron: true,
                  onTap: _busy ? null : _enableLocked,
                ),
                if (locked.remembered > 0)
                  SettingsTile(
                    icon: LucideIcons.eraser,
                    title: 'Forget PIN on the browser',
                    subtitle: 'The extension asks for the PIN again',
                    onTap: _forget,
                  ),
              ],
              SettingsTile(
                icon: LucideIcons.info,
                title: 'How Use while locked works',
                subtitle: 'What the browser can do, and how it is protected',
                chevron: true,
                onTap: _openInfo,
              ),
            ],
          ),
          const SettingsSectionHeader('Recent activity'),
          LockedAccessLog(entries: _log, showBrowser: false),
          const SizedBox(height: 16),
          SettingsGroup(
            children: [
              SettingsTile(icon: LucideIcons.trash2, title: 'Remove browser', destructive: true, onTap: _remove),
            ],
          ),
          const SettingsFooter('Activity lists uses while Vauleto was locked, and changes to Use while locked.'),
        ],
      ),
    );
  }
}
