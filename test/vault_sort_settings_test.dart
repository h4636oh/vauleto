import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/services/app_settings.dart';

VaultEntry e(String id, {int? expiresAt, int updatedAt = 0}) => VaultEntry(
      id: id,
      rootKey: id,
      payload: const ScalarNode(''),
      expiresAt: expiresAt,
      createdAt: 0,
      updatedAt: updatedAt,
    );

void main() {
  test('expiringSoon: expired first, then soonest, then no expiry by updatedAt desc', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    const day = 86400000;
    final entries = [
      e('none-old', updatedAt: 1),
      e('in-30d', expiresAt: now + 30 * day),
      e('expired-1d', expiresAt: now - day),
      e('none-new', updatedAt: 9),
      e('in-2d', expiresAt: now + 2 * day),
      e('expired-1y', expiresAt: now - 365 * day),
      e('in-2d-newer', expiresAt: now + 2 * day, updatedAt: 5),
    ];
    final sorted = VaultState.sortEntries(entries, VaultSortMode.expiringSoon);
    expect(sorted.map((x) => x.id), [
      'expired-1y',
      'expired-1d',
      'in-2d-newer',
      'in-2d',
      'in-30d',
      'none-new',
      'none-old',
    ]);

    // Same through filteredEntries.
    final state = VaultState(entries: entries, sortMode: VaultSortMode.expiringSoon);
    expect(state.filteredEntries.map((x) => x.id), sorted.map((x) => x.id));
  });

  test('existing sort modes keep their persisted indices', () {
    expect(VaultSortMode.values.map((m) => m.name),
        ['recent', 'alphabetical', 'favoritesFirst', 'expiringSoon']);
  });

  test('sort mode round trip includes expiringSoon', () async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.setSortMode(VaultSortMode.expiringSoon);
    expect(await AppSettings.getSortMode(), VaultSortMode.expiringSoon);
  });

  test('last backup date round trip', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await AppSettings.getLastBackupAt(), isNull);
    final at = DateTime(2026, 12, 1, 10, 30);
    await AppSettings.setLastBackupAt(at);
    expect(await AppSettings.getLastBackupAt(), at);
  });
}
