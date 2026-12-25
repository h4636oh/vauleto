import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../database/vault_database.dart';
import '../link/link_controller.dart';
import '../security/biometric_service.dart';
import '../security/crypto_service.dart';
import '../security/native_bridge.dart';
import '../services/app_settings.dart';
import '../services/document_pages.dart';
import '../services/person_prefs.dart';

class VaultState {
  final List<VaultEntry> entries;
  final bool isLoading;
  final bool isAppUnlocked;
  final String searchQuery;
  final bool isCompactMode;
  final VaultSortMode sortMode;
  final bool favoritesOnly;
  final String? selectedTag;

  /// Person filter as chosen: null for everyone, [unassignedPerson] for
  /// documents without a person, else a name. Applied through
  /// [effectivePerson], which ignores a choice that no longer matches.
  final String? selectedPerson;

  /// [selectedPerson] value meaning "documents not assigned to anyone".
  static const unassignedPerson = '';

  final String? errorMessage;

  /// False between unlock and the moment every entry's attachments have been
  /// decrypted (entries then have `attachmentsLoaded == false`); true
  /// otherwise, including while locked.
  final bool attachmentsLoaded;

  /// Ids of stored documents that could not be decrypted or read at the last
  /// load. Never deleted automatically; see [VaultNotifier.deleteUnreadable].
  final List<String> unreadableIds;

  const VaultState({
    required this.entries,
    this.isLoading = false,
    this.isAppUnlocked = false,
    this.searchQuery = '',
    this.isCompactMode = false,
    this.sortMode = VaultSortMode.recent,
    this.favoritesOnly = false,
    this.selectedTag,
    this.selectedPerson,
    this.errorMessage,
    this.attachmentsLoaded = true,
    this.unreadableIds = const [],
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
    String? selectedPerson,
    bool clearSelectedPerson = false,
    String? errorMessage,
    bool clearError = false,
    bool? attachmentsLoaded,
    List<String>? unreadableIds,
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
      selectedPerson:
          clearSelectedPerson ? null : (selectedPerson ?? this.selectedPerson),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      attachmentsLoaded: attachmentsLoaded ?? this.attachmentsLoaded,
      unreadableIds: unreadableIds ?? this.unreadableIds,
    );
  }

  Set<String> get allTags {
    final tags = <String>{};
    for (final e in entries) {
      tags.addAll(e.tags);
    }
    return tags;
  }

  /// Distinct people across [entries], sorted case-insensitively. Names
  /// differing only in case count once (the newest entry's spelling wins,
  /// as entries are kept newest first).
  List<String> get knownPeople => peopleIn(entries);

  static List<String> peopleIn(Iterable<VaultEntry> entries) {
    final byKey = <String, String>{};
    for (final e in entries) {
      final p = e.person;
      if (p != null) byKey.putIfAbsent(p.toLowerCase(), () => p);
    }
    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// True when at least one document is assigned to someone; the person
  /// filter only exists then.
  bool get hasPeople => entries.any((e) => e.person != null);

  /// The person filter actually in force: [selectedPerson] if it still
  /// matches something, otherwise null (everyone).
  String? get effectivePerson {
    final sel = selectedPerson;
    if (sel == null || !hasPeople) return null;
    if (sel == unassignedPerson) {
      return entries.any((e) => e.person == null) ? unassignedPerson : null;
    }
    final key = sel.toLowerCase();
    for (final p in knownPeople) {
      if (p.toLowerCase() == key) return p;
    }
    return null;
  }

  /// Whether [e] passes the person filter alone.
  bool matchesPerson(VaultEntry e) => _personTest(effectivePerson)(e);

  static bool Function(VaultEntry) _personTest(String? person) {
    if (person == null) return (_) => true;
    if (person == unassignedPerson) return (e) => e.person == null;
    return (e) => e.belongsTo(person);
  }

  List<VaultEntry> get filteredEntries {
    Iterable<VaultEntry> list = entries;

    final person = effectivePerson;
    if (person != null) list = list.where(_personTest(person));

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
            (e.person?.toLowerCase().contains(q) ?? false) ||
            e.payload.toYamlString().toLowerCase().contains(q);
      });
    }

    return sortEntries(list, sortMode);
  }

  /// [entries] as a new list in [mode]'s order.
  static List<VaultEntry> sortEntries(Iterable<VaultEntry> entries, VaultSortMode mode) {
    final sorted = entries.toList();
    int recent(VaultEntry a, VaultEntry b) => b.updatedAt.compareTo(a.updatedAt);
    switch (mode) {
      case VaultSortMode.alphabetical:
        sorted.sort((a, b) => a.rootKey.toLowerCase().compareTo(b.rootKey.toLowerCase()));
      case VaultSortMode.favoritesFirst:
        sorted.sort((a, b) {
          if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
          return recent(a, b);
        });
      case VaultSortMode.recent:
        sorted.sort(recent);
      case VaultSortMode.expiringSoon:
        // Ascending expiry puts already expired documents first, then the
        // soonest to expire; documents without expiry go last.
        sorted.sort((a, b) {
          final ea = a.expiresAt, eb = b.expiresAt;
          if (ea != null && eb != null && ea != eb) return ea.compareTo(eb);
          if ((ea == null) != (eb == null)) return ea == null ? 1 : -1;
          return recent(a, b);
        });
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
    final person = await PersonPrefs.getSelectedPerson();
    state = state.copyWith(
      isCompactMode: compact,
      sortMode: sort,
      favoritesOnly: favOnly,
      selectedTag: tag,
      clearSelectedTag: tag == null,
      selectedPerson: person,
      clearSelectedPerson: person == null,
    );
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
      final read = await VaultDatabase.readAllEntries(withAttachments: false);
      if (session != _lockCount) {
        state = state.copyWith(isLoading: false);
        return;
      }
      final list = read.entries.map(_withCachedAttachments).toList();
      state = state.copyWith(
        entries: list,
        isLoading: false,
        attachmentsLoaded: _attachmentCacheComplete,
        unreadableIds: List.unmodifiable(read.unreadableIds),
      );
      if (!_attachmentCacheComplete) _startAttachmentLoad(session);

      // Doesn't need attachments.
      await NativeBridge.syncReminders(list);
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

  /// [stopBrowserAccess]: also delete every browser's "Use while locked"
  /// copy. Without it, the link stops unless a browser has that feature on
  /// (then it goes on serving that browser with its PIN; LinkController).
  Future<void> lockVault({bool stopBrowserAccess = false}) async {
    unawaited(LinkController.onVaultLocked(stopBrowserAccess: stopBrowserAccess));
    _lockCount++;
    _attachmentCache.clear();
    _attachmentCacheComplete = false;
    _attachmentLoad = null;
    _releaseAttachmentWaiters();
    DocumentPages.clear();
    CryptoService.wipeInMemoryKey();
    state = state.copyWith(
      isAppUnlocked: false,
      entries: const [],
      searchQuery: '',
      clearError: true,
      attachmentsLoaded: true,
      unreadableIds: const [],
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

  /// Filters the list to [person]: null for everyone,
  /// [VaultState.unassignedPerson] for documents without a person.
  Future<void> setSelectedPerson(String? person) async {
    final value = person == VaultState.unassignedPerson
        ? person
        : VaultEntry.normalizePerson(person);
    state = value == null
        ? state.copyWith(clearSelectedPerson: true)
        : state.copyWith(selectedPerson: value);
    await PersonPrefs.setSelectedPerson(value);
  }

  /// Reassigns every document of [from] (case-insensitive) to [to], or
  /// unassigns them when [to] is null/blank, in ONE database transaction.
  /// Renaming onto an existing person merges the two. Documents keep their
  /// `updatedAt`, so the list order does not jump. Returns how many changed.
  Future<int> renamePerson(String from, String? to) async {
    final target = VaultEntry.normalizePerson(to);
    VaultEntry reassign(VaultEntry e) =>
        target == null ? e.copyWith(clearPerson: true) : e.copyWith(person: target);

    final affected = state.entries.where((e) => e.belongsTo(from)).toList();
    if (affected.isEmpty) return 0;
    final session = _lockCount;
    await VaultDatabase.updateRecords(affected.map(reassign).toList());
    if (session != _lockCount) return affected.length;

    // Apply to the current entries (attachments may have arrived meanwhile).
    final ids = {for (final e in affected) e.id};
    final followSelection = state.selectedPerson != null &&
        state.selectedPerson != VaultState.unassignedPerson &&
        state.selectedPerson!.toLowerCase() == from.trim().toLowerCase();
    state = state.copyWith(
      entries: [for (final e in state.entries) ids.contains(e.id) ? reassign(e) : e],
    );
    // Follow a rename; after a removal show everyone again.
    if (followSelection) await setSelectedPerson(target);
    return affected.length;
  }

  /// Unassigns every document of [name]; nothing is deleted.
  Future<int> removePerson(String name) => renamePerson(name, null);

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

  /// Permanently deletes the documents listed in [VaultState.unreadableIds]
  /// (and their attachments), then clears the list. Only on user request.
  Future<void> deleteUnreadable() async {
    final ids = state.unreadableIds;
    if (ids.isEmpty) return;
    await VaultDatabase.deleteEntries(ids);
    for (final id in ids) {
      _attachmentCache.remove(id);
    }
    final gone = ids.toSet();
    state = state.copyWith(
      unreadableIds: state.unreadableIds.where((id) => !gone.contains(id)).toList(),
    );
  }

  /// Restores [entries] (e.g. from a backup) in ONE database transaction:
  /// all are written or, if anything fails, none. Same id replaces the
  /// stored entry including its attachments. Reloads once afterwards.
  /// Returns how many entries were written.
  Future<int> importEntries(
    List<VaultEntry> entries, {
    void Function(int done, int total)? onProgress,
  }) async =>
      (await importEntriesDetailed(entries, onProgress: onProgress)).total;

  /// [importEntries], also telling how many were new and how many replaced.
  Future<VaultUpsertResult> importEntriesDetailed(
    List<VaultEntry> entries, {
    void Function(int done, int total)? onProgress,
  }) async {
    final session = _lockCount;
    final result = await VaultDatabase.upsertEntries(entries, onProgress: onProgress);
    if (session == _lockCount) {
      // Committed: these are now the stored attachments, so a reload (or a
      // background load that read older rows) need not decrypt them again.
      for (final e in entries) {
        _rememberAttachments(e);
      }
      await loadVault();
    }
    return result;
  }
}

final vaultProvider = StateNotifierProvider<VaultNotifier, VaultState>((ref) {
  return VaultNotifier();
});

/// People already used in the vault (see [VaultState.knownPeople]), for
/// pickers such as the editor's.
final knownPeopleProvider = Provider<List<String>>((ref) {
  return ref.watch(vaultProvider).knownPeople;
});
