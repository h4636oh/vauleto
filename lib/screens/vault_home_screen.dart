import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/document_scanner_service.dart';
import '../services/entry_templates.dart';
import '../services/share_service.dart';
import '../widgets/document_widgets.dart';
import '../widgets/entry_icon.dart';
import '../widgets/motion.dart';
import '../widgets/ocr_text_selector_dialog.dart';
import '../widgets/vaulet_app_icon.dart';
import 'credential_detail_screen.dart';
import 'entry_editor_screen.dart';
import 'onboarding_guide_screen.dart';
import 'settings_screen.dart';

/// Home: search everything, copy the numbers you need, browse documents.
class VaultHomeScreen extends ConsumerStatefulWidget {
  const VaultHomeScreen({super.key});

  @override
  ConsumerState<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends ConsumerState<VaultHomeScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _unlockInFlight = false;
  bool _autoUnlockAttempted = false;

  /// Local-only filter on top of the provider's favorites/tag filter.
  bool _expiringOnly = false;

  /// FAB label collapses while scrolling down through the list.
  bool _fabExtended = true;

  /// Cards that already played their entrance; scrolling back never replays it.
  final Set<String> _introduced = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _promptUnlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _promptUnlock();
      });
    }
  }

  // ---------------------------------------------------------------- unlock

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
      final ok = await ref
          .read(vaultProvider.notifier)
          .authenticateAndUnlockApp();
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
        _showAddSheet();
      case 'scan':
        _openEditor(startWithScan: true);
      case 'search':
        _searchFocus.requestFocus();
      case 'open':
        if (entryId == null) return;
        final match = ref
            .read(vaultProvider)
            .entries
            .where((e) => e.id == entryId)
            .firstOrNull;
        if (match != null) _openDocument(match);
    }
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

    final selectionResult = await OcrTextSelectorScreen.show(
      context,
      result: result,
    );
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
      VauletMotion.pushSheet(
        context,
        EntryEditorScreen(existingEntry: newEntry),
      );
    }
  }

  // ------------------------------------------------------------ navigation

  void _unfocusThen(VoidCallback action) {
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  void _openEditor({
    bool startWithScan = false,
    bool fromClipboard = false,
    EntryTemplate? template,
  }) {
    _unfocusThen(() {
      VauletMotion.pushSheet(
        context,
        EntryEditorScreen(
          startWithScan: startWithScan,
          startFromClipboard: fromClipboard,
          initialTemplate: template,
        ),
      );
    });
  }

  void _openDocument(VaultEntry entry) {
    _unfocusThen(() {
      CredentialDetailScreen.open(
        context,
        entry: entry,
        onPinTarget: (target) async {
          await ref
              .read(vaultProvider.notifier)
              .togglePinQuickTile(entry, target);
        },
      );
    });
  }

  void _openSettings() {
    _unfocusThen(() => VauletMotion.push(context, const SettingsScreen()));
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(vaultProvider.notifier).setSearchQuery('');
  }

  // ---------------------------------------------------------------- sheets

  Future<void> _showAddSheet() async {
    await VauletMotion.selectionHaptic();
    if (!mounted) return;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final choice = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        Widget bigAction(
          IconData icon,
          String label,
          String sub,
          Object value,
        ) {
          return Expanded(
            child: Material(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => Navigator.pop(ctx, value),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 12,
                  ),
                  child: Column(
                    children: [
                      Icon(icon, color: cs.onPrimaryContainer, size: 28),
                      const SizedBox(height: 8),
                      Text(
                        label,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onPrimaryContainer.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add a document',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      bigAction(
                        LucideIcons.scanLine,
                        'Scan',
                        'Photo or PDF,\nreads the text',
                        'scan',
                      ),
                      const SizedBox(width: 12),
                      bigAction(
                        LucideIcons.clipboardPaste,
                        'Paste',
                        'From\nclipboard',
                        'paste',
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Or pick a type',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.05,
                    children: [
                      for (final t in EntryTemplates.all)
                        Material(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => Navigator.pop(ctx, t),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    entryIconData(t.iconName),
                                    color: cs.primary,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    t.label,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || choice == null) return;
    if (choice == 'scan') {
      _openEditor(startWithScan: true);
    } else if (choice == 'paste') {
      _openEditor(fromClipboard: true);
    } else if (choice is EntryTemplate) {
      _openEditor(template: choice);
    }
  }

  String _sortLabel(VaultSortMode mode) {
    switch (mode) {
      case VaultSortMode.recent:
        return 'Recently updated';
      case VaultSortMode.alphabetical:
        return 'Name A–Z';
      case VaultSortMode.favoritesFirst:
        return 'Favorites first';
    }
  }

  Future<void> _pickSortMode() async {
    final notifier = ref.read(vaultProvider.notifier);
    final current = ref.read(vaultProvider).sortMode;
    final selected = await showModalBottomSheet<VaultSortMode>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
                trailing: mode == current
                    ? const Icon(LucideIcons.check)
                    : null,
                onTap: () => Navigator.pop(ctx, mode),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null) await notifier.setSortMode(selected);
  }

  Future<void> _showDocumentActions(VaultEntry entry) async {
    await VauletMotion.mediumHaptic();
    if (!mounted) return;
    final notifier = ref.read(vaultProvider.notifier);
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: Icon(
                entry.isFavorite
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
              ),
              title: Text(
                entry.isFavorite ? 'Remove from favorites' : 'Add to favorites',
              ),
              onTap: () => Navigator.pop(ctx, 'favorite'),
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('Share details'),
              onTap: () => Navigator.pop(ctx, 'share_text'),
            ),
            if (entry.resolvedAttachments.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.attachment_rounded),
                title: const Text('Share photo / PDF'),
                onTap: () => Navigator.pop(ctx, 'share_media'),
              ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('Duplicate'),
              onTap: () => Navigator.pop(ctx, 'duplicate'),
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                'Delete',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'edit':
        VauletMotion.pushSheet(
          context,
          EntryEditorScreen(existingEntry: entry),
        );
      case 'favorite':
        await notifier.toggleFavorite(entry);
      case 'share_text':
        final ok = await ShareService.shareCredentialText(entry);
        if (!ok && mounted) _snack('Share failed');
      case 'share_media':
        final ok = await ShareService.shareAttachedMedia(entry);
        if (!ok && mounted) _snack('Could not share attachment');
      case 'duplicate':
        final now = DateTime.now().millisecondsSinceEpoch;
        await notifier.addEntry(
          entry.copyWith(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            rootKey: '${entry.rootKey} (copy)',
            clearPinnedTarget: true,
            isFavorite: false,
            createdAt: now,
            updatedAt: now,
          ),
        );
        if (mounted) _snack('Duplicated');
      case 'delete':
        await _deleteWithUndo(entry);
    }
  }

  Future<void> _deleteWithUndo(VaultEntry entry) async {
    final removed = await ref
        .read(vaultProvider.notifier)
        .deleteEntry(entry.id);
    if (!mounted || removed == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted “${entry.rootKey}”'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () =>
                ref.read(vaultProvider.notifier).undoDelete(removed),
          ),
        ),
      );
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(vaultProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    ref.listen<VaultState>(vaultProvider, (prev, next) {
      final msg = next.errorMessage;
      if (msg != null && msg != prev?.errorMessage && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg), backgroundColor: cs.error));
      }
      if (prev?.isAppUnlocked == true && next.isAppUnlocked == false) {
        _autoUnlockAttempted = false;
        _searchController.clear();
        _introduced.clear();
      }
    });

    return Stack(
      fit: StackFit.expand,
      children: [
        Scaffold(
          body: SafeArea(
            bottom: false,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: state.isLoading && state.entries.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _buildContent(context, state),
            ),
          ),
          floatingActionButton: state.isAppUnlocked
              ? FloatingActionButton.extended(
                  onPressed: _showAddSheet,
                  extendedPadding: const EdgeInsets.symmetric(horizontal: 16),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.plus),
                      AnimatedSize(
                        duration: VauletMotion.normal,
                        curve: Curves.easeOutCubic,
                        child: _fabExtended
                            ? const Padding(
                                padding: EdgeInsets.only(left: 10),
                                child: Text('Add'),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                )
              : null,
        ),
        AnimatedSwitcher(
          duration: VauletMotion.slow,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: state.isAppUnlocked
              ? const SizedBox.shrink(key: ValueKey('unlocked-overlay'))
              : KeyedSubtree(
                  key: const ValueKey('locked-overlay'),
                  child: _buildLockScreen(context, theme, cs),
                ),
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context, VaultState state) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final query = state.searchQuery.trim();
    final searching = query.isNotEmpty;

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
          child: Row(
            children: [
              const VauletAppIcon(size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Vaulet',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Sort · ${_sortLabel(state.sortMode)}',
                icon: const Icon(LucideIcons.arrowUpDown),
                onPressed: state.isAppUnlocked ? _pickSortMode : null,
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(LucideIcons.settings),
                onPressed: state.isAppUnlocked ? _openSettings : null,
              ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SearchBar(
            controller: _searchController,
            focusNode: _searchFocus,
            hintText: 'Search names, numbers, text…',
            elevation: const WidgetStatePropertyAll(0),
            backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerHigh),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 16),
            ),
            leading: Icon(LucideIcons.search, color: cs.onSurfaceVariant),
            trailing: [
              ListenableBuilder(
                listenable: _searchController,
                builder: (context, _) => _searchController.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: _clearSearch,
                      ),
              ),
            ],
            onChanged: ref.read(vaultProvider.notifier).setSearchQuery,
          ),
        ),
      ),
    ];

    if (searching) {
      slivers.addAll(_buildSearchResults(context, state, query));
    } else {
      slivers.addAll(_buildBrowse(context, state));
    }

    final empty = state.entries.isEmpty && !searching;
    // Clearance for the FAB — only when there is a list to scroll past it.
    if (!empty) {
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 104)));
    }
    return NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        final extend = n.direction != ScrollDirection.reverse;
        if (n.direction != ScrollDirection.idle && extend != _fabExtended) {
          setState(() => _fabExtended = extend);
        }
        return false;
      },
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: empty ? const NeverScrollableScrollPhysics() : null,
        slivers: slivers,
      ),
    );
  }

  // --------------------------------------------------------------- browse

  List<Widget> _buildBrowse(BuildContext context, VaultState state) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final notifier = ref.read(vaultProvider.notifier);

    final pins = <({VaultEntry entry, String label, String value})>[];
    for (final e in state.entries) {
      for (final p in e.resolveAllPinnedTargets()) {
        final full = p['label'] ?? '';
        final leaf = full.contains(' > ')
            ? full.substring(full.lastIndexOf(' > ') + 3)
            : full;
        pins.add((
          entry: e,
          label: '${e.rootKey} · $leaf',
          value: p['value'] ?? '',
        ));
      }
    }
    final expiringCount = state.entries.where(needsAttention).length;
    final tags = state.allTags.toList()..sort();

    var docs = state.filteredEntries;
    if (_expiringOnly) {
      docs = state.entries.where(needsAttention).toList()
        ..sort((a, b) => (a.expiresAt ?? 0).compareTo(b.expiresAt ?? 0));
    }

    final selectedAll =
        !_expiringOnly && !state.favoritesOnly && state.selectedTag == null;

    Future<void> selectCategory({
      bool fav = false,
      String? tag,
      bool expiring = false,
    }) async {
      await VauletMotion.selectionHaptic();
      setState(() => _expiringOnly = expiring);
      await notifier.setFavoritesOnly(fav);
      await notifier.setSelectedTag(tag);
    }

    return [
      if (pins.isNotEmpty) ...[
        _sectionHeader(context, 'Quick copy', icon: LucideIcons.zap),
        SliverToBoxAdapter(
          child: SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: pins.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final p = pins[i];
                return ActionChip(
                  avatar: Icon(Icons.copy_rounded, size: 16, color: cs.primary),
                  label: Text(p.label),
                  onPressed: () => copyField(ctx, DocField(p.label, p.value)),
                );
              },
            ),
          ),
        ),
      ],
      SliverToBoxAdapter(
        child: SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            children: [
              _categoryChip('All', selectedAll, () => selectCategory()),
              _categoryChip(
                'Favorites',
                state.favoritesOnly && !_expiringOnly,
                () => selectCategory(fav: true),
                icon: Icons.star_rounded,
              ),
              if (expiringCount > 0)
                _categoryChip(
                  'Expiring · $expiringCount',
                  _expiringOnly,
                  () => selectCategory(expiring: true),
                  icon: Icons.event_busy_rounded,
                  warn: true,
                ),
              for (final t in tags)
                _categoryChip(
                  tagLabel(t),
                  !_expiringOnly && state.selectedTag == t,
                  () => selectCategory(tag: t),
                ),
            ],
          ),
        ),
      ),
      if (state.entries.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _buildEmptyState(context),
        )
      else if (docs.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Text(
              'Nothing in this category',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          sliver: SliverList.builder(
            itemCount: docs.length,
            itemBuilder: (ctx, i) {
              final e = docs[i];
              final isNew = _introduced.add(e.id);
              return Reveal(
                key: ValueKey('r-${e.id}'),
                animate: isNew,
                delay: Duration(milliseconds: 45 * i.clamp(0, 6)),
                child: _DocumentCard(
                  entry: e,
                  onOpen: () => _openDocument(e),
                  onMore: () => _showDocumentActions(e),
                ),
              );
            },
          ),
        ),
    ];
  }

  Widget _categoryChip(
    String label,
    bool selected,
    VoidCallback onTap, {
    IconData? icon,
    bool warn = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        avatar: icon == null
            ? null
            : Icon(icon, size: 16, color: warn ? cs.error : null),
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String text, {IconData? icon}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: cs.primary),
              const SizedBox(width: 6),
            ],
            Text(
              text,
              style: theme.textTheme.labelLarge?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- search

  List<Widget> _buildSearchResults(
    BuildContext context,
    VaultState state,
    String query,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = query.toLowerCase();

    final fieldHits = <({VaultEntry entry, DocField field})>[];
    final docHits = <VaultEntry>[];
    for (final e in state.entries) {
      final titleHit =
          e.rootKey.toLowerCase().contains(q) ||
          e.tags.any(
            (t) =>
                t.toLowerCase().contains(q) ||
                tagLabel(t).toLowerCase().contains(q),
          );
      var anyField = false;
      for (final f in documentFields(e)) {
        if (f.label.toLowerCase().contains(q) ||
            f.value.toLowerCase().contains(q)) {
          fieldHits.add((entry: e, field: f));
          anyField = true;
        }
      }
      if (titleHit || anyField) docHits.add(e);
    }

    if (fieldHits.isEmpty && docHits.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              children: [
                Icon(LucideIcons.searchX, size: 40, color: cs.onSurfaceVariant),
                const SizedBox(height: 12),
                Text(
                  'Nothing matches “$query”',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    return [
      if (fieldHits.isNotEmpty) ...[
        _sectionHeader(context, 'Fields · tap to copy', icon: LucideIcons.copy),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: fieldHits.length.clamp(0, 12),
            itemBuilder: (ctx, i) {
              final hit = fieldHits[i];
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                color: cs.surfaceContainerLow,
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  leading: DocumentThumb(
                    entry: hit.entry,
                    size: 40,
                    radius: 10,
                  ),
                  title: Text(
                    hit.field.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    hit.field.label.isEmpty
                        ? hit.entry.rootKey
                        : '${hit.entry.rootKey} · ${hit.field.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: CopyIconButton(
                    tooltip: 'Copy',
                    onCopy: () => copyField(
                      ctx,
                      hit.field,
                      documentName: hit.entry.rootKey,
                    ),
                  ),
                  onTap: () => copyField(
                    ctx,
                    hit.field,
                    documentName: hit.entry.rootKey,
                  ),
                  onLongPress: () => _openDocument(hit.entry),
                ),
              );
            },
          ),
        ),
      ],
      if (docHits.isNotEmpty) ...[
        _sectionHeader(context, 'Documents', icon: LucideIcons.fileText),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: docHits.length,
            itemBuilder: (ctx, i) => _DocumentCard(
              key: ValueKey('s-${docHits[i].id}'),
              entry: docHits[i],
              onOpen: () => _openDocument(docHits[i]),
              onMore: () => _showDocumentActions(docHits[i]),
            ),
          ),
        ),
      ],
    ];
  }

  // ---------------------------------------------------------------- empty

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              LucideIcons.scanLine,
              size: 36,
              color: cs.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Keep your documents handy',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Scan an ID, bill or certificate. Vaulet reads the text so you can find and copy numbers in a tap — all stored only on this phone.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(LucideIcons.scanLine),
            label: const Text('Scan a document'),
            onPressed: () => _openEditor(startWithScan: true),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _showAddSheet,
            child: const Text('More ways to add'),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- lock

  Widget _buildLockScreen(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
  ) {
    const lockBg = Color(0xFF1C1412);
    final error = ref.watch(vaultProvider).errorMessage;
    return Scaffold(
      key: const ValueKey('locked'),
      backgroundColor: lockBg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const FloatingPulse(child: VauletAppIcon(size: 84)),
              const SizedBox(height: 24),
              StaggeredEntrance(
                index: 0,
                child: Text(
                  'Vaulet is locked',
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
                  'Your documents are encrypted on this phone.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white70,
                  ),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 16),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              ],
              const SizedBox(height: 32),
              StaggeredEntrance(
                index: 2,
                child: FilledButton.icon(
                  icon: const Icon(Icons.fingerprint_rounded),
                  label: const Text('Unlock'),
                  style: FilledButton.styleFrom(
                    backgroundColor: VauletAppIcon.coral,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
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
}

/// A document row: preview, name, its main number with one-tap copy.
class _DocumentCard extends StatelessWidget {
  final VaultEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onMore;

  const _DocumentCard({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final primary = primaryField(entry);
    final days = daysUntilExpiry(entry);
    final attachments = entry.resolvedAttachments.length;

    final meta = <Widget>[];
    if (days != null && days <= 60) {
      final urgent = days <= 30;
      meta.add(
        _Badge(
          text: expiryText(days),
          color: urgent ? cs.error : cs.tertiary,
          icon: Icons.event_rounded,
        ),
      );
    }
    if (attachments > 0) {
      meta.add(
        _Badge(
          text: attachments == 1 ? '1 file' : '$attachments files',
          color: cs.onSurfaceVariant,
          icon: Icons.attach_file_rounded,
        ),
      );
    }
    if (entry.tags.isNotEmpty) {
      meta.add(
        _Badge(text: tagLabel(entry.tags.first), color: cs.onSurfaceVariant),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PressableScale(
        borderRadius: BorderRadius.circular(20),
        onTap: onOpen,
        onLongPress: onMore,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Hero(
                tag: 'doc-thumb-${entry.id}',
                child: DocumentThumb(entry: entry),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.rootKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (entry.isFavorite) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.star_rounded, size: 16, color: cs.primary),
                        ],
                      ],
                    ),
                    if (primary != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        primary.label.isEmpty
                            ? primary.value
                            : '${primary.label}  ${primary.value}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 4, children: meta),
                    ],
                  ],
                ),
              ),
              if (primary != null)
                CopyIconButton(
                  tooltip:
                      'Copy ${primary.label.isEmpty ? 'text' : primary.label}',
                  onCopy: () =>
                      copyField(context, primary, documentName: entry.rootKey),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const _Badge({required this.text, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
