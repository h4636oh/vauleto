import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../database/vault_database.dart';
import '../security/biometric_service.dart';
import '../security/crypto_service.dart';
import '../security/native_bridge.dart';
import '../services/app_settings.dart';
import '../services/document_pages.dart';

class VaultState {
  final List<VaultEntry> entries;
  final bool isLoading;
  final bool isAppUnlocked;
  final String searchQuery;
  final bool isCompactMode;
  final VaultSortMode sortMode;
  final bool favoritesOnly;
  final String? selectedTag;
  final String? errorMessage;

  /// False between unlock and the moment every entry's attachments have been
  /// decrypted (entries then have `attachmentsLoaded == false`); true
  /// otherwise, including while locked.
  final bool attachmentsLoaded;

  const VaultState({
    required this.entries,
    this.isLoading = false,
    this.isAppUnlocked = false,
    this.searchQuery = '',
    this.isCompactMode = false,
    this.sortMode = VaultSortMode.recent,
    this.favoritesOnly = false,
    this.selectedTag,
    this.errorMessage,
    this.attachmentsLoaded = true,
  });

  VaultState copyWith({
    List<VaultEntry>? entries,
    bool? isLoading,
    bool? isAppUnlocked,
    String? searchQuery,
    bool? isCompactMode,
    VaultSortMode? sortMode,
    bool? favoritesOnly,
    String? selectedTag,
    bool clearSelectedTag = false,
    String? errorMessage,
    bool clearError = false,
    bool? attachmentsLoaded,
  }) {
    return VaultState(
      entries: entries ?? this.entries,
      isLoading: isLoading ?? this.isLoading,
      isAppUnlocked: isAppUnlocked ?? this.isAppUnlocked,
      searchQuery: searchQuery ?? this.searchQuery,
      isCompactMode: isCompactMode ?? this.isCompactMode,
      sortMode: sortMode ?? this.sortMode,
      favoritesOnly: favoritesOnly ?? this.favoritesOnly,
      selectedTag: clearSelectedTag ? null : (selectedTag ?? this.selectedTag),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      attachmentsLoaded: attachmentsLoaded ?? this.attachmentsLoaded,
    );
  }

  Set<String> get allTags {
    final tags = <String>{};
    for (final e in entries) {
      tags.addAll(e.tags);
    }
    return tags;
  }

  List<VaultEntry> get filteredEntries {
    Iterable<VaultEntry> list = entries;

    if (favoritesOnly) {
      list = list.where((e) => e.isFavorite);
    }

    final tag = selectedTag?.trim();
    if (tag != null && tag.isNotEmpty) {
      list = list.where((e) => e.tags.any((t) => t.toLowerCase() == tag.toLowerCase()));
    }

    final q = searchQuery.toLowerCase().trim();
    if (q.isNotEmpty) {
      list = list.where((e) {
        return e.rootKey.toLowerCase().contains(q) ||
            e.tags.any((t) => t.toLowerCase().contains(q)) ||
            e.payload.toYamlString().toLowerCase().contains(q);
      });
    }

    final sorted = list.toList();
    switch (sortMode) {
      case VaultSortMode.alphabetical:
        sorted.sort((a, b) => a.rootKey.toLowerCase().compareTo(b.rootKey.toLowerCase()));
      case VaultSortMode.favoritesFirst:
        sorted.sort((a, b) {
          if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
          return b.updatedAt.compareTo(a.updatedAt);
        });
      case VaultSortMode.recent:
        sorted.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    return sorted;
  }
}

class VaultNotifier extends StateNotifier<VaultState> {
  VaultNotifier() : super(const VaultState(entries: [], isLoading: false)) {
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final compact = await AppSettings.getCompactMode();
    final sort = await AppSettings.getSortMode();
    final favOnly = await AppSettings.getFavoritesOnly();
    final tag = await AppSettings.getSelectedTag();
    state = state.copyWith(
      isCompactMode: compact,
      sortMode: sort,
      favoritesOnly: favOnly,
      selectedTag: tag,
      clearSelectedTag: tag == null,
    );
  }

  Future<void> _syncWidgetFavorites(List<VaultEntry> entries) async {
    final favorites = entries
        .where((e) => e.isFavorite)
        .take(3)
        .map((e) => {'id': e.id, 'title': e.rootKey})
        .toList();
    await NativeBridge.updateWidgetFavorites(jsonEncode(favorites));
  }

  // ---- Attachments: loaded lazily after the records (two-phase load) ----

  /// Decrypted attachments by record id, for this unlock session. Entries
  /// saved with known attachments overwrite their slot immediately, so a
  /// background load that read older rows cannot win over them.
  final Map<String, List<VaultAttachment>> _attachmentCache = {};

  /// True once the background load finished: ids missing from the cache
  /// then simply have no attachments.
  bool _attachmentCacheComplete = false;

  Future<void>? _attachmentLoad;
  Completer<void>? _attachmentsWaiter;

  /// Completes when this session's attachments are decrypted (immediately if
  /// they already are, or once the vault locks). Afterwards, re-read entries
  /// from [VaultState.entries]; an entry may still have
  /// `attachmentsLoaded == false` if decrypting them failed.
  Future<void> get attachmentsReady => _attachmentsWaiter?.future ?? Future<void>.value();

  void _releaseAttachmentWaiters() {
    final waiter = _attachmentsWaiter;
    _attachmentsWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  /// [entry] with attachments from the cache filled in, if they are known.
  VaultEntry _withCachedAttachments(VaultEntry entry) {
    if (entry.attachmentsLoaded) return entry;
    final cached = _attachmentCache[entry.id];
    if (cached != null) return entry.copyWith(attachments: cached);
    if (_attachmentCacheComplete) return entry.copyWith(attachments: const []);
    return entry;
  }

  /// Records what was just saved, so reloads do not need to decrypt it again.
  void _rememberAttachments(VaultEntry entry) {
    if (entry.attachmentsLoaded) {
      _attachmentCache[entry.id] = entry.resolvedAttachments;
    }
  }

  void _startAttachmentLoad(int session) {
    if (_attachmentLoad != null) return; // already running for this session
    _attachmentsWaiter ??= Completer<void>();
    _attachmentLoad = () async {
      try {
        final all = await VaultDatabase.getAllAttachments();
        if (session != _lockCount) return; // locked meanwhile: discard
        all.forEach((id, list) => _attachmentCache.putIfAbsent(id, () => list));
        _attachmentCacheComplete = true;
        state = state.copyWith(
          entries: state.entries.map(_withCachedAttachments).toList(),
          attachmentsLoaded: true,
        );
      } catch (e) {
        if (session == _lockCount) {
          state = state.copyWith(errorMessage: 'Failed to load attachments: $e');
        }
      } finally {
        if (session == _lockCount) {
          _attachmentLoad = null;
          _releaseAttachmentWaiters();
        }
      }
    }();
  }

  /// Phase 1 decrypts the records only and shows them; phase 2 decrypts the
  /// attachments in the background and fills them in (see [attachmentsReady]).
  Future<void> loadVault() async {
    final session = _lockCount;
    if (!_attachmentCacheComplete) _attachmentsWaiter ??= Completer<void>();
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      attachmentsLoaded: _attachmentCacheComplete,
    );
    try {
      final records = await VaultDatabase.getAllEntries(withAttachments: false);
      if (session != _lockCount) {
        state = state.copyWith(isLoading: false);
        return;
      }
      final list = records.map(_withCachedAttachments).toList();
      state = state.copyWith(
        entries: list,
        isLoading: false,
        attachmentsLoaded: _attachmentCacheComplete,
      );
      if (!_attachmentCacheComplete) _startAttachmentLoad(session);

      // None of these need attachments.
      await NativeBridge.updateAllPinnedTargets(list);
      await NativeBridge.syncKeyboardCredentials(list);
      await NativeBridge.syncReminders(list);
      await _syncWidgetFavorites(list);
    } catch (e) {
      if (session == _lockCount && _attachmentLoad == null) {
        _releaseAttachmentWaiters();
      }
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load vault records: $e',
      );
    }
  }

  Future<bool> authenticateAndUnlockApp() async {
    if (state.isAppUnlocked) return true;

    final success = await BiometricService.authenticate(
      reason: 'Authenticate biometrics or PIN to unlock Vauleto',
    );
    if (success) {
      // Decrypt behind the lock screen, then reveal the finished list in one
      // transition instead of fading to a spinner.
      final session = _lockCount;
      await NativeBridge.setVaultSessionUnlocked(true);
      await loadVault();
      if (session != _lockCount) {
        state = state.copyWith(entries: const []); // locked again meanwhile
        return false;
      }
      state = state.copyWith(isAppUnlocked: true);
    }
    return success;
  }

  /// Bumped on every lock, so an unlock still loading can tell it was undone.
  int _lockCount = 0;

  Future<void> lockVault() async {
    _lockCount++;
    _attachmentCache.clear();
    _attachmentCacheComplete = false;
    _attachmentLoad = null;
    _releaseAttachmentWaiters();
    DocumentPages.clear();
    CryptoService.wipeInMemoryKey();
    await NativeBridge.setVaultSessionUnlocked(false);
    state = state.copyWith(
      isAppUnlocked: false,
      entries: const [],
      searchQuery: '',
      clearError: true,
      attachmentsLoaded: true,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  Future<void> toggleCompactMode() async {
    final next = !state.isCompactMode;
    state = state.copyWith(isCompactMode: next);
    await AppSettings.setCompactMode(next);
  }

  Future<void> setSortMode(VaultSortMode mode) async {
    state = state.copyWith(sortMode: mode);
    await AppSettings.setSortMode(mode);
  }

  Future<void> setFavoritesOnly(bool value) async {
    state = state.copyWith(favoritesOnly: value);
    await AppSettings.setFavoritesOnly(value);
  }

  Future<void> setSelectedTag(String? tag) async {
    if (tag == null || tag.isEmpty) {
      state = state.copyWith(clearSelectedTag: true);
      await AppSettings.setSelectedTag(null);
    } else {
      state = state.copyWith(selectedTag: tag);
      await AppSettings.setSelectedTag(tag);
    }
  }

  /// Swaps in [updated] for the entry with its id, keeping attachments known.
  List<VaultEntry> _replaceEntry(VaultEntry updated) {
    final next = _withCachedAttachments(updated);
    return state.entries.map((e) => e.id == updated.id ? next : e).toList();
  }

  Future<void> addEntry(VaultEntry entry) async {
    _rememberAttachments(entry);
    await VaultDatabase.insertEntry(entry);
    await loadVault();
  }

  Future<void> updateEntry(VaultEntry entry) async {
    _rememberAttachments(entry);
    await VaultDatabase.updateEntry(entry);
    await loadVault();
  }

  Future<void> toggleFavorite(VaultEntry entry) async {
    final updated = entry.copyWith(
      isFavorite: !entry.isFavorite,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _rememberAttachments(updated);
    await VaultDatabase.updateEntry(updated);
    final updatedEntries = _replaceEntry(updated);
    state = state.copyWith(entries: updatedEntries);
    await _syncWidgetFavorites(updatedEntries);
  }

  /// Soft-delete for undo: removes from DB but returns the entry so UI can restore.
  Future<VaultEntry?> deleteEntry(String id) async {
    VaultEntry? removed;
    for (final e in state.entries) {
      if (e.id == id) {
        removed = e;
        break;
      }
    }
    // Undo re-inserts the removed entry, so it must carry its attachments.
    if (removed != null && !removed.attachmentsLoaded) {
      final cached = _attachmentCache[id];
      removed = removed.copyWith(
        attachments: cached ?? await VaultDatabase.getAttachments(id),
      );
    }
    await VaultDatabase.deleteEntry(id);
    _attachmentCache.remove(id);
    await loadVault();
    return removed;
  }

  Future<void> undoDelete(VaultEntry entry) async {
    _rememberAttachments(entry);
    await VaultDatabase.insertEntry(entry);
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
    _rememberAttachments(updatedEntry);
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = _replaceEntry(updatedEntry);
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
    _rememberAttachments(updatedEntry);
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = _replaceEntry(updatedEntry);
    state = state.copyWith(entries: updatedEntries);

    await NativeBridge.updateAllPinnedTargets(updatedEntries);
  }

  Future<void> unpinQuickTile(String entryId) async {
    final entry = state.entries.firstWhere((e) => e.id == entryId);
    final updatedEntry = entry.copyWith(clearPinnedTarget: true);
    _rememberAttachments(updatedEntry);
    await VaultDatabase.updateEntry(updatedEntry);

    final updatedEntries = _replaceEntry(updatedEntry);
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
