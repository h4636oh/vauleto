import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../services/document_scanner_service.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/node_editor_widget.dart';
import '../widgets/ocr_text_selector_dialog.dart';

class EntryEditorScreen extends ConsumerStatefulWidget {
  final VaultEntry? existingEntry;
  final bool isEmbedded;
  final VoidCallback? onSaveSuccess;

  const EntryEditorScreen({
    super.key,
    this.existingEntry,
    this.isEmbedded = false,
    this.onSaveSuccess,
  });

  @override
  ConsumerState<EntryEditorScreen> createState() => _EntryEditorScreenState();
}

class _EntryEditorScreenState extends ConsumerState<EntryEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _rootKeyController = TextEditingController();
  late VaultNode _currentNode;
  String? _attachedImageBase64;
  bool _isScanning = false;

  @override
  void initState() {
    super.initState();
    if (widget.existingEntry != null) {
      _rootKeyController.text = widget.existingEntry!.rootKey;
      _currentNode = widget.existingEntry!.payload;
      _attachedImageBase64 = widget.existingEntry!.attachedImageBase64;
    } else {
      _currentNode = const ScalarNode('');
    }
  }

  void _showScanOptionsModal() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Import Text & Photo / PDF',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Extract text on-device using ML OCR or PDF parsing',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.camera_alt_rounded, color: colorScheme.onPrimaryContainer),
                ),
                title: const Text('Take Photo with Camera'),
                subtitle: const Text('Capture document or card via camera'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _handleDocumentScan(DocumentScannerService.takePhoto);
                },
              ),
              const Divider(height: 12),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.photo_library_rounded, color: colorScheme.onSecondaryContainer),
                ),
                title: const Text('Upload Photo from Gallery'),
                subtitle: const Text('Select an image from device photos'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _handleDocumentScan(DocumentScannerService.uploadPhoto);
                },
              ),
              const Divider(height: 12),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.picture_as_pdf_rounded, color: colorScheme.onTertiaryContainer),
                ),
                title: const Text('Upload PDF Document'),
                subtitle: const Text('Extract text from PDF file pages'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _handleDocumentScan(DocumentScannerService.uploadPdf);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleDocumentScan(Future<ExtractedDocumentResult?> Function() scanAction) async {
    setState(() {
      _isScanning = true;
    });

    try {
      final result = await scanAction();
      if (!mounted) return;

      if (result == null) {
        setState(() {
          _isScanning = false;
        });
        return;
      }

      final selectionResult = await OcrTextSelectorDialog.show(
        context,
        result: result,
      );

      if (!mounted || selectionResult == null) {
        setState(() {
          _isScanning = false;
        });
        return;
      }

      setState(() {
        if (selectionResult.imageBase64 != null) {
          _attachedImageBase64 = selectionResult.imageBase64;
        }

        final selectedLines = selectionResult.selectedLines;
        if (selectedLines.isNotEmpty) {
          // Fill root key if empty
          if (_rootKeyController.text.trim().isEmpty) {
            _rootKeyController.text = selectionResult.sourceName.replaceAll(RegExp(r'\.[^.]+$'), '');
          }

          // Build/Merge extracted lines into structured node payload
          _mergeExtractedLinesIntoNode(selectedLines);
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Document Processing Error: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  void _mergeExtractedLinesIntoNode(List<String> lines) {
    // Attempt to split lines containing colons into key-value map entries
    final Map<String, ChildNode> newMapEntries = {};
    final List<String> listItems = [];

    for (final line in lines) {
      if (line.contains(':')) {
        final parts = line.split(':');
        final k = parts.first.trim();
        final v = parts.sublist(1).join(':').trim();
        if (k.isNotEmpty) {
          newMapEntries[k] = ChildScalarNode(v);
        } else {
          listItems.add(line);
        }
      } else {
        listItems.add(line);
      }
    }

    if (_currentNode is MapNode) {
      final existingEntries = Map<String, ChildNode>.from((_currentNode as MapNode).entries);
      for (final entry in newMapEntries.entries) {
        existingEntries[entry.key] = entry.value;
      }
      if (listItems.isNotEmpty) {
        existingEntries['Extracted Snippets'] = ChildListNode(listItems);
      }
      _currentNode = MapNode(existingEntries);
    } else if (newMapEntries.isNotEmpty) {
      if (listItems.isNotEmpty) {
        newMapEntries['Extracted Snippets'] = ChildListNode(listItems);
      }
      _currentNode = MapNode(newMapEntries);
    } else if (listItems.isNotEmpty) {
      _currentNode = ListNode(listItems);
    }
  }

  void _saveEntry() async {
    if (!_formKey.currentState!.validate()) return;

    if (!_currentNode.isValidDepth) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Schema Validation Error: Max nesting depth cannot exceed 2!'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final rootKey = _rootKeyController.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;

    if (widget.existingEntry == null) {
      final newEntry = VaultEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        rootKey: rootKey,
        payload: _currentNode,
        attachedImageBase64: _attachedImageBase64,
        createdAt: now,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).addEntry(newEntry);
    } else {
      final updatedEntry = widget.existingEntry!.copyWith(
        rootKey: rootKey,
        payload: _currentNode,
        attachedImageBase64: _attachedImageBase64,
        clearAttachedImage: _attachedImageBase64 == null,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).updateEntry(updatedEntry);
    }

    if (mounted) {
      if (widget.isEmbedded && widget.onSaveSuccess != null) {
        widget.onSaveSuccess!();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isEditing = widget.existingEntry != null;

    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: Text(isEditing ? 'Edit Entry' : 'New Vaulet Entry'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.check_rounded),
                  tooltip: 'Save Entry',
                  onPressed: _saveEntry,
                ),
              ],
            ),
      body: _isScanning
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Extracting Text & Processing Document...'),
                ],
              ),
            )
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Top Scan Action Banner Button
                  Card(
                    elevation: 0,
                    color: colorScheme.secondaryContainer.withValues(alpha: 0.4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: colorScheme.secondary.withValues(alpha: 0.3)),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _showScanOptionsModal,
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: colorScheme.primary,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.document_scanner_rounded, color: colorScheme.onPrimary),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Scan Document / Photo / PDF',
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSecondaryContainer,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Take photo, upload image or PDF to extract text & attach media',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSecondaryContainer.withValues(alpha: 0.8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, color: colorScheme.primary),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Attached Image/PDF Preview Card
                  if (_attachedImageBase64 != null) _buildAttachedPreviewCard(context),
                  if (_attachedImageBase64 != null) const SizedBox(height: 16),

                  // Root Key Input Field
                  TextFormField(
                    controller: _rootKeyController,
                    decoration: const InputDecoration(
                      labelText: 'Root Key / Label (Depth 0)',
                      hintText: 'e.g. Identity Documents, Server Keys, Bank Info',
                      prefixIcon: Icon(Icons.label_outline_rounded),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please enter a top-level root key label';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 20),

                  // Structured Node Schema Section
                  Card(
                    color: colorScheme.surfaceContainerHigh,
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Structured Node Schema (Depth 1 & 2)',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          NodeEditorWidget(
                            initialNode: _currentNode,
                            onChanged: (node) {
                              setState(() {
                                _currentNode = node;
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Save Action Button
                  FilledButton.icon(
                    icon: const Icon(Icons.save_rounded),
                    label: Text(isEditing ? 'Update Entry' : 'Save Entry'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: _saveEntry,
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildAttachedPreviewCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final imageBase64 = _attachedImageBase64!;
    final isPdf = imageBase64.startsWith('data:application/pdf');

    Widget mediaWidget;
    if (isPdf) {
      mediaWidget = Container(
        height: 70,
        color: colorScheme.surfaceContainerHighest,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.picture_as_pdf_rounded, color: colorScheme.error, size: 32),
            const SizedBox(width: 8),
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
          height: 120,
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
          Stack(
            children: [
              mediaWidget,
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filledTonal(
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  tooltip: 'Remove Attachment',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    setState(() {
                      _attachedImageBase64 = null;
                    });
                  },
                ),
              ),
            ],
          ),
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
                          'Encrypted Media',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.fullscreen_rounded, size: 16),
                  label: const Text('View Attachment'),
                  onPressed: () {
                    MediaViewerDialog.show(
                      context,
                      imageBase64: _attachedImageBase64!,
                      title: _rootKeyController.text.isEmpty ? 'Attached Media' : _rootKeyController.text,
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(Icons.check_rounded),
            label: Text(widget.existingEntry != null ? 'Update Vaulet Entry' : 'Save Vaulet Entry'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: _saveEntry,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
