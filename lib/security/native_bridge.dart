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
    } on PlatformException catch (_) {}
  }

  /// Syncs document fields to the native encrypted store used by autofill (Gboard chips).
  static Future<void> syncKeyboardCredentials(List<VaultEntry> entries) async {
    try {
      final List<Map<String, String>> fields = [];
      for (final entry in entries) {
        fields.addAll(entry.resolveAllSearchableFields());
      }
      await _channel.invokeMethod('syncKeyboardCredentials', {
        'credentialsJson': jsonEncode(fields),
      });
    } on PlatformException catch (_) {}
  }

  /// Gates Quick Settings tile until the Flutter vault session is unlocked.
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

  /// One-shot launcher shortcut / widget action (`new` | `scan` | `search` | `open`).
  static Future<Map<String, dynamic>?> getLaunchAction() async {
    try {
      final res = await _channel.invokeMethod('getLaunchAction');
      if (res != null && res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } on PlatformException catch (_) {}
    return null;
  }

  /// Syncs favorite titles for the home-screen widget.
  static Future<void> updateWidgetFavorites(String favoritesJson) async {
    try {
      await _channel.invokeMethod('updateWidgetFavorites', {
        'favoritesJson': favoritesJson,
      });
    } on PlatformException catch (_) {}
  }

  /// Opens an external URL or email link via native Android Intent.
  static Future<void> launchUrl(String url) async {
    try {
      await _channel.invokeMethod('launchUrl', {'url': url});
    } on PlatformException catch (_) {}
  }

  /// Whether any autofill service is enabled (Vaulet is the only one we can pick for).
  static Future<bool> isAutofillEnabled() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isAutofillEnabled');
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }

  /// Opens the system autofill-service picker so Vaulet fields show up in Gboard.
  static Future<bool> openAutofillSettings() async {
    try {
      final ok = await _channel.invokeMethod<bool>('openAutofillSettings');
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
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
