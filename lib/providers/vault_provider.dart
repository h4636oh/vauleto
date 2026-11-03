import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../database/vault_database.dart';
import '../security/biometric_service.dart';
import '../security/crypto_service.dart';
import '../security/native_bridge.dart';

class VaultState {
  final List<VaultEntry> entries;
  final bool isLoading;
  final bool isAppUnlocked;
  final bool isRevealed;
  final String searchQuery;
  final bool isCompactMode;
  final String? errorMessage;

  const VaultState({
    required this.entries,
    this.isLoading = false,
    this.isAppUnlocked = false,
    this.isRevealed = false,
    this.searchQuery = '',
    this.isCompactMode = false,
    this.errorMessage,
  });

  VaultState copyWith({
    List<VaultEntry>? entries,
    bool? isLoading,
    bool? isAppUnlocked,
    bool? isRevealed,
    String? searchQuery,
    bool? isCompactMode,
    String? errorMessage,
    bool clearError = false,
  }) {
    return VaultState(
      entries: entries ?? this.entries,
      isLoading: isLoading ?? this.isLoading,
      isAppUnlocked: isAppUnlocked ?? this.isAppUnlocked,
      isRevealed: isRevealed ?? this.isRevealed,
      searchQuery: searchQuery ?? this.searchQuery,
      isCompactMode: isCompactMode ?? this.isCompactMode,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  List<VaultEntry> get filteredEntries {
    if (searchQuery.trim().isEmpty) return entries;
    final q = searchQuery.toLowerCase().trim();
    return entries.where((e) {
      return e.rootKey.toLowerCase().contains(q) ||
          e.payload.toYamlString().toLowerCase().contains(q);
    }).toList();
  }
}

class VaultNotifier extends StateNotifier<VaultState> {
  VaultNotifier() : super(const VaultState(entries: [], isLoading: false));

  Future<void> loadVault() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final list = await VaultDatabase.getAllEntries();
      state = state.copyWith(entries: list, isLoading: false);
      await NativeBridge.updateAllPinnedTargets(list);
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load vault records: $e',
      );
    }
  }

  Future<bool> authenticateAndUnlockApp() async {
    if (state.isAppUnlocked) return true;

    final success = await BiometricService.authenticate(
      reason: 'Authenticate biometrics or PIN to unlock Vaulet',
    );
    if (success) {
      state = state.copyWith(isAppUnlocked: true);
      await NativeBridge.setVaultSessionUnlocked(true);
      await loadVault();
    }
    return success;
  }

  Future<bool> authenticateAndToggleReveal() async {
    if (state.isRevealed) {
      state = state.copyWith(isRevealed: false);
      return true;
    }

    final success = await BiometricService.authenticate(
      reason: 'Authenticate to reveal obscured Vaulet secrets',
    );
    if (success) {
      state = state.copyWith(isRevealed: true);
    }
    return success;
  }

  Future<void> lockVault() async {
    CryptoService.wipeInMemoryKey();
    await NativeBridge.setVaultSessionUnlocked(false);
    state = state.copyWith(
      isAppUnlocked: false,
      isRevealed: false,
      entries: const [],
      searchQuery: '',
      clearError: true,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void toggleCompactMode() {
    state = state.copyWith(isCompactMode: !state.isCompactMode);
  }

  Future<void> addEntry(VaultEntry entry) async {
    await VaultDatabase.insertEntry(entry);
    await loadVault();
  }

  Future<void> updateEntry(VaultEntry entry) async {
    await VaultDatabase.updateEntry(entry);
    await loadVault();
  }

  Future<void> deleteEntry(String id) async {
    await VaultDatabase.deleteEntry(id);
    // Reload remaining entries and re-sync pins (never blanket-clear all pins).
    await loadVault();
  }

  Future<void> pinToQuickTile(VaultEntry entry, PinnedTarget target) async {
    final List<PinnedTarget> currentTargets = List.from(entry.pinnedTargets);
    final exists = currentTargets.any((t) =>
        t.path.join('/') == target.path.join('/') && t.listIndex == target.listIndex);
    if (!exists) {
      currentTargets.add(target);
    }

    final updatedEntry = entry.copyWith(pinnedTileTargets: currentTargets);
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = state.entries.map((e) => e.id == entry.id ? updatedEntry : e).toList();
    state = state.copyWith(entries: updatedEntries);

    await NativeBridge.updateAllPinnedTargets(updatedEntries);
  }

  Future<void> unpinTarget(VaultEntry entry, PinnedTarget target) async {
    final List<PinnedTarget> currentTargets = List.from(entry.pinnedTargets);
    currentTargets.removeWhere((t) =>
        t.path.join('/') == target.path.join('/') && t.listIndex == target.listIndex);

    final updatedEntry = entry.copyWith(
      pinnedTileTargets: currentTargets,
      clearPinnedTarget: currentTargets.isEmpty,
    );
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = state.entries.map((e) => e.id == entry.id ? updatedEntry : e).toList();
    state = state.copyWith(entries: updatedEntries);

    await NativeBridge.updateAllPinnedTargets(updatedEntries);
  }

  Future<void> unpinQuickTile(String entryId) async {
    final entry = state.entries.firstWhere((e) => e.id == entryId);
    final updatedEntry = entry.copyWith(clearPinnedTarget: true);
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = state.entries.map((e) => e.id == entryId ? updatedEntry : e).toList();
    state = state.copyWith(entries: updatedEntries);

    await NativeBridge.updateAllPinnedTargets(updatedEntries);
  }

  /// Toggles pin state: if target is already pinned, unpins it; otherwise pins it.
  Future<bool> togglePinQuickTile(VaultEntry entry, PinnedTarget target) async {
    final isAlreadyPinned = entry.pinnedTargets.any((t) =>
        t.path.join('/') == target.path.join('/') && t.listIndex == target.listIndex);

    if (isAlreadyPinned) {
      await unpinTarget(entry, target);
      return false;
    } else {
      await pinToQuickTile(entry, target);
      return true;
    }
  }
}

final vaultProvider = StateNotifierProvider<VaultNotifier, VaultState>((ref) {
  return VaultNotifier();
});
