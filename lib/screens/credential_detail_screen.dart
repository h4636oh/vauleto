import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';
import '../widgets/entry_icon.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/node_tree_view.dart';

class CredentialDetailScreen extends StatelessWidget {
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

  Future<void> _openAttachment(BuildContext context, VaultAttachment attachment) async {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');
    final dayFormat = DateFormat.yMMMd();
    final createdStr = dateFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.createdAt));
    final updatedStr = dateFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.updatedAt));
    final attachments = entry.resolvedAttachments;
    final accent = parseAccentColor(entry.accentColor);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(entryIconData(entry.iconName), color: accent ?? colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(entry.rootKey, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_rounded),
            tooltip: 'Share text',
            onPressed: () async {
              final ok = await ShareService.shareCredentialText(entry);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Share failed')),
                );
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (entry.tags.isNotEmpty || entry.isFavorite || entry.expiresAt != null) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (entry.isFavorite)
                  Chip(
                    avatar: const Icon(Icons.star_rounded, size: 16),
                    label: const Text('Favorite'),
                  ),
                ...entry.tags.map((t) => Chip(label: Text(t))),
                if (entry.expiresAt != null)
                  Chip(
                    avatar: Icon(
                      Icons.event_rounded,
                      size: 16,
                      color: entry.isExpired ? colorScheme.error : null,
                    ),
                    label: Text(
                      entry.isExpired
                          ? 'Expired ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))}'
                          : 'Expires ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))}',
                    ),
                  ),
                if (entry.remindAt != null)
                  Chip(
                    avatar: const Icon(Icons.alarm_rounded, size: 16),
                    label: Text(
                      'Remind ${dayFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.remindAt!))}',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (entry.isMarkdown && entry.payload is ScalarNode)
            MarkdownBody(data: (entry.payload as ScalarNode).value)
          else
            NodeTreeView(
              entry: entry,
              compact: false,
              onPinTarget: onPinTarget,
            ),
          if (attachments.isNotEmpty) ...[
            const SizedBox(height: 16),
            ...attachments.map((attachment) {
              final isPdf = attachment.isPdf;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openAttachment(context, attachment),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Icon(
                            isPdf ? Icons.picture_as_pdf_rounded : Icons.image_outlined,
                            color: isPdf ? colorScheme.error : colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              attachment.name ?? (isPdf ? 'PDF attached' : 'Photo attached'),
                              textAlign: TextAlign.start,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Open',
                            icon: const Icon(Icons.open_in_new_rounded),
                            onPressed: () => _openAttachment(context, attachment),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(height: 20),
          Text(
            'Created $createdStr',
            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
          ),
          const SizedBox(height: 4),
          Text(
            'Updated $updatedStr',
            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
          ),
        ],
      ),
    );
  }
}
