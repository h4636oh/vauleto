import 'dart:convert';
import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../services/share_service.dart';

class MediaViewerDialog extends StatelessWidget {
  final String imageBase64;
  final String title;

  const MediaViewerDialog({
    super.key,
    required this.imageBase64,
    required this.title,
  });

  static void show(BuildContext context, {required String imageBase64, required String title}) {
    showDialog(
      context: context,
      builder: (ctx) => MediaViewerDialog(
        imageBase64: imageBase64,
        title: title,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPdf = imageBase64.startsWith('data:application/pdf');
    final pureBase64 = imageBase64.contains(',') ? imageBase64.split(',').last : imageBase64;

    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.share_rounded),
              tooltip: 'Share Attachment',
              onPressed: () {
                final dummyEntry = VaultEntry(
                  id: 'temp',
                  rootKey: title,
                  payload: const ScalarNode(''),
                  attachedImageBase64: imageBase64,
                  createdAt: 0,
                  updatedAt: 0,
                );
                ShareService.shareAttachedMedia(dummyEntry);
              },
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: Center(
          child: isPdf
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.picture_as_pdf_rounded, size: 80, color: Colors.redAccent),
                    const SizedBox(height: 16),
                    Text(
                      'Hardware-Encrypted PDF Document Attached',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'PDF binary data is stored safely in your vault.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                )
              : InteractiveViewer(
                  panEnabled: true,
                  minScale: 0.5,
                  maxScale: 4.0,
                  child: Image.memory(
                    base64Decode(pureBase64),
                    fit: BoxFit.contain,
                    errorBuilder: (ctx, err, stack) => const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.broken_image_rounded, size: 64, color: Colors.grey),
                          SizedBox(height: 8),
                          Text('Unable to decode image payload'),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
