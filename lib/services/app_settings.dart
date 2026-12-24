import 'dart:ui' show PlatformDispatcher;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/vault_entry.dart';

/// Non-secret UI preferences (lock delay, list density, sort).
class AppSettings {
  static const _keyLockTimeoutSeconds = 'lock_timeout_seconds';
  static const _keyCompactMode = 'compact_mode';
  static const _keySortMode = 'sort_mode';
  static const _keyFavoritesOnly = 'filter_favorites_only';
  static const _keySelectedTag = 'filter_selected_tag';
  static const _keyScanScripts = 'scan_scripts';
  static const _keyThemeId = 'theme_id';
  static const _keyThemeMode = 'theme_mode';
  static const _keyLastBackupAt = 'last_backup_at_ms';

  /// When an encrypted backup was last handed to the user (shared/saved),
  /// or null if never.
  static Future<DateTime?> getLastBackupAt() async {
    final ms = (await SharedPreferences.getInstance()).getInt(_keyLastBackupAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> setLastBackupAt(DateTime at) async =>
      (await SharedPreferences.getInstance()).setInt(_keyLastBackupAt, at.millisecondsSinceEpoch);

  // ---- Automatic backups (see services/auto_backup.dart) ----

  static const _keyAutoFolderUri = 'auto_backup_folder_uri';
  static const _keyAutoFolderName = 'auto_backup_folder_name';
  static const _keyAutoFrequency = 'auto_backup_frequency';
  static const _keyAutoPassword = 'auto_backup_password_enc';
  static const _keyAutoKeep = 'auto_backup_keep';
  static const _keyAutoLastAt = 'auto_backup_last_at_ms';
  static const _keyAutoError = 'auto_backup_error';
  static const _keyAutoErrorAt = 'auto_backup_error_at_ms';

  static Future<void> _setOrRemove(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  /// Storage Access Framework tree URI of the automatic backup folder.
  static Future<String?> getAutoBackupFolderUri() async =>
      (await SharedPreferences.getInstance()).getString(_keyAutoFolderUri);

  static Future<String?> getAutoBackupFolderName() async =>
      (await SharedPreferences.getInstance()).getString(_keyAutoFolderName);

  static Future<void> setAutoBackupFolder(String? uri, String? name) async {
    await _setOrRemove(_keyAutoFolderUri, uri);
    await _setOrRemove(_keyAutoFolderName, uri == null ? null : name);
  }

  /// 'daily', 'weekly' (default) or 'monthly'.
  static Future<String> getAutoBackupFrequency() async =>
      (await SharedPreferences.getInstance()).getString(_keyAutoFrequency) ?? 'weekly';

  static Future<void> setAutoBackupFrequency(String value) async =>
      (await SharedPreferences.getInstance()).setString(_keyAutoFrequency, value);

  /// The automatic backup password, encrypted with the vault's database key
  /// (CryptoService.encryptString), so it is only readable while unlocked.
  static Future<String?> getAutoBackupPasswordEncrypted() async =>
      (await SharedPreferences.getInstance()).getString(_keyAutoPassword);

  static Future<void> setAutoBackupPasswordEncrypted(String? value) =>
      _setOrRemove(_keyAutoPassword, value);

  /// How many automatic backup files to keep in the folder (default 5).
  static Future<int> getAutoBackupKeep() async =>
      (await SharedPreferences.getInstance()).getInt(_keyAutoKeep) ?? 5;

  static Future<void> setAutoBackupKeep(int value) async =>
      (await SharedPreferences.getInstance()).setInt(_keyAutoKeep, value);

  static Future<DateTime?> getLastAutoBackupAt() async {
    final ms = (await SharedPreferences.getInstance()).getInt(_keyAutoLastAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> setLastAutoBackupAt(DateTime? at) async {
    final prefs = await SharedPreferences.getInstance();
    if (at == null) {
      await prefs.remove(_keyAutoLastAt);
    } else {
      await prefs.setInt(_keyAutoLastAt, at.millisecondsSinceEpoch);
    }
  }

  /// Why the last automatic backup failed, and when; null after a success.
  static Future<(String, DateTime)?> getAutoBackupError() async {
    final prefs = await SharedPreferences.getInstance();
    final msg = prefs.getString(_keyAutoError);
    if (msg == null) return null;
    return (msg, DateTime.fromMillisecondsSinceEpoch(prefs.getInt(_keyAutoErrorAt) ?? 0));
  }

  static Future<void> setAutoBackupError(String? message, {DateTime? at}) async {
    final prefs = await SharedPreferences.getInstance();
    if (message == null) {
      await prefs.remove(_keyAutoError);
      await prefs.remove(_keyAutoErrorAt);
    } else {
      await prefs.setString(_keyAutoError, message);
      await prefs.setInt(_keyAutoErrorAt, (at ?? DateTime.now()).millisecondsSinceEpoch);
    }
  }

  /// 'dynamic' (wallpaper colours, default), 'vauleto', or a palette id.
  static Future<String> getThemeId() async =>
      (await SharedPreferences.getInstance()).getString(_keyThemeId) ?? 'dynamic';

  static Future<void> setThemeId(String id) async =>
      (await SharedPreferences.getInstance()).setString(_keyThemeId, id);

  /// 'system', 'light' or 'dark'.
  static Future<String> getThemeMode() async =>
      (await SharedPreferences.getInstance()).getString(_keyThemeMode) ?? 'system';

  static Future<void> setThemeMode(String mode) async =>
      (await SharedPreferences.getInstance()).setString(_keyThemeMode, mode);

  /// Writing systems read when scanning, besides Latin (always on):
  /// devanagari, chinese, japanese, korean. Defaults follow the phone's
  /// languages; Devanagari is on for India.
  static Future<Set<String>> getScanScripts() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_keyScanScripts);
    if (saved != null) return saved.toSet();
    final out = <String>{};
    for (final l in PlatformDispatcher.instance.locales) {
      final lang = l.languageCode;
      if (const {'hi', 'mr', 'ne', 'sa', 'kok', 'mai', 'bho'}.contains(lang) || l.countryCode == 'IN') {
        out.add('devanagari');
      }
      if (lang == 'zh') out.add('chinese');
      if (lang == 'ja') out.add('japanese');
      if (lang == 'ko') out.add('korean');
    }
    return out;
  }

  static Future<void> setScanScripts(Set<String> scripts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyScanScripts, scripts.toList());
  }

  /// 0 = lock immediately on background (default).
  static Future<int> getLockTimeoutSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyLockTimeoutSeconds) ?? 0;
  }

  static Future<void> setLockTimeoutSeconds(int seconds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLockTimeoutSeconds, seconds);
  }

  static Future<bool> getCompactMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyCompactMode) ?? false;
  }

  static Future<void> setCompactMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyCompactMode, value);
  }

  static Future<VaultSortMode> getSortMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keySortMode);
    return VaultSortMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => VaultSortMode.recent,
    );
  }

  static Future<void> setSortMode(VaultSortMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySortMode, mode.name);
  }

  static Future<bool> getFavoritesOnly() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyFavoritesOnly) ?? false;
  }

  static Future<void> setFavoritesOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyFavoritesOnly, value);
  }

  static Future<String?> getSelectedTag() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySelectedTag);
  }

  static Future<void> setSelectedTag(String? tag) async {
    final prefs = await SharedPreferences.getInstance();
    if (tag == null || tag.isEmpty) {
      await prefs.remove(_keySelectedTag);
    } else {
      await prefs.setString(_keySelectedTag, tag);
    }
  }
}
