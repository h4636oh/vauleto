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

  /// Syncs all searchable vault leaf fields for the Vaulet Keyboard (encrypted natively).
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

  static Future<bool> hasKeyboardPin() async {
    try {
      final ok = await _channel.invokeMethod<bool>('hasKeyboardPin');
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }

  static Future<bool> setupKeyboardPin(String pin) async {
    try {
      final ok = await _channel.invokeMethod<bool>('setupKeyboardPin', {'pin': pin});
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }

  static Future<bool> verifyKeyboardPin(String pin) async {
    try {
      final ok = await _channel.invokeMethod<bool>('verifyKeyboardPin', {'pin': pin});
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }

  static Future<void> clearKeyboardPin() async {
    try {
      await _channel.invokeMethod('clearKeyboardPin');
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
