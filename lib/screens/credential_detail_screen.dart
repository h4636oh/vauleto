import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';
import '../widgets/document_widgets.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/node_tree_view.dart';
import 'entry_editor_screen.dart';

/// One document: its photos, copyable fields and files.
class CredentialDetailScreen extends ConsumerStatefulWidget {
  final VaultEntry entry;
  final Future<void> Function(PinnedTarget target) onPinTarget;

  const CredentialDetailScreen({
    super.key,
    required this.entry,
    required this.onPinTarget,
  });

  static Future<void> open(
    BuildContext context, {
    required VaultEntry entry,
    required Future<void> Function(PinnedTarget target) onPinTarget,
  }) {
    return VauletMotion.push(
      context,
      CredentialDetailScreen(entry: entry, onPinTarget: onPinTarget),
    );
  }

  @override
  ConsumerState<CredentialDetailScreen> createState() =>
      _CredentialDetailScreenState();
}

class _CredentialDetailScreenState
    extends ConsumerState<CredentialDetailScreen> {
  int _page = 0;

  Future<void> _openAttachment(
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
    final images = attachments.where((a) => !a.isPdf).toList();
    final days = daysUntilExpiry(entry);

    return Scaffold(
      appBar: AppBar(
        title: Text(entry.rootKey, overflow: TextOverflow.ellipsis),
        actions: [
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
            onPressed: () => VauletMotion.pushSheet(
              context,
              EntryEditorScreen(existingEntry: entry),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'share':
                  final ok = await ShareService.shareCredentialText(entry);
                  if (!ok && mounted) _snack('Share failed');
                case 'share_media':
                  final ok = await ShareService.shareAttachedMedia(entry);
                  if (!ok && mounted) _snack('Could not share attachment');
                case 'delete':
                  await _delete(entry);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'share', child: Text('Share details')),
              if (attachments.isNotEmpty)
                const PopupMenuItem(
                  value: 'share_media',
                  child: Text('Share photo / PDF'),
                ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (images.isNotEmpty) ...[
            Hero(
              tag: 'doc-thumb-${entry.id}',
              flightShuttleBuilder: (ctx, anim, dir, from, to) =>
                  AnimatedBuilder(
                    animation: anim,
                    builder: (ctx, _) => ClipRRect(
                      borderRadius: BorderRadius.circular(14 + 6 * anim.value),
                      child: AttachmentImage(
                        attachment: images.first,
                        height: null,
                      ),
                    ),
                  ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  height: 220,
                  child: PageView.builder(
                    itemCount: images.length,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (ctx, i) => GestureDetector(
                      onTap: () => _openAttachment(entry, images[i]),
                      child: AttachmentImage(
                        attachment: images[i],
                        height: 220,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (images.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < images.length; i++)
                      AnimatedContainer(
                        duration: VauletMotion.fast,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _page ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _page ? cs.primary : cs.outlineVariant,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
          ] else ...[
            Row(
              children: [
                Hero(
                  tag: 'doc-thumb-${entry.id}',
                  child: DocumentThumb(entry: entry, size: 56),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    entry.tags.isEmpty
                        ? 'Document'
                        : entry.tags.map(tagLabel).join(' · '),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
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
            _label(context, 'Details · tap to copy'),
            Reveal(
              delay: const Duration(milliseconds: 110),
              child: entry.isMarkdown && entry.payload is ScalarNode
                  ? MarkdownBody(data: (entry.payload as ScalarNode).value)
                  : NodeTreeView(
                      entry: entry,
                      compact: false,
                      onPinTarget: widget.onPinTarget,
                    ),
            ),
            const SizedBox(height: 16),
          ],
          if (attachments.isNotEmpty) ...[
            _label(context, 'Files'),
            for (final a in attachments)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                color: cs.surfaceContainerLow,
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    a.isPdf
                        ? Icons.picture_as_pdf_rounded
                        : Icons.image_outlined,
                    color: a.isPdf ? cs.error : cs.primary,
                  ),
                  title: Text(a.name ?? (a.isPdf ? 'PDF' : 'Photo')),
                  trailing: const Icon(Icons.open_in_new_rounded),
                  onTap: () => _openAttachment(entry, a),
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
            'Tap a field to copy it. Long-press to share it or add it to Quick copy.',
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
