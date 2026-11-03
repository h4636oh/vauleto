import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../security/native_bridge.dart';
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

  Future<void> _openPdf(BuildContext context) async {
    try {
      final pureBase64 = imageBase64.contains(',') ? imageBase64.split(',').last : imageBase64;
      final bytes = base64Decode(pureBase64);
      final dir = await getTemporaryDirectory();
      final safeName = title.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final file = File(
        '${dir.path}/${safeName.isEmpty ? 'vaulet' : safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf',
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
            Semantics(
              button: true,
              label: 'Share attachment',
              child: IconButton(
                icon: const Icon(Icons.share_rounded),
                tooltip: 'Share Attachment',
                onPressed: () async {
                  final dummyEntry = VaultEntry(
                    id: 'temp',
                    rootKey: title,
                    payload: const ScalarNode(''),
                    attachedImageBase64: imageBase64,
                    createdAt: 0,
                    updatedAt: 0,
                  );
                  final ok = await ShareService.shareAttachedMedia(dummyEntry);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Could not share attachment')),
                    );
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: Center(
          child: isPdf
              ? Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.picture_as_pdf_rounded,
                        size: 80,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Encrypted PDF',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Open in a PDF app to view the full document.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: const Text('Open PDF'),
                        onPressed: () => _openPdf(context),
                      ),
                    ],
                  ),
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
                          Text('Unable to decode image'),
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
