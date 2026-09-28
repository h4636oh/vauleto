import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/document_scanner_service.dart';
import '../services/share_service.dart';
import '../widgets/node_tree_view.dart';
import '../widgets/ocr_text_selector_dialog.dart';
import '../widgets/vaulet_app_icon.dart';
import '../widgets/credential_detail_dialog.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final unlocked = await ref.read(vaultProvider.notifier).authenticateAndUnlockApp();
      if (unlocked && mounted) {
        OnboardingGuideScreen.showIfFirstLaunch(context);
        _checkIncomingSharedMedia();
      }
    });
  }

  Future<void> _checkIncomingSharedMedia() async {
    final mediaMap = await NativeBridge.getInitialSharedMedia();
    if (mediaMap != null && mounted) {
      final result = await DocumentScannerService.processRawSharedMedia(mediaMap);
      if (result != null && mounted) {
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
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EntryEditorScreen(existingEntry: newEntry),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(vaultProvider);
    final notifier = ref.read(vaultProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (!state.isAppUnlocked) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const VauletAppIcon(size: 72),
                const SizedBox(height: 24),
                Text(
                  'Vaulet is Locked',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Biometric or device PIN authentication is required to access your hardware-encrypted vault.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 32),
                FilledButton.icon(
                  icon: const Icon(Icons.fingerprint_rounded),
                  label: const Text('Unlock Vaulet'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () async {
                    final ok = await notifier.authenticateAndUnlockApp();
                    if (ok && context.mounted) {
                      OnboardingGuideScreen.showIfFirstLaunch(context);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const VauletAppIcon(size: 28),
            const SizedBox(width: 10),
            Text(
              _currentTab == 2
                  ? 'Settings & Info'
                  : (_currentTab == 1 ? 'New Record' : 'Credentials'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
      body: _currentTab == 2
          ? const SettingsScreen(isEmbedded: true)
          : (_currentTab == 1
              ? EntryEditorScreen(
                  isEmbedded: true,
                  onSaveSuccess: () {
                    if (mounted) {
                      setState(() {
                        _currentTab = 0;
                      });
                    }
                  },
                )
              : (state.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : Column(
                      children: [
                        // Search & Filter Bar
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                          child: TextField(
                            decoration: InputDecoration(
                              hintText: 'Search credentials or keys...',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: state.searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear_rounded),
                                      onPressed: () => notifier.setSearchQuery(''),
                                    )
                                  : null,
                            ),
                            onChanged: (q) => notifier.setSearchQuery(q),
                          ),
                        ),
                        // Entries List
                        Expanded(
                          child: state.filteredEntries.isEmpty
                              ? _buildEmptyState(context, state.searchQuery.isNotEmpty)
                              : ListView.builder(
                                  padding: const EdgeInsets.all(16),
                                  itemCount: state.filteredEntries.length,
                                  itemBuilder: (ctx, index) {
                                    final entry = state.filteredEntries[index];
                                    return _buildEntryCard(context, ref, entry, true, false);
                                  },
                                ),
                        ),
                      ],
                    ))),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (int index) {
          setState(() {
            _currentTab = index;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield_rounded),
            label: 'Credentials',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_circle_outline_rounded),
            selectedIcon: Icon(Icons.add_circle_rounded),
            label: 'New Record',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _buildEntryCard(
    BuildContext context,
    WidgetRef ref,
    VaultEntry entry,
    bool isRevealed,
    bool compact,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final notifier = ref.read(vaultProvider.notifier);

    final isPinned = entry.pinnedTileTarget != null;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isPinned
            ? BorderSide(color: colorScheme.primary.withValues(alpha: 0.6), width: 1.5)
            : BorderSide.none,
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12.0 : 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Root Key (Depth 0) & Quick Actions
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.rootKey,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      if (isPinned) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.push_pin,
                              size: 14,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Pinned to Quick Settings Tile (${entry.pinnedTileTarget?.path.join(" > ")})',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (val) {
                    if (val == 'view') {
                      CredentialDetailDialog.show(
                        context,
                        entry: entry,
                        onPinTarget: (target) async {
                          await notifier.togglePinQuickTile(entry, target);
                        },
                      );
                    } else if (val == 'edit') {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => EntryEditorScreen(existingEntry: entry),
                        ),
                      );
                    } else if (val == 'share_text') {
                      ShareService.shareCredentialText(entry);
                    } else if (val == 'share_media') {
                      ShareService.shareAttachedMedia(entry);
                    } else if (val == 'delete') {
                      _confirmDelete(context, ref, entry);
                    } else if (val == 'unpin') {
                      notifier.unpinQuickTile(entry.id);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'view',
                      child: Row(
                        children: [
                          Icon(Icons.visibility_outlined, size: 20),
                          SizedBox(width: 8),
                          Text('View Credential'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 20),
                          SizedBox(width: 8),
                          Text('Edit Entry'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'share_text',
                      child: Row(
                        children: [
                          Icon(Icons.share_rounded, size: 20),
                          SizedBox(width: 8),
                          Text('Share Credential Text'),
                        ],
                      ),
                    ),
                    if (entry.attachedImageBase64 != null)
                      const PopupMenuItem(
                        value: 'share_media',
                        child: Row(
                          children: [
                            Icon(Icons.attachment_rounded, size: 20),
                            SizedBox(width: 8),
                            Text('Share Photo / PDF'),
                          ],
                        ),
                      ),
                    if (isPinned)
                      const PopupMenuItem(
                        value: 'unpin',
                        child: Row(
                          children: [
                            Icon(Icons.push_pin_outlined, size: 20),
                            SizedBox(width: 8),
                            Text('Unpin from Tile'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                          SizedBox(width: 8),
                          Text('Delete Entry', style: TextStyle(color: Colors.redAccent)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 20),
            // Payload Tree Content
            NodeTreeView(
              entry: entry,
              isRevealed: isRevealed,
              compact: compact,
              onPinTarget: (target) async {
                final isPinnedNow = await notifier.togglePinQuickTile(entry, target);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        isPinnedNow
                            ? 'Pinned "${target.path.join(' > ')}" to Quick Settings Tile!'
                            : 'Unpinned from Quick Settings Tile',
                      ),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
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

  Widget _buildEmptyState(BuildContext context, bool isSearching) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isSearching ? Icons.search_off_rounded : Icons.lock_clock_outlined,
              size: 72,
              color: colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              isSearching ? 'No Matching Records Found' : 'Vault is Empty',
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              isSearching
                  ? 'Try searching with a different key label or term.'
                  : 'Add your first hardware-encrypted credential or secure note using the button below.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
