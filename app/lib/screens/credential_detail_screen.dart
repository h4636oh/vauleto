import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../link/link_actions.dart';
import '../services/share_service.dart';
import '../widgets/app_snack.dart';
import '../widgets/document_pages_header.dart';
import '../widgets/field_selection.dart';
import '../widgets/document_widgets.dart';
import '../widgets/export_pdf_sheet.dart';
import '../widgets/motion.dart';
import '../widgets/share_entry_sheet.dart';
import '../widgets/node_tree_view.dart';
import 'entry_editor_screen.dart';
import 'present_mode_screen.dart';
import '../services/temp_files.dart';

/// Items of the detail screen's 3-dot menu.
enum _MenuAction { present, favorite, share, exportPdf, delete }

/// One document: its photos, copyable fields and files.
class CredentialDetailScreen extends ConsumerStatefulWidget {
  final VaultEntry entry;

  const CredentialDetailScreen({super.key, required this.entry});

  static Future<void> open(BuildContext context, {required VaultEntry entry}) {
    return VauletoMotion.push(context, CredentialDetailScreen(entry: entry));
  }

  @override
  ConsumerState<CredentialDetailScreen> createState() => _CredentialDetailScreenState();
}

class _CredentialDetailScreenState extends ConsumerState<CredentialDetailScreen> {
  /// Rows picked by long-press; while any are, a contextual app bar acts on
  /// them.
  final _selection = FieldSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  /// The selected rows among [rows], in screen order.
  List<FieldLeaf> _selected(List<FieldLeaf> rows) => [
    for (final r in rows)
      if (_selection.isSelected(r.id)) r,
  ];

  /// Copies the selection (one row: its value, like a tap; more: "Label:
  /// value" lines) through the sensitive, auto-clearing clipboard.
  Future<void> _copySelected(List<FieldLeaf> rows) async {
    if (rows.isEmpty) return;
    final one = rows.length == 1;
    final label = one ? rows.first.label : '${rows.length} fields';
    await NativeBridge.copySensitiveText(
      label: label.isEmpty ? 'Vauleto' : label,
      text: one ? rows.first.value : fieldLines(rows),
    );
    await VauletoMotion.selectionHaptic();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _selection.clear();
    // Android 13+ confirms clipboard writes itself; say it only before that.
    if (!await NativeBridge.systemConfirmsCopy()) {
      showAppSnackOn(
        messenger,
        'Copied ${label.isEmpty ? 'text' : label} · clears in 30 s',
        icon: Icons.check_rounded,
        duration: const Duration(seconds: 2),
      );
    }
  }

  /// Shares the selection as "Label: value" lines.
  Future<void> _shareSelected(List<FieldLeaf> rows) async {
    if (rows.isEmpty) return;
    final ok = rows.length == 1
        ? await ShareService.shareFieldText(rows.first.label, rows.first.value)
        : await ShareService.shareFieldText('', fieldLines(rows));
    if (!mounted) return;
    if (ok) {
      _selection.clear();
    } else {
      showAppSnack(context, 'Share failed', icon: Icons.error_outline_rounded);
    }
  }

  /// Sends one selected row to the connected browser, which copies it.
  Future<void> _sendSelected(FieldLeaf row) async {
    final sent = await sendToComputer(context, label: row.label, value: row.value);
    if (sent && mounted) _selection.clear();
  }

  /// The contextual app bar shown while rows are selected.
  AppBar _selectionBar(List<FieldLeaf> rows) {
    final cs = Theme.of(context).colorScheme;
    final picked = _selected(rows);
    final allSelected = picked.length == rows.length;
    return AppBar(
      backgroundColor: cs.secondaryContainer,
      foregroundColor: cs.onSecondaryContainer,
      leading: IconButton(
        tooltip: 'Clear selection',
        icon: const Icon(Icons.close_rounded),
        onPressed: _selection.clear,
      ),
      title: Text('${picked.length} selected'),
      actions: [
        IconButton(
          tooltip: 'Select all',
          icon: const Icon(Icons.select_all_rounded),
          onPressed: allSelected
              ? null
              : () {
                  VauletoMotion.selectionHaptic();
                  _selection.selectAll(rows.map((r) => r.id));
                },
        ),
        IconButton(tooltip: 'Copy', icon: const Icon(Icons.copy_rounded), onPressed: () => _copySelected(picked)),
        IconButton(tooltip: 'Share', icon: const Icon(Icons.share_outlined), onPressed: () => _shareSelected(picked)),
        // The browser copies what it is sent, so a second field would only
        // replace the first: one at a time.
        if (picked.length == 1 && canSendToComputer)
          IconButton(
            tooltip: 'Send to computer',
            icon: const Icon(LucideIcons.monitorUp),
            onPressed: () => _sendSelected(picked.first),
          ),
      ],
    );
  }

  /// Opens a PDF in the phone's PDF app.
  Future<void> _openPdf(VaultEntry entry, VaultAttachment attachment) async {
    final raw = attachment.dataBase64;
    try {
      final pure = raw.contains(',') ? raw.split(',').last : raw;
      final bytes = base64Decode(pure);
      final dir = await TempFiles.shareDirectory();
      final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final file = File('${dir.path}/${safe.isEmpty ? 'vauleto' : safe}_${DateTime.now().millisecondsSinceEpoch}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      final ok = await NativeBridge.openExternalFile(path: file.path, mimeType: 'application/pdf');
      if (!ok && mounted) _snack('No PDF viewer found');
    } catch (e) {
      if (mounted) _snack('Could not open PDF: $e');
    }
  }

  void _snack(String text) {
    showAppSnack(context, text, icon: Icons.error_outline_rounded);
  }

  Future<void> _delete(VaultEntry entry) async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text('“${entry.rootKey}” and its files will be removed from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(vaultProvider.notifier);
    Navigator.of(context).pop();
    final removed = await notifier.deleteEntry(entry.id);
    if (removed == null) return;
    showAppSnackOn(
      messenger,
      'Deleted “${entry.rootKey}”',
      icon: Icons.delete_outline_rounded,
      actionLabel: 'Undo',
      onAction: () => notifier.undoDelete(removed),
    );
  }

  Future<void> _onMenu(_MenuAction action, VaultEntry entry) async {
    switch (action) {
      case _MenuAction.present:
        PresentModeScreen.open(context, entry);
      case _MenuAction.favorite:
        ref.read(vaultProvider.notifier).toggleFavorite(entry);
      case _MenuAction.share:
        await ShareEntrySheet.show(context, entry);
      case _MenuAction.exportPdf:
        await _exportPdf(entry);
      case _MenuAction.delete:
        await _delete(entry);
    }
  }

  /// Attachments decrypt in the background after unlock; wait for them so
  /// the PDF (and the picker) include every file.
  Future<void> _exportPdf(VaultEntry entry) async {
    if (!entry.attachmentsLoaded) {
      await ref.read(vaultProvider.notifier).attachmentsReady;
      if (!mounted) return;
      entry = ref.read(vaultProvider).entries.where((e) => e.id == entry.id).firstOrNull ?? entry;
    }
    if (!mounted) return;
    await ExportPdfSheet.show(context, entry);
  }

  @override
  Widget build(BuildContext context) {
    // Follow edits made while this page is open.
    final entries = ref.watch(vaultProvider).entries;
    final entry = entries.where((e) => e.id == widget.entry.id).firstOrNull ?? widget.entry;

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dayFormat = DateFormat.yMMMMd();
    final dateTime = DateFormat.yMMMMd().add_jm();
    final attachments = entry.resolvedAttachments;
    final days = daysUntilExpiry(entry);

    // The Info card's rows; selectable like the fields.
    final info = <(IconData, String, String)>[
      if (entry.person != null) (LucideIcons.user, 'Belongs to', entry.person!),
      if (entry.expiresAt != null)
        (LucideIcons.calendarClock, 'Expires', dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))),
      if (entry.remindAt != null)
        (LucideIcons.bellRing, 'Reminder', dateTime.format(DateTime.fromMillisecondsSinceEpoch(entry.remindAt!))),
      (LucideIcons.calendarPlus, 'Added', dateTime.format(DateTime.fromMillisecondsSinceEpoch(entry.createdAt))),
      (LucideIcons.history, 'Last updated', dateTime.format(DateTime.fromMillisecondsSinceEpoch(entry.updatedAt))),
    ];
    // Every selectable row, in screen order: the fields, then Info.
    final rows = [
      if (!(entry.isMarkdown && entry.payload is ScalarNode)) ...NodeTreeView.leavesOf(entry),
      for (final r in info) FieldLeaf(id: _InfoCard.idOf(r.$2), label: r.$2, value: r.$3),
    ];

    return _selectable(
      Scaffold(
        appBar: _bar(
          rows,
          AppBar(
            // With no scan, the name sits next to the icon in the page instead.
            title: attachments.isEmpty ? null : Text(entry.rootKey, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => VauletoMotion.pushSheet(context, EntryEditorScreen(existingEntry: entry)),
              ),
              PopupMenuButton<_MenuAction>(
                tooltip: 'More',
                onSelected: (action) => _onMenu(action, entry),
                itemBuilder: (ctx) {
                  final error = Theme.of(ctx).colorScheme.error;
                  PopupMenuItem<_MenuAction> item(_MenuAction value, IconData icon, String label, {Color? color}) =>
                      PopupMenuItem(
                        value: value,
                        child: ListTile(
                          leading: Icon(icon, color: color),
                          title: Text(label, style: color == null ? null : TextStyle(color: color)),
                          contentPadding: EdgeInsets.zero,
                        ),
                      );
                  // Add new actions to _MenuAction and here, in menu order.
                  return [
                    item(_MenuAction.present, LucideIcons.presentation, 'Present'),
                    item(
                      _MenuAction.favorite,
                      entry.isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                      entry.isFavorite ? 'Remove from favorites' : 'Add to favorites',
                    ),
                    item(_MenuAction.share, Icons.share_rounded, 'Share'),
                    item(_MenuAction.exportPdf, LucideIcons.fileText, 'Export as PDF'),
                    item(_MenuAction.delete, Icons.delete_outline_rounded, 'Delete', color: error),
                  ];
                },
              ),
            ],
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            if (attachments.isNotEmpty) ...[
              DocumentPagesHeader(entry: entry, onOpenPdf: (pdf) => _openPdf(entry, pdf)),
              const SizedBox(height: 16),
            ] else ...[
              Row(
                children: [
                  DocumentHero(
                    entry: entry,
                    radius: DocumentHero.cardRadius,
                    child: DocumentThumb(entry: entry, size: 56),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      entry.rootKey,
                      key: const ValueKey('detail-title'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (days != null)
              Reveal(
                delay: const Duration(milliseconds: 60),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: (days <= 30 ? cs.errorContainer : cs.secondaryContainer),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.event_rounded, color: days <= 30 ? cs.onErrorContainer : cs.onSecondaryContainer),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${expiryText(days)} · ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: days <= 30 ? cs.onErrorContainer : cs.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (NodeTreeView.countLeaves(entry.payload) > 0) ...[
              _label(context, 'Details', hint: entry.isMarkdown ? null : 'Tap to copy · hold to select'),
              Reveal(
                delay: const Duration(milliseconds: 110),
                child: entry.isMarkdown && entry.payload is ScalarNode
                    ? MarkdownBody(data: (entry.payload as ScalarNode).value)
                    : NodeTreeView(entry: entry),
              ),
              const SizedBox(height: 16),
            ],
            if (entry.tags.isNotEmpty) ...[
              _label(context, 'Tags'),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final t in entry.tags) Chip(label: Text(tagLabel(t)))],
                ),
              ),
              const SizedBox(height: 16),
            ],
            _label(context, 'Info'),
            _InfoCard(rows: info),
          ],
        ),
      ),
    );
  }

  /// Gives the rows the selection, and lets Back end selection mode first.
  Widget _selectable(Widget scaffold) {
    return FieldSelectionScope(
      selection: _selection,
      child: ListenableBuilder(
        listenable: _selection,
        builder: (context, child) => PopScope(
          canPop: !_selection.active,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _selection.clear();
          },
          child: child!,
        ),
        child: scaffold,
      ),
    );
  }

  /// [normal], or the contextual bar for [rows] while any are selected.
  PreferredSizeWidget _bar(List<FieldLeaf> rows, AppBar normal) {
    return PreferredSize(
      preferredSize: normal.preferredSize,
      child: ListenableBuilder(
        listenable: _selection,
        builder: (context, _) => _selection.active ? _selectionBar(rows) : normal,
      ),
    );
  }

  /// A section heading, with an optional quiet hint at its right.
  Widget _label(BuildContext context, String text, {String? hint}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            text,
            style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700),
          ),
          if (hint != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                hint,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Facts about the document (who it belongs to, dates) as label and value
/// rows in one card, the same look as the fields.
class _InfoCard extends StatelessWidget {
  final List<(IconData, String, String)> rows;
  const _InfoCard({required this.rows});

  /// The selection id of the row labelled [label].
  static String idOf(String label) => 'info.$label';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selection = FieldSelectionScope.maybeOf(context);
    final selecting = selection?.active ?? false;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: cs.outlineVariant.withValues(alpha: 0.4),
              ),
            _infoRow(context, rows[i], selection, selecting),
          ],
        ],
      ),
    );
  }

  /// One Info row. Long-press selects it like a field; in selection mode a
  /// tap toggles it. Outside selection mode a tap does nothing.
  Widget _infoRow(BuildContext context, (IconData, String, String) row, FieldSelection? selection, bool selecting) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final id = idOf(row.$2);
    final selected = selecting && selection!.isSelected(id);
    return InkWell(
      onTap: selecting
          ? () {
              VauletoMotion.selectionHaptic();
              selection!.toggle(id);
            }
          : null,
      onLongPress: selection == null
          ? null
          : () {
              if (selection.active) {
                VauletoMotion.selectionHaptic();
                selection.toggle(id);
              } else {
                VauletoMotion.mediumHaptic();
                selection.select(id);
              }
            },
      child: AnimatedContainer(
        duration: VauletoMotion.normal,
        curve: Curves.easeOutCubic,
        color: selected ? cs.secondaryContainer : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(row.$1, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Text(row.$2, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                row.$3,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (selecting) ...[
              const SizedBox(width: 8),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? cs.primary : cs.outline,
                size: 22,
                semanticLabel: selected ? 'Selected' : 'Not selected',
              ),
            ],
          ],
        ),
      ),
    );
  }
}
