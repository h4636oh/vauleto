import 'dart:convert';
import 'package:flutter/services.dart';
import '../models/vault_entry.dart';

class NativeBridge {
  static const MethodChannel _channel = MethodChannel('com.keyvault.app/native');

  /// Copies text to Android clipboard with EXTRA_IS_SENSITIVE flag and 30-second auto-clear timer.
  static Future<void> copySensitiveText({
    required String label,
    required String text,
    int timeoutSeconds = 30,
  }) async {
    try {
      await _channel.invokeMethod('copySensitiveText', {
        'label': label,
        'text': text,
        'timeoutSeconds': timeoutSeconds,
      });
    } on PlatformException catch (_) {
      // Fallback to Clipboard API if native channel is unavailable (e.g. desktop/test)
      await Clipboard.setData(ClipboardData(text: text));
    }
  }

  /// Updates all pinned targets across all entries in native SharedPreferences for Quick Settings Tile.
  static Future<void> updateAllPinnedTargets(List<VaultEntry> entries) async {
    try {
      final List<Map<String, String>> allTargets = [];
      for (final entry in entries) {
        allTargets.addAll(entry.resolveAllPinnedTargets());
      }
      await _channel.invokeMethod('updatePinnedTargets', {
        'targetsJson': jsonEncode(allTargets),
      });
    } on PlatformException catch (_) {
      // Ignore on unsupported platforms
    }
  }

  /// Updates the pinned target in native SharedPreferences for the Android Quick Settings Tile service.
  static Future<void> updatePinnedTarget(VaultEntry entry) async {
    await updateAllPinnedTargets([entry]);
  }

  /// Clears the Quick Settings Tile pinned targets.
  static Future<void> clearPinnedTarget() async {
    try {
      await _channel.invokeMethod('clearPinnedTargets');
    } on PlatformException catch (_) {
      try {
        await _channel.invokeMethod('updatePinnedTargets', {
          'targetsJson': jsonEncode([]),
        });
      } on PlatformException catch (_) {}
    }
  }

  /// Gates IME / Quick Settings tile until the Flutter vault session is unlocked.
  static Future<void> setVaultSessionUnlocked(bool unlocked) async {
    try {
      await _channel.invokeMethod('setVaultSessionUnlocked', {
        'unlocked': unlocked,
      });
    } on PlatformException catch (_) {}
  }

  /// Fetches incoming shared media (photo/PDF) from native Android Send Intent if launched via Share menu.
  static Future<Map<String, dynamic>?> getInitialSharedMedia() async {
    try {
      final res = await _channel.invokeMethod('getInitialSharedMedia');
      if (res != null && res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } on PlatformException catch (_) {}
    return null;
  }

  /// Opens an external URL or email link via native Android Intent.
  static Future<void> launchUrl(String url) async {
    try {
      await _channel.invokeMethod('launchUrl', {'url': url});
    } on PlatformException catch (_) {}
  }

  /// Opens Android On-Screen Keyboard settings so user can enable Vaulet Custom Keyboard.
  static Future<void> openInputMethodSettings() async {
    try {
      await _channel.invokeMethod('openInputMethodSettings');
    } on PlatformException catch (_) {}
  }

  /// Opens a local file with an external app (PDF viewer, gallery, etc.).
  static Future<bool> openExternalFile({
    required String path,
    required String mimeType,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalFile', {
        'path': path,
        'mimeType': mimeType,
      });
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }
}
