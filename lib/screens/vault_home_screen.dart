import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/document_scanner_service.dart';
import '../services/share_service.dart';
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

class _VaultHomeScreenState extends ConsumerState<VaultHomeScreen> {
  int _currentTab = 0;
  int _listAnimEpoch = 0;
  int _newEntryEpoch = 0;
  final Set<String> _expandedEntryIds = {};
  late final PageController _pageController;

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
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final unlocked = await ref.read(vaultProvider.notifier).authenticateAndUnlockApp();
      if (unlocked && mounted) {
        OnboardingGuideScreen.showIfFirstLaunch(context);
        _checkIncomingSharedMedia();
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _setTab(int index, {bool animate = true}) {
    if (index == _currentTab) return;
    VauletMotion.selectionHaptic();
    setState(() => _currentTab = index);
    if (!_pageController.hasClients) return;
    if (animate) {
      _pageController.animateToPage(
        index,
        duration: VauletMotion.normal,
        curve: Curves.easeOutCubic,
      );
    } else {
      _pageController.jumpToPage(index);
    }
  }

  /// Lock tears down the PageView and drops its scroll position; keep the tab
  /// index and rebuild the controller so content matches header/navbar again.
  void _resyncPagesAfterUnlock() {
    final old = _pageController;
    _pageController = PageController(initialPage: _currentTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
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
      if (prev?.isAppUnlocked == false && next.isAppUnlocked == true) {
        _resyncPagesAfterUnlock();
        setState(() => _listAnimEpoch++);
      }
    });

    return AnimatedSwitcher(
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
      child: !state.isAppUnlocked
          ? _buildLockScreen(context, notifier, theme, colorScheme)
          : Scaffold(
              key: const ValueKey('unlocked'),
              appBar: AppBar(
                title: AnimatedSwitcher(
                  duration: VauletMotion.fast,
                  child: Text(
                    _currentTab == 2
                        ? 'Settings'
                        : (_currentTab == 1 ? 'New Entry' : 'Vaulet'),
                    key: ValueKey(_currentTab),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              body: PageView(
                controller: _pageController,
                onPageChanged: (index) {
                  if (index == _currentTab) return;
                  VauletMotion.selectionHaptic();
                  setState(() => _currentTab = index);
                },
                children: [
                  _buildVaultTab(context, state, notifier, colorScheme),
                  EntryEditorScreen(
                    key: ValueKey('new-entry-$_newEntryEpoch'),
                    isEmbedded: true,
                    onSaveSuccess: () {
                      if (!mounted) return;
                      VauletMotion.lightHaptic();
                      setState(() => _newEntryEpoch++);
                      _setTab(0);
                    },
                  ),
                  const SettingsScreen(isEmbedded: true),
                ],
              ),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _currentTab,
                onDestinationSelected: (int index) => _setTab(index),
                destinations: const [
                  NavigationDestination(
                    icon: LucideFilledIcon(glyph: LucideFilledGlyph.wallet),
                    selectedIcon: LucideFilledIcon(
                      glyph: LucideFilledGlyph.wallet,
                      filled: true,
                    ),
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
                child: VauletAppIcon(size: 72, color: Colors.white),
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
                    final ok = await notifier.authenticateAndUnlockApp();
                    if (!ok || !context.mounted) return;
                    await VauletMotion.mediumHaptic();
                    if (!context.mounted) return;
                    OnboardingGuideScreen.showIfFirstLaunch(context);
                    _checkIncomingSharedMedia();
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: state.searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            tooltip: 'Clear search',
                            onPressed: () => notifier.setSearchQuery(''),
                          )
                        : null,
                  ),
                  onChanged: (q) => notifier.setSearchQuery(q),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: _allExpanded ? 'Collapse all' : 'Expand all',
                onPressed: state.filteredEntries.isEmpty ? null : _toggleExpandAll,
                icon: Icon(
                  _allExpanded
                      ? Icons.unfold_less_rounded
                      : Icons.unfold_more_rounded,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: state.filteredEntries.isEmpty
              ? _buildEmptyState(context, state.searchQuery.isNotEmpty)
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
                    padding: const EdgeInsets.all(16),
                    itemCount: state.filteredEntries.length,
                    itemBuilder: (ctx, index) {
                      final entry = state.filteredEntries[index];
                      return StaggeredEntrance(
                        key: ValueKey('${entry.id}-$_listAnimEpoch'),
                        index: index,
                        child: _buildEntryCard(context, ref, entry),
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
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final notifier = ref.read(vaultProvider.notifier);
    final expanded = _expandedEntryIds.contains(entry.id);

    final isPinned = entry.pinnedTargets.isNotEmpty;
    final isRootPinned = entry.pinnedTargets.any(
      (t) => t.path.length == 1 && t.path.first == entry.rootKey && t.listIndex == null,
    );

    final card = Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isPinned
            ? BorderSide(color: colorScheme.primary.withValues(alpha: 0.6), width: 1.5)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (isRootPinned) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(Icons.push_pin_rounded, size: 16, color: colorScheme.primary),
                  ),
                ],
                Expanded(
                  child: Text(
                    entry.rootKey,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.start,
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
            AnimatedSize(
              duration: VauletMotion.normal,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: expanded
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 12),
                        Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                        const SizedBox(height: 12),
                        NodeTreeView(
                          entry: entry,
                          compact: true,
                          maxVisibleLeaves: 4,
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
                            final isPinnedNow =
                                await notifier.togglePinQuickTile(entry, target);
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
                        if (entry.attachedImageBase64 != null) ...[
                          const SizedBox(height: 12),
                          _buildEntryAttachmentPreview(context, entry),
                        ],
                      ],
                    )
                  : const SizedBox.shrink(),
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
            content: Text('Delete "${entry.rootKey}"? This cannot be undone.'),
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
          await notifier.deleteEntry(entry.id);
          return true;
        }
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(20),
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
        borderRadius: BorderRadius.circular(20),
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
              leading: const Icon(Icons.share_rounded),
              title: const Text('Share text'),
              onTap: () => Navigator.pop(ctx, 'share_text'),
            ),
            if (entry.attachedImageBase64 != null)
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
        _confirmDelete(context, ref, entry);
    }
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, VaultEntry entry) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Vault Record?'),
        content: Text('Are you sure you want to delete "${entry.rootKey}"? This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () {
              Navigator.of(ctx).pop();
              ref.read(vaultProvider.notifier).deleteEntry(entry.id);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _openEntryAttachment(BuildContext context, VaultEntry entry) async {
    final raw = entry.attachedImageBase64;
    if (raw == null) return;
    final isPdf = raw.startsWith('data:application/pdf');
    if (!isPdf) {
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

  Widget _buildEntryAttachmentPreview(BuildContext context, VaultEntry entry) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPdf = entry.attachedImageBase64!.startsWith('data:application/pdf');

    return Material(
      color: colorScheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openEntryAttachment(context, entry),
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
                  isPdf ? 'PDF attached' : 'Photo attached',
                  textAlign: TextAlign.start,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Open',
                icon: const Icon(Icons.open_in_new_rounded),
                onPressed: () => _openEntryAttachment(context, entry),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, bool isSearching) {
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
              const SizedBox(height: 20),
              FilledButton.icon(
                icon: const Icon(Icons.add_rounded),
                label: const Text('Create entry'),
                onPressed: () => _setTab(1),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
