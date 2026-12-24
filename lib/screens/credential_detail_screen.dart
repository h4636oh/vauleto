import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../widgets/document_pages_header.dart';
import '../widgets/document_widgets.dart';
import '../widgets/export_pdf_sheet.dart';
import '../widgets/motion.dart';
import '../widgets/share_entry_sheet.dart';
import '../widgets/node_tree_view.dart';
import 'entry_editor_screen.dart';
import 'present_mode_screen.dart';

/// Items of the detail screen's 3-dot menu.
enum _MenuAction { share, exportPdf, delete }

/// One document: its photos, copyable fields and files.
class CredentialDetailScreen extends ConsumerStatefulWidget {
  final VaultEntry entry;

  const CredentialDetailScreen({super.key, required this.entry});

  static Future<void> open(BuildContext context, {required VaultEntry entry}) {
    return VauletoMotion.push(context, CredentialDetailScreen(entry: entry));
  }

  @override
  ConsumerState<CredentialDetailScreen> createState() =>
      _CredentialDetailScreenState();
}

class _CredentialDetailScreenState
    extends ConsumerState<CredentialDetailScreen> {
  /// Opens a PDF in the phone's PDF app.
  Future<void> _openPdf(VaultEntry entry, VaultAttachment attachment) async {
    final raw = attachment.dataBase64;
    try {
      final pure = raw.contains(',') ? raw.split(',').last : raw;
      final bytes = base64Decode(pure);
      final dir = await getTemporaryDirectory();
      final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final file = File(
        '${dir.path}/${safe.isEmpty ? 'vauleto' : safe}_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await file.writeAsBytes(bytes, flush: true);
      final ok = await NativeBridge.openExternalFile(
        path: file.path,
        mimeType: 'application/pdf',
      );
      if (!ok && mounted) _snack('No PDF viewer found');
    } catch (e) {
      if (mounted) _snack('Could not open PDF: $e');
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _delete(VaultEntry entry) async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text(
          '“${entry.rootKey}” and its files will be removed from this phone.',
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
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(vaultProvider.notifier);
    Navigator.of(context).pop();
    final removed = await notifier.deleteEntry(entry.id);
    if (removed == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted “${entry.rootKey}”'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => notifier.undoDelete(removed),
          ),
        ),
      );
  }

  Future<void> _onMenu(_MenuAction action, VaultEntry entry) async {
    switch (action) {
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
    final entry =
        entries.where((e) => e.id == widget.entry.id).firstOrNull ??
        widget.entry;

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dayFormat = DateFormat.yMMMd();
    final attachments = entry.resolvedAttachments;
    final days = daysUntilExpiry(entry);

    return Scaffold(
      appBar: AppBar(
        title: Text(entry.rootKey, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Present',
            icon: const Icon(LucideIcons.presentation),
            onPressed: () => PresentModeScreen.open(context, entry),
          ),
          IconButton(
            tooltip: entry.isFavorite
                ? 'Remove from favorites'
                : 'Add to favorites',
            icon: Icon(
              entry.isFavorite
                  ? Icons.star_rounded
                  : Icons.star_outline_rounded,
            ),
            onPressed: () =>
                ref.read(vaultProvider.notifier).toggleFavorite(entry),
          ),
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => VauletoMotion.pushSheet(
              context,
              EntryEditorScreen(existingEntry: entry),
            ),
          ),
          PopupMenuButton<_MenuAction>(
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
                item(_MenuAction.share, Icons.share_rounded, 'Share'),
                item(_MenuAction.exportPdf, LucideIcons.fileText, 'Export as PDF'),
                item(_MenuAction.delete, Icons.delete_outline_rounded, 'Delete', color: error),
              ];
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (attachments.isNotEmpty) ...[
            DocumentPagesHeader(
              entry: entry,
              onOpenPdf: (pdf) => _openPdf(entry, pdf),
            ),
            const SizedBox(height: 16),
          ] else ...[
            Row(
              children: [
                Hero(
                  tag: 'doc-thumb-${entry.id}',
                  child: DocumentThumb(entry: entry, size: 56),
                ),
                if (entry.tags.isNotEmpty) ...[
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      entry.tags.map(tagLabel).join(' · '),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
          ],
          if (days != null)
            Reveal(
              delay: const Duration(milliseconds: 60),
              child: Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: (days <= 30
                      ? cs.errorContainer
                      : cs.secondaryContainer),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_rounded,
                      color: days <= 30
                          ? cs.onErrorContainer
                          : cs.onSecondaryContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${expiryText(days)} · ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: days <= 30
                              ? cs.onErrorContainer
                              : cs.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (NodeTreeView.countLeaves(entry.payload) > 0) ...[
            _label(context, 'Details'),
            Reveal(
              delay: const Duration(milliseconds: 110),
              child: entry.isMarkdown && entry.payload is ScalarNode
                  ? MarkdownBody(data: (entry.payload as ScalarNode).value)
                  : NodeTreeView(
                      entry: entry,
                      compact: false,
                    ),
            ),
            const SizedBox(height: 16),
          ],
          if (entry.tags.isNotEmpty || entry.remindAt != null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ...entry.tags.map((t) => Chip(label: Text(tagLabel(t)))),
                if (entry.remindAt != null)
                  Chip(
                    avatar: const Icon(Icons.alarm_rounded, size: 16),
                    label: Text(
                      'Remind ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.remindAt!))}',
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 16),
          Text(
            'Added ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.createdAt))} · '
            'updated ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.updatedAt))}',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
          ),
          const SizedBox(height: 4),
          Text(
            'Long-press a field to share it.',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
          ),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 4),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
