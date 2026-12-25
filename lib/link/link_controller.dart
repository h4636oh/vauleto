import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/vault_provider.dart';
import 'link_data.dart';
import 'link_escrow.dart';
import 'link_pairing.dart';
import 'link_server.dart';

/// Glue between the vault (Riverpod), [LinkServer.instance], [LinkEscrow]
/// ("Use while locked") and Android's foreground service (LinkService.kt).
///
/// The foreground service runs whenever the server does. It keeps the
/// process out of Android's cached-app freezer and Doze network limits, so
/// a connected browser keeps working with the screen off; while some browser
/// has "Use while locked" it also keeps the server going after the vault
/// locks. It can only be started while Vauleto is on screen (Android 12+),
/// which is when the server starts (unlock, or switching the link on).
class LinkController {
  LinkController._();

  static ProviderSubscription<VaultState>? _lockWatch;
  static bool _wired = false;
  static const _channel = MethodChannel('com.h4636oh.vauleto/link');

  static LinkEscrow get escrow => LinkEscrow.instance;

  /// Connects the server to the escrow and the platform once.
  static void _wire() {
    if (_wired) return;
    _wired = true;
    final server = LinkServer.instance;
    server.lockedAccess = escrow;
    escrow.browsers.addListener(() {
      unawaited(server.lockedAccessChanged());
      unawaited(_syncService());
    });
    server.info.addListener(() => unawaited(_syncService()));
    server.connections.addListener(() => unawaited(_syncConnected()));
    try {
      _channel.setMethodCallHandler((call) async {
        // The notification's Stop, or Vauleto closed from Recents.
        if (call.method == 'stopRequested') await stop();
        // The notification's Disconnect: drop every browser, keep the link on.
        if (call.method == 'disconnectRequested') {
          for (final c in LinkServer.instance.connections.value) {
            LinkServer.instance.disconnect(c.sessionId);
          }
        }
        return null;
      });
    } catch (_) {
      // No platform (unit tests).
    }
  }

  /// Puts the connected browsers' names in the ongoing notification.
  static Future<void> _syncConnected() async {
    final names = [for (final c in LinkServer.instance.connections.value) c.name];
    try {
      await _channel.invokeMethod('updateService', {'connected': names});
    } catch (_) {
      // Not on Android.
    }
  }

  static bool _serviceOn = false;
  static int _serviceBrowsers = -1;

  /// Service on exactly while the server runs; its text says how many
  /// browsers can use the vault while it is locked.
  static Future<void> _syncService() async {
    final running = LinkServer.instance.isRunning;
    final n = escrow.browsers.value.keys.where(escrow.allows).length;
    try {
      if (running && (!_serviceOn || n != _serviceBrowsers)) {
        // An update from the background may be refused; the running service
        // then just keeps its old text.
        final ok = await _channel.invokeMethod<bool>('startService', {'browsers': n}) ?? false;
        _serviceOn = ok || _serviceOn;
        _serviceBrowsers = n;
      } else if (!running && _serviceOn) {
        _serviceOn = false;
        _serviceBrowsers = -1;
        await _channel.invokeMethod('stopService');
      }
    } catch (_) {
      // Not on Android.
    }
  }

  /// Starts the server over the live vault in [container]. Returns null when
  /// the vault is locked.
  static Future<LinkServerInfo?> start(ProviderContainer container) async {
    _wire();
    VaultState read() => container.read(vaultProvider);
    if (!read().isAppUnlocked) return null;
    await escrow.load(paired: {for (final b in await LinkServer.instance.store.all()) b.id});
    _lockWatch?.close();
    _lockWatch = container.listen<VaultState>(vaultProvider, (prev, next) {
      if (!next.isAppUnlocked) unawaited(onVaultLocked());
    });
    final info = await LinkServer.instance.start(VaultLinkDataSource(
      read,
      attachmentsReady: () => container.read(vaultProvider.notifier).attachmentsReady,
    ));
    await _syncService();
    return info;
  }

  /// From VaultNotifier.lockVault. Browsers connected the normal way are
  /// told the phone locked (they reconnect after the next unlock); the
  /// server only goes on for browsers with "Use while locked".
  static Future<void> onVaultLocked({bool stopBrowserAccess = false}) async {
    if (stopBrowserAccess) await escrow.disableAll();
    await LinkServer.instance.vaultLocked();
    if (!LinkServer.instance.isRunning) {
      _lockWatch?.close();
      _lockWatch = null;
    }
    await _syncService();
  }

  static Future<void> stop() async {
    _lockWatch?.close();
    _lockWatch = null;
    await LinkServer.instance.stop();
    await _syncService();
  }

  /// For after unlock: starts the link if the user left it switched on.
  static Future<void> resumeIfEnabled(ProviderContainer container) async {
    if (await SecurePairingStore.isEnabled()) await start(container);
  }

  /// Switching Browser link off stops serving (locked or not) but deletes
  /// nothing: "Use while locked" comes back when it is switched on again.
  static Future<LinkServerInfo?> setEnabled(ProviderContainer container, bool on) async {
    await SecurePairingStore.setEnabled(on);
    if (on) return start(container);
    await stop();
    return null;
  }

  /// Removing a browser also deletes its "Use while locked" copy.
  static Future<void> removeBrowser(PairedBrowser b) async {
    final server = LinkServer.instance;
    await escrow.disable(b.id, browserName: b.name, why: 'Browser removed');
    await server.store.remove(b.id);
    server.pairingsChanged();
    for (final c in server.connections.value) {
      if (c.browserId == b.id) server.disconnect(c.sessionId);
    }
  }

  /// Pairing a browser again (same key, new secret) ends its old access.
  static Future<void> pairBrowser(PairedBrowser b) async {
    final server = LinkServer.instance;
    if (escrow.browsers.value.containsKey(b.id)) {
      await escrow.disable(b.id, browserName: b.name, why: 'Paired again');
    }
    final before = {for (final x in await server.store.all()) x.id};
    await server.store.add(b);
    server.pairingsChanged();
    // Browsers dropped to make room (at most 10) lose their access too.
    final after = {for (final x in await server.store.all()) x.id};
    for (final gone in before.difference(after)) {
      await escrow.disable(gone);
    }
  }
}
