import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/vault_provider.dart';
import 'link_data.dart';
import 'link_pairing.dart';
import 'link_server.dart';

/// Glue between the vault (Riverpod) and [LinkServer.instance].
class LinkController {
  LinkController._();

  static ProviderSubscription<VaultState>? _lockWatch;

  /// Starts the server over the live vault in [container]. Returns null when
  /// the vault is locked. The server also stops by itself on lock.
  static Future<LinkServerInfo?> start(ProviderContainer container) async {
    VaultState read() => container.read(vaultProvider);
    if (!read().isAppUnlocked) return null;
    _lockWatch?.close();
    _lockWatch = container.listen<VaultState>(vaultProvider, (prev, next) {
      if (!next.isAppUnlocked) stop();
    });
    return LinkServer.instance.start(VaultLinkDataSource(
      read,
      attachmentsReady: () => container.read(vaultProvider.notifier).attachmentsReady,
    ));
  }

  static Future<void> stop() async {
    _lockWatch?.close();
    _lockWatch = null;
    await LinkServer.instance.stop();
  }

  /// For after unlock: starts the link if the user left it switched on.
  static Future<void> resumeIfEnabled(ProviderContainer container) async {
    if (await SecurePairingStore.isEnabled()) await start(container);
  }

  static Future<LinkServerInfo?> setEnabled(ProviderContainer container, bool on) async {
    await SecurePairingStore.setEnabled(on);
    if (on) return start(container);
    await stop();
    return null;
  }
}
