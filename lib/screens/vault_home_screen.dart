import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/document_scanner_service.dart';
import '../services/share_service.dart';
import '../widgets/entry_icon.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/node_tree_view.dart';
import '../widgets/ocr_text_selector_dialog.dart';
import '../widgets/vaulet_app_icon.dart';
import '../widgets/lucide_filled_icon.dart';
import '../widgets/motion.dart';
import 'credential_detail_screen.dart';
import 'entry_editor_screen.dart';
import 'onboarding_guide_screen.dart';
import 'settings_screen.dart';

class VaultHomeScreen extends ConsumerStatefulWidget {
  const VaultHomeScreen({super.key});

  @override
  ConsumerState<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends ConsumerState<VaultHomeScreen>
    with WidgetsBindingObserver {
  int _currentTab = 0;
  int _listAnimEpoch = 0;
  int _newEntryEpoch = 0;
  bool _newEntryStartScan = false;
  bool _newEntryFromClipboard = false;
  final Set<String> _expandedEntryIds = {};
  late final PageController _pageController;
  bool _unlockInFlight = false;
  bool _autoUnlockAttempted = false;
  bool _searchOpen = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  bool get _allExpanded {
    final entries = ref.read(vaultProvider).filteredEntries;
    if (entries.isEmpty) return false;
    return entries.every((e) => _expandedEntryIds.contains(e.id));
  }

  void _toggleExpandAll() {
    final entries = ref.read(vaultProvider).filteredEntries;
    VauletMotion.selectionHaptic();
    setState(() {
      if (_allExpanded) {
        _expandedEntryIds.clear();
      } else {
        _expandedEntryIds
          ..clear()
          ..addAll(entries.map((e) => e.id));
      }
    });
  }

  void _toggleEntryExpanded(String id) {
    VauletMotion.selectionHaptic();
    setState(() {
      if (_expandedEntryIds.contains(id)) {
        _expandedEntryIds.remove(id);
      } else {
        _expandedEntryIds.add(id);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _promptUnlock();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    VauletMotion.selectionHaptic();
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    VauletMotion.selectionHaptic();
    // Unfocus first so EditableText caret callbacks don't run on a detached RO.
    _searchFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    _searchController.clear();
    ref.read(vaultProvider.notifier).setSearchQuery('');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _searchOpen = false);
    });
  }

  void _dismissKeyboardThen(VoidCallback action) {
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      action();
    });
  }

  String _sortLabel(VaultSortMode mode) {
    switch (mode) {
      case VaultSortMode.recent:
        return 'Recently updated';
      case VaultSortMode.alphabetical:
        return 'A–Z';
      case VaultSortMode.favoritesFirst:
        return 'Favorites first';
    }
  }

  Future<void> _pickSortMode() async {
    final notifier = ref.read(vaultProvider.notifier);
    final current = ref.read(vaultProvider).sortMode;
    final selected = await showModalBottomSheet<VaultSortMode>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Sort entries',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            for (final mode in VaultSortMode.values)
              ListTile(
                leading: Icon(
                  mode == VaultSortMode.recent
                      ? LucideIcons.clock
                      : mode == VaultSortMode.alphabetical
                          ? LucideIcons.aLargeSmall
                          : LucideIcons.star,
                ),
                title: Text(_sortLabel(mode)),
                trailing: mode == current ? const Icon(LucideIcons.check) : null,
                onTap: () => Navigator.pop(ctx, mode),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null) {
      await notifier.setSortMode(selected);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _promptUnlock();
      });
    }
  }

  Future<void> _promptUnlock({bool manual = false}) async {
    if (!mounted || _unlockInFlight) return;
    if (ref.read(vaultProvider).isAppUnlocked) {
      await _handleLaunchAction();
      return;
    }
    if (!manual && _autoUnlockAttempted) return;

    if (!manual) {
      _autoUnlockAttempted = true;
      // BiometricPrompt fails if started after onSaveInstanceState / while not resumed.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _autoUnlockAttempted = false;
        return;
      }
    }

    _unlockInFlight = true;
    try {
      final ok = await ref.read(vaultProvider.notifier).authenticateAndUnlockApp();
      if (!ok || !mounted) return;
      await VauletMotion.mediumHaptic();
      if (!mounted) return;
      OnboardingGuideScreen.showIfFirstLaunch(context);
      _checkIncomingSharedMedia();
      await _handleLaunchAction();
    } finally {
      _unlockInFlight = false;
    }
  }

  Future<void> _handleLaunchAction() async {
    final action = await NativeBridge.getLaunchAction();
    if (action == null || !mounted) return;
    final kind = action['action']?.toString();
    final entryId = action['entryId']?.toString();

    switch (kind) {
      case 'new':
        _openNewEntry();
      case 'scan':
        _dismissKeyboardThen(() {
          setState(() {
            _newEntryStartScan = true;
            _newEntryFromClipboard = false;
            _newEntryEpoch++;
            _currentTab = 1;
          });
          if (_pageController.hasClients) _pageController.jumpToPage(1);
        });
      case 'search':
        _setTab(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openSearch();
        });
      case 'open':
        if (entryId == null) return;
        final entries = ref.read(vaultProvider).entries;
        VaultEntry? match;
        for (final e in entries) {
          if (e.id == entryId) {
            match = e;
            break;
          }
        }
        if (match != null && mounted) {
          CredentialDetailScreen.open(
            context,
            entry: match,
            onPinTarget: (target) async {
              await ref.read(vaultProvider.notifier).togglePinQuickTile(match!, target);
            },
          );
        }
    }
  }

  void _openNewEntry({bool fromClipboard = false}) {
    _dismissKeyboardThen(() {
      setState(() {
        _newEntryStartScan = false;
        _newEntryFromClipboard = fromClipboard;
        _newEntryEpoch++;
        _currentTab = 1;
      });
      if (_pageController.hasClients) _pageController.jumpToPage(1);
    });
  }

  void _setTab(int index) {
    if (index == _currentTab) return;
    VauletMotion.selectionHaptic();
    _dismissKeyboardThen(() {
      setState(() {
        _currentTab = index;
        if (index != 0 && _searchOpen) {
          _searchController.clear();
          ref.read(vaultProvider.notifier).setSearchQuery('');
          _searchOpen = false;
        }
      });
      if (_pageController.hasClients) {
        _pageController.jumpToPage(index);
      }
    });
  }

  Future<void> _checkIncomingSharedMedia() async {
    final mediaMap = await NativeBridge.getInitialSharedMedia();
    if (mediaMap == null || !mounted) return;

    final result = await DocumentScannerService.processRawSharedMedia(mediaMap);
    if (!mounted) return;
    if (result == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not process shared file')),
      );
      return;
    }

    final selectionResult = await OcrTextSelectorScreen.show(context, result: result);
    if (selectionResult != null && mounted) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final newEntry = VaultEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        rootKey: selectionResult.sourceName.replaceAll(RegExp(r'\.[^.]+$'), ''),
        payload: selectionResult.selectedLines.isNotEmpty
            ? ListNode(selectionResult.selectedLines)
            : const ScalarNode(''),
        attachedImageBase64: selectionResult.imageBase64,
        createdAt: now,
        updatedAt: now,
      );
      VauletMotion.push(context, EntryEditorScreen(existingEntry: newEntry));
    }
  }

  Future<void> _deleteWithUndo(VaultEntry entry) async {
    final removed = await ref.read(vaultProvider.notifier).deleteEntry(entry.id);
    if (!mounted || removed == null) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Deleted "${entry.rootKey}"'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            ref.read(vaultProvider.notifier).undoDelete(removed);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(vaultProvider);
    final notifier = ref.read(vaultProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    ref.listen<VaultState>(vaultProvider, (prev, next) {
      final msg = next.errorMessage;
      if (msg != null && msg != prev?.errorMessage && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: colorScheme.error),
        );
      }
      if (prev?.isAppUnlocked == true && next.isAppUnlocked == false) {
        _autoUnlockAttempted = false;
      }
      if (prev?.isAppUnlocked == false && next.isAppUnlocked == true) {
        setState(() => _listAnimEpoch++);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_pageController.hasClients) return;
          final page = _pageController.page?.round() ?? 0;
          if (page != _currentTab) {
            _pageController.jumpToPage(_currentTab);
          }
        });
      }
    });

    return Stack(
      fit: StackFit.expand,
      children: [
        Scaffold(
          appBar: _buildAppBar(state, notifier),
          body: PageView(
            controller: _pageController,
            physics: state.isAppUnlocked
                ? const PageScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            onPageChanged: (index) {
              if (index == _currentTab) return;
              VauletMotion.selectionHaptic();
              FocusManager.instance.primaryFocus?.unfocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || index == _currentTab) return;
                setState(() {
                  _currentTab = index;
                  if (index != 0 && _searchOpen) {
                    _searchController.clear();
                    notifier.setSearchQuery('');
                    _searchOpen = false;
                  }
                });
              });
            },
            children: [
              _buildVaultTab(context, state, notifier, colorScheme),
              EntryEditorScreen(
                key: ValueKey('new-entry-$_newEntryEpoch'),
                isEmbedded: true,
                startWithScan: _newEntryStartScan,
                startFromClipboard: _newEntryFromClipboard,
                onSaveSuccess: () {
                  if (!mounted) return;
                  VauletMotion.lightHaptic();
                  _dismissKeyboardThen(() {
                    setState(() {
                      _newEntryEpoch++;
                      _newEntryStartScan = false;
                      _newEntryFromClipboard = false;
                    });
                    _setTab(0);
                  });
                },
              ),
              const SettingsScreen(isEmbedded: true),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _currentTab,
            onDestinationSelected: state.isAppUnlocked ? (int index) => _setTab(index) : (_) {},
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Vaulet',
              ),
              NavigationDestination(
                icon: LucideFilledIcon(glyph: LucideFilledGlyph.circlePlus),
                selectedIcon: LucideFilledIcon(
                  glyph: LucideFilledGlyph.circlePlus,
                  filled: true,
                ),
                label: 'New',
              ),
              NavigationDestination(
                icon: LucideFilledIcon(glyph: LucideFilledGlyph.settings),
                selectedIcon: LucideFilledIcon(
                  glyph: LucideFilledGlyph.settings,
                  filled: true,
                ),
                label: 'Settings',
              ),
            ],
          ),
        ),
        AnimatedSwitcher(
          duration: VauletMotion.slow,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
                child: child,
              ),
            );
          },
          child: state.isAppUnlocked
              ? const SizedBox.shrink(key: ValueKey('unlocked-overlay'))
              : KeyedSubtree(
                  key: const ValueKey('locked-overlay'),
                  child: _buildLockScreen(context, notifier, theme, colorScheme),
                ),
        ),
      ],
    );
  }

  PreferredSizeWidget _buildAppBar(VaultState state, VaultNotifier notifier) {
    // Always keep an AppBar mounted — null↔AppBar swaps while IME is open
    // detach EditableText and trip caret `attached` assertions.
    if (_currentTab == 2) {
      return AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    }

    if (_currentTab == 1) {
      return AppBar(
        title: const Text(
          'New Entry',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    }

    // Home tab — Mihon-style: title / search + overflow menu
    if (_searchOpen) {
      return AppBar(
        key: const ValueKey('home-search-appbar'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: 'Close search',
          onPressed: _closeSearch,
        ),
        title: TextField(
          key: const ValueKey('home-search-field'),
          controller: _searchController,
          focusNode: _searchFocus,
          autofocus: true,
          textInputAction: TextInputAction.search,
          // Avoid caret-on-screen scroll against a detaching AppBar.
          scrollPadding: EdgeInsets.zero,
          decoration: const InputDecoration(
            hintText: 'Search…',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
          ),
          onChanged: notifier.setSearchQuery,
        ),
        actions: [
          // Keep a stable action slot so the tree doesn't insert/remove mid-IME.
          ListenableBuilder(
            listenable: _searchController,
            builder: (context, _) {
              final hasText = _searchController.text.isNotEmpty;
              return IconButton(
                icon: Icon(hasText ? Icons.clear_rounded : Icons.search_rounded),
                tooltip: hasText ? 'Clear' : 'Search',
                onPressed: hasText
                    ? () {
                        _searchController.clear();
                        notifier.setSearchQuery('');
                        _searchFocus.requestFocus();
                      }
                    : null,
              );
            },
          ),
          _buildHomeOverflowMenu(state, notifier),
        ],
      );
    }

    return AppBar(
      key: const ValueKey('home-appbar'),
      title: const Text(
        'Vaulet',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search_rounded),
          tooltip: 'Search',
          onPressed: state.isAppUnlocked ? _openSearch : null,
        ),
        _buildHomeOverflowMenu(state, notifier),
      ],
    );
  }

  Widget _buildHomeOverflowMenu(VaultState state, VaultNotifier notifier) {
    return PopupMenuButton<_HomeMenuAction>(
      tooltip: 'More',
      enabled: state.isAppUnlocked,
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (action) async {
        await VauletMotion.selectionHaptic();
        switch (action) {
          case _HomeMenuAction.collapseExpand:
            _toggleExpandAll();
          case _HomeMenuAction.sort:
            await _pickSortMode();
          case _HomeMenuAction.compact:
            await notifier.toggleCompactMode();
        }
      },
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: _HomeMenuAction.collapseExpand,
          enabled: state.filteredEntries.isNotEmpty,
          child: Row(
            children: [
              Icon(_allExpanded ? LucideIcons.foldVertical : LucideIcons.unfoldVertical),
              const SizedBox(width: 12),
              Text(_allExpanded ? 'Collapse all' : 'Expand all'),
            ],
          ),
        ),
        PopupMenuItem(
          value: _HomeMenuAction.sort,
          child: Row(
            children: [
              const Icon(LucideIcons.arrowUpDown),
              const SizedBox(width: 12),
              Expanded(child: Text('Sort · ${_sortLabel(state.sortMode)}')),
            ],
          ),
        ),
        CheckedPopupMenuItem(
          value: _HomeMenuAction.compact,
          checked: state.isCompactMode,
          child: const Text('Compact mode'),
        ),
      ],
    );
  }

  /// Mihon-style category tabs: All / Favorites / each tag.
  Widget _buildLibraryTabs(
    BuildContext context,
    VaultState state,
    VaultNotifier notifier,
    List<String> tags,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sections = <({String id, String label})>[
      (id: 'all', label: 'All'),
      (id: 'favorites', label: 'Favorites'),
      ...tags.map((t) => (id: 'tag:$t', label: t)),
    ];

    String selectedId;
    if (state.favoritesOnly) {
      selectedId = 'favorites';
    } else if (state.selectedTag != null && state.selectedTag!.isNotEmpty) {
      selectedId = 'tag:${state.selectedTag}';
    } else {
      selectedId = 'all';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 46,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: sections.length,
            itemBuilder: (ctx, index) {
              final section = sections[index];
              final selected = section.id == selectedId;
              return InkWell(
                onTap: () async {
                  await VauletMotion.selectionHaptic();
                  if (section.id == 'all') {
                    await notifier.setFavoritesOnly(false);
                    await notifier.setSelectedTag(null);
                  } else if (section.id == 'favorites') {
                    await notifier.setSelectedTag(null);
                    await notifier.setFavoritesOnly(true);
                  } else {
                    final tag = section.id.substring(4);
                    await notifier.setFavoritesOnly(false);
                    await notifier.setSelectedTag(tag);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                        child: Text(
                          section.label,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? colorScheme.onSurface
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      AnimatedContainer(
                        duration: VauletMotion.fast,
                        height: 2.5,
                        width: selected ? (section.label.length * 7.2 + 8).clamp(24, 120) : 0,
                        decoration: BoxDecoration(
                          color: colorScheme.primary,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ],
    );
  }

  Widget _buildLockScreen(
    BuildContext context,
    VaultNotifier notifier,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    const lockBg = Color(0xFF121212);
    return Scaffold(
      key: const ValueKey('locked'),
      backgroundColor: lockBg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const FloatingPulse(
                child: VauletAppIcon(size: 84),
              ),
              const SizedBox(height: 24),
              StaggeredEntrance(
                index: 0,
                child: Text(
                  'Vaulet is Locked',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              StaggeredEntrance(
                index: 1,
                child: Text(
                  'Biometric or device PIN is required to unlock your locally encrypted vault.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white70,
                  ),
                ),
              ),
              if (ref.watch(vaultProvider).errorMessage != null) ...[
                const SizedBox(height: 16),
                Text(
                  ref.watch(vaultProvider).errorMessage!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error),
                ),
              ],
              const SizedBox(height: 32),
              StaggeredEntrance(
                index: 2,
                child: FilledButton.icon(
                  icon: const Icon(Icons.fingerprint_rounded),
                  label: const Text('Unlock Vaulet'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () async {
                    await VauletMotion.selectionHaptic();
                    await _promptUnlock(manual: true);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVaultTab(
    BuildContext context,
    VaultState state,
    VaultNotifier notifier,
    ColorScheme colorScheme,
  ) {
    if (state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final tags = state.allTags.toList()..sort();

    return Column(
      children: [
        if (state.errorMessage != null)
          MaterialBanner(
            content: Text(state.errorMessage!),
            leading: Icon(Icons.error_outline, color: colorScheme.error),
            actions: [
              TextButton(
                onPressed: () => notifier.loadVault(),
                child: const Text('Retry'),
              ),
            ],
          ),
        _buildLibraryTabs(context, state, notifier, tags),
        Expanded(
          child: state.filteredEntries.isEmpty
              ? _buildEmptyState(
                  context,
                  isSearching: state.searchQuery.isNotEmpty ||
                      state.favoritesOnly ||
                      state.selectedTag != null,
                )
              : RefreshIndicator(
                  onRefresh: () async {
                    await VauletMotion.lightHaptic();
                    await notifier.loadVault();
                    if (mounted) setState(() => _listAnimEpoch++);
                  },
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: EdgeInsets.all(state.isCompactMode ? 10 : 16),
                    itemCount: state.filteredEntries.length,
                    itemBuilder: (ctx, index) {
                      final entry = state.filteredEntries[index];
                      return StaggeredEntrance(
                        key: ValueKey('${entry.id}-$_listAnimEpoch'),
                        index: index,
                        child: _buildEntryCard(context, ref, entry, state.isCompactMode),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildEntryCard(
    BuildContext context,
    WidgetRef ref,
    VaultEntry entry,
    bool compact,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final notifier = ref.read(vaultProvider.notifier);
    final expanded = _expandedEntryIds.contains(entry.id);
    final accent = parseAccentColor(entry.accentColor);

    final isPinned = entry.pinnedTargets.isNotEmpty;
    final pad = compact ? 12.0 : 16.0;

    final card = Card(
      margin: EdgeInsets.only(bottom: compact ? 8 : 12),
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 14 : 20),
        side: accent != null
            ? BorderSide(color: accent, width: 1.5)
            : (isPinned
                ? BorderSide(color: colorScheme.primary.withValues(alpha: 0.6), width: 1.5)
                : BorderSide.none),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  entryIconData(entry.iconName),
                  size: compact ? 18 : 20,
                  color: accent ?? colorScheme.primary,
                ),
                const SizedBox(width: 8),
                if (entry.isFavorite) ...[
                  Icon(Icons.star_rounded, size: 16, color: colorScheme.tertiary),
                  const SizedBox(width: 4),
                ],
                if (isPinned) ...[
                  Icon(Icons.push_pin_rounded, size: 14, color: colorScheme.primary),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    entry.rootKey,
                    style: (compact ? theme.textTheme.titleSmall : theme.textTheme.titleMedium)
                        ?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (entry.isExpired || entry.isExpiringSoon)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.event_busy_rounded,
                      size: 16,
                      color: entry.isExpired ? colorScheme.error : colorScheme.tertiary,
                    ),
                  ),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: VauletMotion.fast,
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (entry.tags.isNotEmpty && !compact) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: entry.tags
                    .take(4)
                    .map(
                      (t) => Chip(
                        label: Text(t, style: theme.textTheme.labelSmall),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                      ),
                    )
                    .toList(),
              ),
            ],
            ClipRect(
              child: AnimatedSwitcher(
                duration: VauletMotion.normal,
                reverseDuration: VauletMotion.fast,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SizeTransition(
                      sizeFactor: animation,
                      axis: Axis.vertical,
                      axisAlignment: -1,
                      child: child,
                    ),
                  );
                },
                layoutBuilder: (currentChild, previousChildren) {
                  return Stack(
                    alignment: Alignment.topCenter,
                    clipBehavior: Clip.hardEdge,
                    children: <Widget>[
                      ...previousChildren,
                      ?currentChild,
                    ],
                  );
                },
                child: !expanded
                    ? const SizedBox(key: ValueKey('collapsed'), width: double.infinity)
                    : KeyedSubtree(
                        key: const ValueKey('expanded'),
                        child: Builder(
                          builder: (context) {
                            final hasFields =
                                NodeTreeView.countLeaves(entry.payload) > 0;
                            final attachments = entry.resolvedAttachments;
                            final hasAttachment = attachments.isNotEmpty;
                            if (!hasFields && !hasAttachment) {
                              return const SizedBox(width: double.infinity);
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: 12),
                                Divider(
                                  height: 1,
                                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                                ),
                                const SizedBox(height: 12),
                                if (hasFields)
                                  entry.isMarkdown && entry.payload is ScalarNode
                                      ? MarkdownBody(
                                          data: (entry.payload as ScalarNode).value,
                                          shrinkWrap: true,
                                        )
                                      : NodeTreeView(
                                          entry: entry,
                                          compact: true,
                                          maxVisibleLeaves: compact ? 2 : 4,
                                          onShowAll: () {
                                            CredentialDetailScreen.open(
                                              context,
                                              entry: entry,
                                              onPinTarget: (target) async {
                                                await notifier.togglePinQuickTile(entry, target);
                                              },
                                            );
                                          },
                                          onPinTarget: (target) async {
                                            final isPinnedNow = await notifier
                                                .togglePinQuickTile(entry, target);
                                            await VauletMotion.selectionHaptic();
                                            if (!context.mounted) return;
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  isPinnedNow
                                                      ? 'Pinned "${target.path.join(' > ')}" to Quick Settings Tile!'
                                                      : 'Unpinned from Quick Settings Tile',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                if (hasAttachment) ...[
                                  if (hasFields) const SizedBox(height: 12),
                                  ...attachments.map(
                                    (a) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _buildAttachmentPreview(context, entry, a),
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );

    return Dismissible(
      key: ValueKey('dismiss-${entry.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await VauletMotion.mediumHaptic();
        if (!context.mounted) return false;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Vault Record?'),
            content: Text('Delete "${entry.rootKey}"?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await _deleteWithUndo(entry);
          return true;
        }
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        margin: EdgeInsets.only(bottom: compact ? 8 : 12),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(compact ? 14 : 20),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text('Delete', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            SizedBox(width: 8),
            Icon(Icons.delete_outline_rounded, color: Colors.white),
          ],
        ),
      ),
      child: PressableScale(
        borderRadius: BorderRadius.circular(compact ? 14 : 20),
        onTap: () => _toggleEntryExpanded(entry.id),
        onLongPress: () => _showEntryActionsSheet(context, ref, entry),
        child: card,
      ),
    );
  }

  Future<void> _showEntryActionsSheet(
    BuildContext context,
    WidgetRef ref,
    VaultEntry entry,
  ) async {
    final notifier = ref.read(vaultProvider.notifier);
    final isPinned = entry.pinnedTargets.isNotEmpty;
    final selected = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('View'),
              onTap: () => Navigator.pop(ctx, 'view'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: Icon(entry.isFavorite ? Icons.star_rounded : Icons.star_outline_rounded),
              title: Text(entry.isFavorite ? 'Unfavorite' : 'Favorite'),
              onTap: () => Navigator.pop(ctx, 'favorite'),
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('Duplicate'),
              onTap: () => Navigator.pop(ctx, 'duplicate'),
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('Share text'),
              onTap: () => Navigator.pop(ctx, 'share_text'),
            ),
            if (entry.resolvedAttachments.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.attachment_rounded),
                title: const Text('Share photo / PDF'),
                onTap: () => Navigator.pop(ctx, 'share_media'),
              ),
            if (isPinned)
              ListTile(
                leading: const Icon(Icons.push_pin_outlined),
                title: const Text('Unpin from tile'),
                onTap: () => Navigator.pop(ctx, 'unpin'),
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (!context.mounted || selected == null) return;

    switch (selected) {
      case 'view':
        CredentialDetailScreen.open(
          context,
          entry: entry,
          onPinTarget: (target) async {
            await notifier.togglePinQuickTile(entry, target);
          },
        );
      case 'edit':
        VauletMotion.push(context, EntryEditorScreen(existingEntry: entry));
      case 'favorite':
        await notifier.toggleFavorite(entry);
      case 'duplicate':
        final now = DateTime.now().millisecondsSinceEpoch;
        final copy = entry.copyWith(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          rootKey: '${entry.rootKey} (copy)',
          clearPinnedTarget: true,
          isFavorite: false,
          createdAt: now,
          updatedAt: now,
        );
        await notifier.addEntry(copy);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Duplicated entry')),
          );
        }
      case 'share_text':
        final ok = await ShareService.shareCredentialText(entry);
        if (!ok && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Share failed')),
          );
        }
      case 'share_media':
        final ok = await ShareService.shareAttachedMedia(entry);
        if (!ok && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not share attachment')),
          );
        }
      case 'unpin':
        notifier.unpinQuickTile(entry.id);
      case 'delete':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Vault Record?'),
            content: Text('Delete "${entry.rootKey}"?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true) await _deleteWithUndo(entry);
    }
  }

  Future<void> _openAttachment(
    BuildContext context,
    VaultEntry entry,
    VaultAttachment attachment,
  ) async {
    final raw = attachment.dataBase64;
    if (!attachment.isPdf) {
      MediaViewerDialog.show(context, imageBase64: raw, title: entry.rootKey);
      return;
    }
    try {
      final pure = raw.contains(',') ? raw.split(',').last : raw;
      final bytes = base64Decode(pure);
      final dir = await getTemporaryDirectory();
      final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final file = File(
        '${dir.path}/${safe.isEmpty ? 'vaulet' : safe}_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await file.writeAsBytes(bytes, flush: true);
      final ok = await NativeBridge.openExternalFile(
        path: file.path,
        mimeType: 'application/pdf',
      );
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No PDF viewer found')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open PDF: $e')),
        );
      }
    }
  }

  Widget _buildAttachmentPreview(
    BuildContext context,
    VaultEntry entry,
    VaultAttachment attachment,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPdf = attachment.isPdf;

    return Material(
      color: colorScheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openAttachment(context, entry, attachment),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                isPdf ? Icons.picture_as_pdf_rounded : Icons.image_outlined,
                color: isPdf ? colorScheme.error : colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  attachment.name ?? (isPdf ? 'PDF attached' : 'Photo attached'),
                  textAlign: TextAlign.start,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Open',
                icon: const Icon(Icons.open_in_new_rounded),
                onPressed: () => _openAttachment(context, entry, attachment),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, {required bool isSearching}) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              isSearching ? 'Nothing matched' : 'Nothing here yet',
              style: theme.textTheme.titleMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (!isSearching) ...[
              const SizedBox(height: 12),
              Text(
                'Scan a document, attach a PDF, paste from clipboard, or start from a template.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Create entry'),
                    onPressed: () => _openNewEntry(),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: const Text('Scan'),
                    onPressed: () {
                      _dismissKeyboardThen(() {
                        setState(() {
                          _newEntryStartScan = true;
                          _newEntryFromClipboard = false;
                          _newEntryEpoch++;
                          _currentTab = 1;
                        });
                        if (_pageController.hasClients) {
                          _pageController.jumpToPage(1);
                        }
                      });
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.content_paste_rounded),
                    label: const Text('Clipboard'),
                    onPressed: () => _openNewEntry(fromClipboard: true),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _HomeMenuAction { collapseExpand, sort, compact }
