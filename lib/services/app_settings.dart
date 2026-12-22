import 'package:shared_preferences/shared_preferences.dart';
import '../models/vault_entry.dart';

/// Non-secret UI preferences (lock delay, list density, sort).
class AppSettings {
  static const _keyLockTimeoutSeconds = 'lock_timeout_seconds';
  static const _keyCompactMode = 'compact_mode';
  static const _keySortMode = 'sort_mode';
  static const _keyFavoritesOnly = 'filter_favorites_only';
  static const _keySelectedTag = 'filter_selected_tag';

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
