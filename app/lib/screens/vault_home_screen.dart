import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../theme/expressive_shapes.dart';
import '../widgets/add_button.dart';
import '../link/link_controller.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/document_scanner_service.dart';
import '../services/share_service.dart';
import '../widgets/app_snack.dart';
import '../widgets/document_pages_header.dart';
import '../widgets/document_widgets.dart';
import '../widgets/export_pdf_sheet.dart';
import '../widgets/filter_sheet.dart';
import '../widgets/motion.dart';
import '../widgets/person_picker.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/share_entry_sheet.dart';
import '../widgets/joined_cards.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/lock_screen.dart';
import '../widgets/vauleto_app_icon.dart';
import 'credential_detail_screen.dart';
import 'entry_editor_screen.dart';
import 'onboarding_guide_screen.dart';
import 'present_mode_screen.dart';
import 'backup_screen.dart';
import 'settings_screen.dart';
import '../services/app_settings.dart';
import '../widgets/vauleto_wordmark.dart';

/// Home: search everything, copy the numbers you need, browse documents.
class VaultHomeScreen extends ConsumerStatefulWidget {
  const VaultHomeScreen({super.key});

  /// Shares several selected documents in one share sheet (replaceable in
  /// tests).
  @visibleForTesting
  static Future<bool> Function(List<VaultEntry> entries) shareDocuments =
      ShareService.shareEntries;

  @override
  ConsumerState<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends ConsumerState<VaultHomeScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _unlockInFlight = false;
  bool _autoUnlockAttempted = false;

  /// Local-only "Expiring" filter on top of the provider's filters; shared
  /// with the filter sheet so taps there apply live.
  final ValueNotifier<bool> _expiringOnly = ValueNotifier(false);

  /// Ids of the documents picked by a long-press; null when not selecting.
  /// Picks hidden by a filter or search stay picked (they come back when the
  /// filter is cleared) but are not counted or acted on: the bar and every
  /// action only use the selected documents that are on screen.
  Set<String>? _selection;

  bool get _selecting => _selection != null;

  /// Opening a document waits a moment for its preview; ignore extra taps.
  bool _opening = false;

  /// When the last backup was made; read each time the list is shown.
  DateTime? _lastBackup;
  bool _backupDateKnown = false;
  bool _backupNudgeDismissed = false;

  static const _backupNudgeAfter = Duration(days: 30);

  Future<void> _refreshBackupDate() async {
    final at = await AppSettings.getLastBackupAt();
    if (!mounted) return;
    setState(() {
      _lastBackup = at;
      _backupDateKnown = true;
    });
  }

  Future<void> _openBackup() async {
    await VauletoMotion.push(context, const BackupScreen());
    _refreshBackupDate();
  }

  Future<void> _confirmDeleteUnreadable(int count) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          count == 1
              ? 'Delete unreadable document?'
              : 'Delete $count unreadable documents?',
        ),
        content: const Text(
          "These can't be decrypted with this phone's key, so they can't be opened or "
          'recovered here. If you have a backup that contains them, restore it instead. '
          'Deleting cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await ref.read(vaultProvider.notifier).deleteUnreadable();
  }

  /// Notices above the list: documents that can't be opened, and a nudge
  /// when the vault hasn't been backed up for a while.
  List<Widget> _buildNotices(BuildContext context, VaultState state) {
    final unreadable = state.unreadableIds.length;
    Widget? unreadableNotice;
    if (unreadable > 0) {
      unreadableNotice = _Notice(
        key: const ValueKey('notice-unreadable'),
        icon: LucideIcons.fileWarning,
        tone: _NoticeTone.error,
        text: unreadable == 1
            ? "1 document can't be opened"
            : "$unreadable documents can't be opened",
        action: 'Review',
        onAction: () => _confirmDeleteUnreadable(unreadable),
      );
    }
    if (!_backupDateKnown && state.isAppUnlocked) _refreshBackupDate();
    final stale =
        _lastBackup == null ||
        DateTime.now().difference(_lastBackup!) > _backupNudgeAfter;
    Widget? backupNotice;
    if (_backupDateKnown &&
        stale &&
        !_backupNudgeDismissed &&
        state.entries.isNotEmpty) {
      backupNotice = _Notice(
        key: const ValueKey('notice-backup'),
        icon: LucideIcons.archive,
        tone: _NoticeTone.info,
        text: _lastBackup == null
            ? 'No backup yet'
            : 'Last backup ${DateTime.now().difference(_lastBackup!).inDays} days ago',
        action: 'Back up',
        onAction: _openBackup,
        onDismiss: () => setState(() => _backupNudgeDismissed = true),
      );
    }
    // Always present so a notice that goes away collapses and fades out.
    return [
      for (final n in [unreadableNotice, backupNotice])
        SliverToBoxAdapter(child: _AnimatedNotice(notice: n)),
    ];
  }

  /// Whether the document group already played its entrance (once per
  /// unlock). Cards added later fold in on their own (JoinedCardColumn).
  bool _introduced = false;

  /// Bumped to rebuild the joined groups from scratch (a swipe delete that
  /// failed after its card folded away).
  int _groupEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _expiringOnly.addListener(_onExpiringChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _promptUnlock());
  }

  void _onExpiringChanged() {
    if (mounted) setState(() {});
  }

  /// Brings the browser link back after each unlock, if it was switched on.
  void _resumeLink() {
    LinkController.resumeIfEnabled(
      ProviderScope.containerOf(context, listen: false),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _expiringOnly.dispose();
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

    setState(() => _unlockInFlight = true);
    try {
      final ok = await ref
          .read(vaultProvider.notifier)
          .authenticateAndUnlockApp();
      if (!ok || !mounted) return;
      VauletoMotion.mediumHaptic();
      OnboardingGuideScreen.showIfFirstLaunch(context);
      _checkIncomingSharedMedia();
      await _handleLaunchAction();
    } finally {
      if (mounted) {
        setState(() => _unlockInFlight = false);
      } else {
        _unlockInFlight = false;
      }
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
      showAppSnack(
        context,
        'Could not process shared file',
        icon: Icons.error_outline_rounded,
      );
      return;
    }

    VauletoMotion.pushSheet(context, EntryEditorScreen(initialScan: result));
  }

  // ------------------------------------------------------------ navigation

  void _unfocusThen(VoidCallback action) {
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  void _openEditor({bool startWithScan = false}) {
    _unfocusThen(() {
      VauletoMotion.pushSheet(
        context,
        EntryEditorScreen(startWithScan: startWithScan),
      );
    });
  }

  void _openDocument(VaultEntry entry) {
    if (_opening) return;
    _opening = true;
    _unfocusThen(() async {
      try {
        // The preview is decoded before the page flies in, so the flight
        // shows it from its first frame (at most a short wait).
        await DocumentHero.prepare(context, entry);
        if (mounted) await CredentialDetailScreen.open(context, entry: entry);
      } finally {
        _opening = false;
      }
    });
  }

  void _openSettings() {
    _unfocusThen(() async {
      await VauletoMotion.push(context, const SettingsScreen());
      _refreshBackupDate(); // a backup may have been made from Settings
    });
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(vaultProvider.notifier).setSearchQuery('');
  }

  // ---------------------------------------------------------------- sheets

  /// Auto scans a photo or PDF and fills the fields; Manual starts blank.
  Future<void> _showAddSheet() async {
    VauletoMotion.selectionHaptic();
    final choice = await showAddDocumentSheet(context);
    if (!mounted || choice == null) return;
    _openEditor(startWithScan: choice == 'auto');
  }

  /// Swipe right: copies the main number (or first field); clears in 30 s.
  Future<void> _copyDocument(VaultEntry entry) async {
    final field = primaryField(entry);
    if (field == null) {
      _snack('Nothing to copy');
      return;
    }
    await copyField(context, field, documentName: entry.rootKey);
  }

  Future<void> _shareDocument(VaultEntry entry) =>
      ShareEntrySheet.show(context, entry);

  void _editDocument(VaultEntry entry) {
    _unfocusThen(
      () => VauletoMotion.pushSheet(
        context,
        EntryEditorScreen(existingEntry: entry),
      ),
    );
  }

  /// Long-press: every action for a document in one place.
  Future<void> _showDocumentActions(VaultEntry entry) async {
    VauletoMotion.mediumHaptic();
    final notifier = ref.read(vaultProvider.notifier);
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  entry.rootKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (primaryField(entry) != null)
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Copy'),
                  onTap: () => Navigator.pop(ctx, 'copy'),
                ),
              ListTile(
                leading: const Icon(Icons.share_rounded),
                title: const Text('Share'),
                onTap: () => Navigator.pop(ctx, 'share'),
              ),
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
                  entry.isFavorite
                      ? 'Remove from favorites'
                      : 'Add to favorites',
                ),
                onTap: () => Navigator.pop(ctx, 'favorite'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: cs.error),
                title: Text('Delete', style: TextStyle(color: cs.error)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'copy':
        await _copyDocument(entry);
      case 'share':
        await _shareDocument(entry);
      case 'edit':
        _editDocument(entry);
      case 'favorite':
        await notifier.toggleFavorite(entry);
      case 'delete':
        await _deleteWithUndo(entry);
    }
  }

  Future<void> _deleteWithUndo(VaultEntry entry) async {
    VaultEntry? removed;
    try {
      removed = await ref.read(vaultProvider.notifier).deleteEntry(entry.id);
    } finally {
      // A swipe-deleted card has already slid out and folded away; if the
      // entry is still there, rebuild the groups so it comes back.
      if (mounted && removed == null) setState(() => _groupEpoch++);
    }
    final deleted = removed;
    if (!mounted || deleted == null) return;
    showAppSnack(
      context,
      'Deleted “${entry.rootKey}”',
      icon: Icons.delete_outline_rounded,
      actionLabel: 'Undo',
      onAction: () => ref.read(vaultProvider.notifier).undoDelete(deleted),
    );
  }

  void _snack(String text) {
    showAppSnack(context, text, icon: Icons.error_outline_rounded);
  }

  // ------------------------------------------------------------- selection

  /// The documents on screen right now: the browse list, or the search's
  /// matching documents.
  List<VaultEntry> _visibleDocs(VaultState state) {
    final query = state.searchQuery.trim();
    return query.isEmpty ? _browseDocs(state) : _searchHits(state, query).docs;
  }

  /// The selected documents that are on screen, in list order.
  List<VaultEntry> _selectedDocs(VaultState state) {
    final picked = _selection;
    if (picked == null) return const [];
    return _visibleDocs(state).where((e) => picked.contains(e.id)).toList();
  }

  /// Long-press: starts selecting, with this document picked.
  void _startSelection(VaultEntry entry) {
    VauletoMotion.mediumHaptic();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _selection = {entry.id});
  }

  /// A tap while selecting; un-picking the last one on screen ends it.
  void _toggleSelected(VaultEntry entry) {
    final picked = _selection;
    if (picked == null) return;
    VauletoMotion.selectionHaptic();
    setState(() {
      if (!picked.remove(entry.id)) picked.add(entry.id);
      if (_selectedDocs(ref.read(vaultProvider)).isEmpty) _selection = null;
    });
  }

  void _exitSelection() {
    if (_selection == null) return;
    setState(() => _selection = null);
  }

  /// Select all on screen, or, when they all are, none (ending selection).
  void _toggleSelectAll(List<VaultEntry> visible) {
    final picked = _selection;
    if (picked == null) return;
    VauletoMotion.selectionHaptic();
    setState(() {
      if (visible.every((e) => picked.contains(e.id))) {
        _selection = null;
      } else {
        picked.addAll(visible.map((e) => e.id));
      }
    });
  }

  /// [docs] with their attachments (they decrypt in the background after
  /// unlock), so shares and exports include every file.
  Future<List<VaultEntry>> _withAttachments(List<VaultEntry> docs) async {
    if (docs.every((e) => e.attachmentsLoaded)) return docs;
    await ref.read(vaultProvider.notifier).attachmentsReady;
    final byId = {for (final e in ref.read(vaultProvider).entries) e.id: e};
    return [for (final e in docs) byId[e.id] ?? e];
  }

  Future<void> _shareSelected(List<VaultEntry> docs) async {
    if (docs.isEmpty) return;
    _exitSelection();
    if (docs.length == 1) {
      // One document: the usual sheet (pick parts, mask photos).
      final ready = await _withAttachments(docs);
      if (mounted) await _shareDocument(ready.single);
      return;
    }
    final ready = await _withAttachments(docs);
    final ok = await VaultHomeScreen.shareDocuments(ready);
    if (!ok && mounted) _snack('Share failed');
  }

  Future<void> _favoriteSelected(List<VaultEntry> docs) async {
    if (docs.isEmpty) return;
    final notifier = ref.read(vaultProvider.notifier);
    final makeFavorite = !docs.every((e) => e.isFavorite);
    _exitSelection();
    var changed = 0;
    for (final e in docs) {
      if (e.isFavorite == makeFavorite) continue;
      await notifier.toggleFavorite(e);
      changed++;
    }
    if (!mounted || changed == 0) return;
    final what = changed == 1 ? '1 document' : '$changed documents';
    showAppSnack(
      context,
      makeFavorite
          ? 'Added $what to favorites'
          : 'Removed $what from favorites',
      icon: makeFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
    );
  }

  /// One confirmation, then every selected document goes; Undo restores all.
  Future<void> _deleteSelected(List<VaultEntry> docs) async {
    if (docs.isEmpty) return;
    final cs = Theme.of(context).colorScheme;
    final title = docs.length == 1
        ? 'Delete “${docs.single.rootKey}”?'
        : 'Delete ${docs.length} documents?';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: const Text('You can undo this for a few seconds.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _exitSelection();
    final notifier = ref.read(vaultProvider.notifier);
    final removed = <VaultEntry>[];
    for (final e in docs) {
      final gone = await notifier.deleteEntry(e.id);
      if (gone != null) removed.add(gone);
    }
    if (!mounted || removed.isEmpty) return;
    showAppSnack(
      context,
      removed.length == 1
          ? 'Deleted “${removed.single.rootKey}”'
          : 'Deleted ${removed.length} documents',
      icon: Icons.delete_outline_rounded,
      actionLabel: 'Undo',
      onAction: () async {
        for (final e in removed) {
          await notifier.undoDelete(e);
        }
      },
    );
  }

  /// The overflow's single-document actions (exactly one selected).
  Future<void> _onSelectionMenu(String action, VaultEntry entry) async {
    _exitSelection();
    switch (action) {
      case 'open':
        _openDocument(entry);
      case 'copy':
        await _copyDocument(entry);
      case 'edit':
        _editDocument(entry);
      case 'present':
        await PresentModeScreen.open(context, entry);
      case 'pdf':
        final ready = await _withAttachments([entry]);
        if (mounted) await ExportPdfSheet.show(context, ready.single);
    }
  }

  /// The contextual bar shown over the top while selecting.
  Widget _selectionBar(BuildContext context, VaultState state) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final visible = _visibleDocs(state);
    final docs = _selectedDocs(state);
    final allPicked =
        visible.isNotEmpty && visible.every((e) => _selection!.contains(e.id));
    final allFavorite = docs.isNotEmpty && docs.every((e) => e.isFavorite);
    final single = docs.length == 1 ? docs.single : null;
    const density = VisualDensity.compact;

    PopupMenuItem<String> item(String value, IconData icon, String label) =>
        PopupMenuItem(
          value: value,
          child: ListTile(
            leading: Icon(icon),
            title: Text(label),
            contentPadding: EdgeInsets.zero,
          ),
        );

    return Padding(
      key: const ValueKey('home-selection-bar'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Material(
        color: cs.secondaryContainer,
        elevation: 3,
        shadowColor: cs.shadow.withValues(alpha: 0.3),
        shape: const StadiumBorder(),
        child: SizedBox(
          height: 56,
          child: IconTheme.merge(
            data: IconThemeData(color: cs.onSecondaryContainer),
            child: Row(
              children: [
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Done selecting',
                  visualDensity: density,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _exitSelection,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${docs.length} selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: cs.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: allPicked ? 'Deselect all' : 'Select all',
                  visualDensity: density,
                  icon: Icon(
                    allPicked
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                  ),
                  onPressed: visible.isEmpty
                      ? null
                      : () => _toggleSelectAll(visible),
                ),
                IconButton(
                  tooltip: 'Share',
                  visualDensity: density,
                  icon: const Icon(Icons.share_rounded),
                  onPressed: docs.isEmpty ? null : () => _shareSelected(docs),
                ),
                IconButton(
                  tooltip: allFavorite
                      ? 'Remove from favorites'
                      : 'Add to favorites',
                  visualDensity: density,
                  icon: Icon(
                    allFavorite
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                  ),
                  onPressed: docs.isEmpty
                      ? null
                      : () => _favoriteSelected(docs),
                ),
                IconButton(
                  tooltip: 'Delete',
                  visualDensity: density,
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: docs.isEmpty ? null : () => _deleteSelected(docs),
                ),
                if (single != null)
                  PopupMenuButton<String>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert_rounded),
                    onSelected: (a) => _onSelectionMenu(a, single),
                    itemBuilder: (ctx) => [
                      item('open', LucideIcons.fileText, 'Open'),
                      if (primaryField(single) != null)
                        item('copy', Icons.copy_rounded, 'Copy'),
                      item('edit', Icons.edit_outlined, 'Edit'),
                      item('present', LucideIcons.presentation, 'Present'),
                      item('pdf', LucideIcons.fileDown, 'Export as PDF'),
                    ],
                  )
                else
                  const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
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
        showAppSnack(context, msg, icon: Icons.error_outline_rounded);
      }
      if (prev?.isAppUnlocked != true && next.isAppUnlocked) _resumeLink();
      if (prev?.isAppUnlocked == true && next.isAppUnlocked == false) {
        _autoUnlockAttempted = false;
        _backupDateKnown = false;
        _backupNudgeDismissed = false;
        _searchController.clear();
        _introduced = false;
        _selection = null;
      }
    });

    final selecting = _selecting && state.isAppUnlocked;
    return PopScope(
      // Back ends selecting before it leaves the app.
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitSelection();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scaffold(
            body: SafeArea(
              bottom: false,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      // Unlock only completes once entries are decrypted, so
                      // this is just a fallback for an unlocked-but-still-
                      // loading vault.
                      child:
                          state.isAppUnlocked &&
                              state.isLoading &&
                              state.entries.isEmpty
                          ? const Center(child: LoadingIndicator())
                          : _buildContent(context, state),
                    ),
                  ),
                  // Over the wordmark row while selecting; stays put while
                  // the list scrolls under it.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedSwitcher(
                      duration: VauletoMotion.fast,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, -0.3),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      ),
                      child: selecting
                          ? _selectionBar(context, state)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
            floatingActionButton: state.isAppUnlocked
                ? _buildFabs(state)
                : null,
          ),
          AnimatedSwitcher(
            duration: VauletoMotion.slow,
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
      ),
    );
  }

  /// Add (bottom-right): a large cookie-shaped button with just a plus
  /// (see [AddButton]). It steps aside while selecting; the Scaffold lifts
  /// it above snackbars, and the browser-link badge sits bottom-left, clear
  /// of it.
  Widget _buildFabs(VaultState state) {
    return AnimatedScale(
      scale: _selecting ? 0 : 1,
      duration: VauletoMotion.fast,
      curve: Curves.easeOutCubic,
      child: AddButton(
        key: const ValueKey('home-add-fab'),
        heroTag: 'home-add-fab',
        onPressed: _selecting ? null : _showAddSheet,
      ),
    );
  }

  /// Filter & sort, beside Settings: a funnel, with a
  /// dot while a filter is on. Hidden when there is nothing to filter.
  Widget _filterButton(VaultState state, ColorScheme cs) {
    if (state.entries.isEmpty) return const SizedBox.shrink();
    final filtering = HomeFilters.isActive(state, _expiringOnly.value);
    return IconButton(
      key: const ValueKey('home-filter'),
      tooltip: filtering ? 'Filter & sort · filtered' : 'Filter & sort',
      onPressed: _showFilters,
      icon: Badge(
        isLabelVisible: filtering,
        smallSize: 8,
        backgroundColor: cs.primary,
        child: Icon(LucideIcons.funnel, color: filtering ? cs.primary : null),
      ),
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
              const VauletoAppIcon(size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: VauletoWordmark(height: 24, color: theme.colorScheme.onSurface),
                ),
              ),
              _filterButton(state, cs),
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
      slivers.addAll(_buildNotices(context, state));
      slivers.addAll(_buildBrowse(context, state));
    }

    final empty = state.entries.isEmpty && !searching;
    // Clearance for the 96 dp FAB — only when there is a list to scroll
    // past it.
    if (!empty) {
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 132)));
    }
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: empty ? const NeverScrollableScrollPhysics() : null,
      slivers: slivers,
    );
  }

  // --------------------------------------------------------------- browse

  /// The browse list: the provider's filters, then the local Expiring one.
  List<VaultEntry> _browseDocs(VaultState state) {
    var docs = state.filteredEntries;
    if (HomeFilters.expiringActive(state, _expiringOnly.value)) {
      docs = docs.where(needsAttention).toList()
        ..sort((a, b) => (a.expiresAt ?? 0).compareTo(b.expiresAt ?? 0));
    }
    return docs;
  }

  List<Widget> _buildBrowse(BuildContext context, VaultState state) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final docs = _browseDocs(state);
    final firstShow = !_introduced && docs.isNotEmpty;
    if (docs.isNotEmpty) _introduced = true;

    return [
      if (state.entries.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _buildEmptyState(context),
        )
      else if (docs.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 40, 40, 0),
            child: Column(
              children: [
                Icon(LucideIcons.funnelX, size: 40, color: cs.onSurfaceVariant),
                const SizedBox(height: 12),
                Text(
                  'Nothing matches these filters',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    icon: const Icon(LucideIcons.rotateCcw),
                    label: const Text('Clear filters'),
                    onPressed: _resetFilters,
                  ),
                ),
              ],
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Reveal(
              key: const ValueKey('docs-reveal'),
              animate: firstShow,
              child: _documentGroup(docs, 'docs'),
            ),
          ),
        ),
    ];
  }

  /// Documents as one joined group (Android 16 connected cards): 2 px
  /// apart, big outer corners, small inner ones. Swipe right for Copy /
  /// Share, left for Edit / Delete; a swiped card detaches from its
  /// neighbours exactly as the editor's field cards do.
  ///
  /// The group is a [JoinedCardColumn], which lays out every card (it is a
  /// Column, not a lazy sliver): the detach / rejoin of neighbours and the
  /// fold-in of new cards live in its state, and its tiles are private, so
  /// reusing it is the only way to get the editor's swipe behaviour without
  /// copying its physics. A personal vault holds tens of documents, and each
  /// card is a RepaintBoundary, so laying them all out is cheap.
  ///
  /// While selecting, cards have no swipe actions: a tap picks or un-picks.
  Widget _documentGroup(List<VaultEntry> docs, String id) {
    final cs = Theme.of(context).colorScheme;
    final picked = _selection;
    if (picked != null) {
      return JoinedCardColumn(
        key: ValueKey('$id-$_groupEpoch'),
        color: _cardColor(cs),
        items: [
          for (final e in docs)
            JoinedCardItem(
              key: ValueKey(e.id),
              child: _DocumentCard(
                entry: e,
                selecting: true,
                selected: picked.contains(e.id),
                onOpen: () => _toggleSelected(e),
                onLongPress: () => _toggleSelected(e),
                onMore: () => _showDocumentActions(e),
              ),
            ),
        ],
      );
    }
    return JoinedCardColumn(
      key: ValueKey('$id-$_groupEpoch'),
      color: _cardColor(cs),
      items: [
        for (final e in docs)
          JoinedCardItem(
            key: ValueKey(e.id),
            start: [
              JoinedAction(
                icon: Icons.copy_rounded,
                label: 'Copy',
                onTap: () => _copyDocument(e),
              ),
              JoinedAction(
                icon: Icons.share_rounded,
                label: 'Share',
                onTap: () => _shareDocument(e),
              ),
            ],
            end: [
              JoinedAction(
                icon: Icons.edit_outlined,
                label: 'Edit',
                onTap: () => _editDocument(e),
              ),
              JoinedAction(
                icon: Icons.delete_outline_rounded,
                label: 'Delete',
                background: Color.alphaBlend(
                  cs.error.withValues(alpha: 0.16),
                  cs.surfaceContainerHigh,
                ),
                foreground: cs.error,
                removes: true,
                onTap: () => _deleteWithUndo(e),
              ),
            ],
            child: _DocumentCard(
              entry: e,
              onOpen: () => _openDocument(e),
              onLongPress: () => _startSelection(e),
              onMore: () => _showDocumentActions(e),
            ),
          ),
      ],
    );
  }

  Future<void> _resetFilters() async {
    VauletoMotion.selectionHaptic();
    await HomeFilters.reset(ref.read(vaultProvider.notifier), _expiringOnly);
  }

  void _showFilters() {
    _unfocusThen(
      () => FilterSheet.show(
        context,
        expiringOnly: _expiringOnly,
        onManagePerson: _managePerson,
      ),
    );
  }

  /// Rename or remove a person across all their documents.
  Future<void> _managePerson(String person) async {
    VauletoMotion.mediumHaptic();
    final notifier = ref.read(vaultProvider.notifier);
    final count = ref
        .read(vaultProvider)
        .entries
        .where((e) => e.belongsTo(person))
        .length;
    final docs = count == 1 ? '1 document' : '$count documents';
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: PersonAvatar(name: person, size: 40),
                title: Text(
                  person,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(docs),
              ),
              const Divider(height: 8),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Rename'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: Icon(Icons.person_remove_outlined, color: cs.error),
                title: Text('Remove', style: TextStyle(color: cs.error)),
                subtitle: const Text('Documents are kept, just not assigned'),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || choice == null) return;

    try {
      if (choice == 'rename') {
        final name = await _askPersonName(person);
        if (name == null || name == person) return;
        await notifier.renamePerson(person, name);
      } else if (choice == 'remove') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Remove $person?'),
            content: Text(
              'Their $docs stay in the vault, no longer assigned to anyone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Remove'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        await notifier.removePerson(person);
      }
    } catch (e) {
      if (mounted) _snack('Could not update $person: $e');
    }
  }

  /// New name for [current]; null if cancelled or blank.
  Future<String?> _askPersonName(String current) {
    final others = ref
        .read(vaultProvider)
        .knownPeople
        .where((p) => p.toLowerCase() != current.toLowerCase())
        .toList();
    return showDialog<String>(
      context: context,
      builder: (_) => _PersonNameDialog(current: current, others: others),
    );
  }

  /// The joined cards' fill (the editor's field cards use the same).
  static Color _cardColor(ColorScheme cs) => cs.surfaceContainerHigh;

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

  /// Field matches and matching documents for [query].
  ({List<({VaultEntry entry, DocField field})> fields, List<VaultEntry> docs})
  _searchHits(VaultState state, String query) {
    final q = query.toLowerCase();

    final fieldHits = <({VaultEntry entry, DocField field})>[];
    final docHits = <VaultEntry>[];
    for (final e in state.entries) {
      final titleHit =
          e.rootKey.toLowerCase().contains(q) ||
          (e.person?.toLowerCase().contains(q) ?? false) ||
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
    return (fields: fieldHits, docs: docHits);
  }

  List<Widget> _buildSearchResults(
    BuildContext context,
    VaultState state,
    String query,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (fields: fieldHits, docs: docHits) = _searchHits(state, query);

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
        _sectionHeader(context, 'Fields', icon: LucideIcons.copy),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: math.min(fieldHits.length, 12),
            itemBuilder: (ctx, i) {
              final hit = fieldHits[i];
              // Not swipeable, so a lazy list of rows that each take their
              // place's shape in the joined group.
              return Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : joinedGap),
                child: JoinedSurface(
                  radius: joinedRadius(i, math.min(fieldHits.length, 12)),
                  color: _cardColor(cs),
                  child: ListTile(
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
          sliver: SliverToBoxAdapter(
            child: _documentGroup(docHits, 'search-docs'),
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
            padding: const EdgeInsets.all(24),
            decoration: ShapeDecoration(
              color: cs.primaryContainer,
              shape: PolarBorder.softBurst,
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
            'Scan an ID, bill or certificate. Vauleto reads the text so you can find and copy numbers in a tap — all stored only on this phone.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(LucideIcons.scanLine),
              label: const Text('Scan a document'),
              onPressed: () => _openEditor(startWithScan: true),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: _showAddSheet,
              child: const Text('More ways to add'),
            ),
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
    final vault = ref.watch(vaultProvider);
    return VauletoLockScreen(
      busy: _unlockInFlight || vault.isLoading,
      error: vault.errorMessage,
      onUnlock: () => _promptUnlock(manual: true),
    );
  }
}

/// A document row: preview, name and its main number, inside a joined
/// card (the group supplies the surface and the swipe actions).
/// Tap opens; long-press starts selecting; the ⋮ button shows every action;
/// swipe right to copy/share, left to edit/delete. A person badge sits on
/// the preview. While selecting, a tap picks it: a picked card is tinted and
/// its ⋮ becomes a check circle.
class _DocumentCard extends StatelessWidget {
  final VaultEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onLongPress;
  final VoidCallback onMore;
  final bool selecting;
  final bool selected;

  const _DocumentCard({
    required this.entry,
    required this.onOpen,
    required this.onLongPress,
    required this.onMore,
    this.selecting = false,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final primary = primaryField(entry);

    final trailing = selecting
        ? Padding(
            key: const ValueKey('check'),
            padding: const EdgeInsets.all(10),
            child: AnimatedSwitcher(
              duration: VauletoMotion.fast,
              transitionBuilder: (child, anim) =>
                  ScaleTransition(scale: anim, child: child),
              child: Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                key: ValueKey(selected),
                size: 24,
                color: selected ? cs.primary : cs.onSurfaceVariant,
                semanticLabel: selected ? 'Selected' : 'Not selected',
              ),
            ),
          )
        : IconButton(
            key: const ValueKey('more'),
            tooltip: 'More actions',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              LucideIcons.ellipsisVertical,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
            onPressed: onMore,
          );

    return AnimatedContainer(
      duration: VauletoMotion.fast,
      // Inside the joined surface, so the tint takes the card's shape.
      color: selected ? cs.secondaryContainer : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (!selecting) VauletoMotion.selectionHaptic();
          onOpen();
        },
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  DocumentHero(
                    entry: entry,
                    radius: DocumentHero.cardRadius,
                    child: DocumentThumb(entry: entry),
                  ),
                  if (entry.person != null)
                    Positioned(
                      right: -5,
                      bottom: -5,
                      child: Tooltip(
                        message: entry.person!,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            // Ring in the card colour so it reads as a badge.
                            color: _VaultHomeScreenState._cardColor(cs),
                            shape: BoxShape.circle,
                          ),
                          child: PersonAvatar(name: entry.person!, size: 22),
                        ),
                      ),
                    ),
                ],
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
                        primary.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              AnimatedSwitcher(duration: VauletoMotion.fast, child: trailing),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for a person's new name; pops with the normalized name.
class _PersonNameDialog extends StatefulWidget {
  final String current;

  /// Other people, to warn that the rename merges into one of them.
  final List<String> others;
  const _PersonNameDialog({required this.current, required this.others});

  @override
  State<_PersonNameDialog> createState() => _PersonNameDialogState();
}

class _PersonNameDialogState extends State<_PersonNameDialog> {
  late final _controller = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final name = VaultEntry.normalizePerson(_controller.text);
        final merges =
            name != null &&
            widget.others.any((p) => p.toLowerCase() == name.toLowerCase());
        void submit() {
          if (name != null) Navigator.pop(context, name);
        }

        return AlertDialog(
          title: const Text('Rename person'),
          content: TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: 'Name',
              helperText: merges ? 'Merges with the existing $name' : null,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: name == null ? null : submit,
              child: const Text('Rename'),
            ),
          ],
        );
      },
    );
  }
}

/// Shows [notice] in its slot; when it goes away it shrinks and fades out
/// instead of vanishing.
class _AnimatedNotice extends StatelessWidget {
  final Widget? notice;
  const _AnimatedNotice({required this.notice});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SizeTransition(
          sizeFactor: animation,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
      child: notice == null
          ? const SizedBox(key: ValueKey('notice-none'), width: double.infinity)
          : Padding(
              key: notice!.key,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: notice,
            ),
    );
  }
}

enum _NoticeTone { info, error }

class _Notice extends StatelessWidget {
  final IconData icon;
  final _NoticeTone tone;
  final String text;
  final String action;
  final VoidCallback onAction;
  final VoidCallback? onDismiss;

  const _Notice({
    super.key,
    required this.icon,
    required this.tone,
    required this.text,
    required this.action,
    required this.onAction,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = tone == _NoticeTone.error
        ? cs.errorContainer
        : cs.secondaryContainer;
    final fg = tone == _NoticeTone.error
        ? cs.onErrorContainer
        : cs.onSecondaryContainer;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            Icon(icon, size: 20, color: fg),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: fg),
              ),
            ),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: fg),
              child: Text(action),
            ),
            if (onDismiss != null)
              IconButton(
                tooltip: 'Not now',
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded, size: 18, color: fg),
              ),
          ],
        ),
      ),
    );
  }
}

/// The Add sheet: "Add a document", then Auto (scan a photo or PDF and fill
/// the form) and Manual (blank form) as connected cards. Returns 'auto',
/// 'manual', or null when dismissed.
@visibleForTesting
Future<String?> showAddDocumentSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SettingsSheetTitle('Add a document'),
            const SizedBox(height: 8),
            SettingsGroup(
              children: [
                _AddOptionRow(
                  key: const ValueKey('add-auto'),
                  icon: LucideIcons.scanLine,
                  title: 'Auto',
                  description:
                      'Scan or pick a photo or PDF; the details fill in for you',
                  recommended: true,
                  onTap: () => Navigator.pop(ctx, 'auto'),
                ),
                _AddOptionRow(
                  key: const ValueKey('add-manual'),
                  icon: LucideIcons.pencilLine,
                  title: 'Manual',
                  description: 'Type the details yourself',
                  onTap: () => Navigator.pop(ctx, 'manual'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// One Add option: icon in a tonal rounded square, title (with an optional
/// "Recommended" chip) and a short description.
class _AddOptionRow extends StatelessWidget {
  const _AddOptionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    this.recommended = false,
  });
  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bg = recommended ? cs.primaryContainer : cs.secondaryContainer;
    final fg = recommended ? cs.onPrimaryContainer : cs.onSecondaryContainer;
    return InkWell(
      onTap: () {
        VauletoMotion.selectionHaptic();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              // Auto gets the cookie (the Add button's shape), Manual a
              // clover: each choice is told apart by shape as well as colour.
              decoration: ShapeDecoration(
                color: bg,
                shape: recommended ? PolarBorder.cookie9 : PolarBorder.clover4,
              ),
              child: Icon(icon, size: 22, color: fg),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (recommended) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Recommended',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              LucideIcons.chevronRight,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
