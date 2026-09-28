import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/vault_entry.dart';
import '../services/share_service.dart';
import 'media_viewer_dialog.dart';
import 'node_tree_view.dart';
import 'node_selector_dialog.dart';

class CredentialDetailDialog extends StatelessWidget {
  final VaultEntry entry;
  final Function(PinnedTarget target) onPinTarget;

  const CredentialDetailDialog({
    super.key,
    required this.entry,
    required this.onPinTarget,
  });

  static void show(
    BuildContext context, {
    required VaultEntry entry,
    required Function(PinnedTarget target) onPinTarget,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => CredentialDetailDialog(
        entry: entry,
        onPinTarget: onPinTarget,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');

    final createdStr = dateFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.createdAt));
    final updatedStr = dateFormat.format(DateTime.fromMillisecondsSinceEpoch(entry.updatedAt));

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Credential Details',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          entry.rootKey,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.share_rounded),
                    tooltip: 'Share Credential Text',
                    onPressed: () => ShareService.shareCredentialText(entry),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Divider(height: 24),
              // Full Payload Content with values masked by default & icon-only action buttons
              NodeTreeView(
                entry: entry,
                isRevealed: false,
                compact: false,
                onPinTarget: onPinTarget,
              ),
              if (entry.attachedImageBase64 != null) ...[
                const SizedBox(height: 16),
                _buildAttachedMediaPreview(context, entry.attachedImageBase64!, entry.rootKey),
              ],
              const SizedBox(height: 16),
              // Format Copy Actions
              Card(
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Export Structure:',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.code_rounded, size: 16),
                        label: const Text('YAML / JSON'),
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => NodeSelectorDialog(
                              title: entry.rootKey,
                              node: entry.payload,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Metadata Timestamps
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 14, color: colorScheme.outline),
                  const SizedBox(width: 6),
                  Text(
                    'Created: $createdStr',
                    style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.update_rounded, size: 14, color: colorScheme.outline),
                  const SizedBox(width: 6),
                  Text(
                    'Updated: $updatedStr',
                    style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachedMediaPreview(BuildContext context, String imageBase64, String title) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPdf = imageBase64.startsWith('data:application/pdf');

    Widget mediaWidget;
    if (isPdf) {
      mediaWidget = Container(
        height: 80,
        color: colorScheme.surfaceContainerHighest,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.picture_as_pdf_rounded, color: colorScheme.error, size: 36),
            const SizedBox(width: 10),
            Text(
              'Hardware-Encrypted PDF Attached',
              style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );
    } else {
      try {
        final pureBase64 = imageBase64.contains(',') ? imageBase64.split(',').last : imageBase64;
        final bytes = base64Decode(pureBase64);
        mediaWidget = Image.memory(
          bytes,
          height: 140,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (ctx, err, stack) => const Icon(Icons.broken_image_rounded, size: 48),
        );
      } catch (e) {
        mediaWidget = const SizedBox.shrink();
      }
    }

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mediaWidget,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.lock_outlined, size: 14, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Encrypted Photo',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.share_rounded, size: 18),
                      tooltip: 'Share Attachment',
                      onPressed: () => ShareService.shareAttachedMedia(entry),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.fullscreen_rounded, size: 16),
                      label: const Text('View'),
                      onPressed: () {
                        MediaViewerDialog.show(
                          context,
                          imageBase64: imageBase64,
                          title: title,
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
