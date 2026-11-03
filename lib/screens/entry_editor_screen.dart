import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../services/document_scanner_service.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/ocr_text_selector_dialog.dart';

enum _EntryContentMode { simpleText, multiFields }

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

class _LabeledField {
  final TextEditingController key;
  final TextEditingController value;

  _LabeledField({String keyText = '', String valueText = ''})
      : key = TextEditingController(text: keyText),
        value = TextEditingController(text: valueText);

  void dispose() {
    key.dispose();
    value.dispose();
  }
}

class _EntryEditorScreenState extends ConsumerState<EntryEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _contentController = TextEditingController();
  final List<_LabeledField> _fields = [];
  String? _attachedImageBase64;
  bool _isScanning = false;
  _EntryContentMode _mode = _EntryContentMode.simpleText;

  bool get _isEditing => widget.existingEntry != null;

  @override
  void initState() {
    super.initState();
    if (widget.existingEntry != null) {
      _titleController.text = widget.existingEntry!.rootKey;
      _attachedImageBase64 = widget.existingEntry!.attachedImageBase64;
      _loadPayload(widget.existingEntry!.payload);
    }
  }

  void _loadPayload(VaultNode node) {
    if (node is ScalarNode) {
      _mode = _EntryContentMode.simpleText;
      _contentController.text = node.value;
    } else if (node is ListNode) {
      _mode = _EntryContentMode.simpleText;
      _contentController.text = node.items.join('\n');
    } else if (node is MapNode) {
      _mode = _EntryContentMode.multiFields;
      node.entries.forEach((key, child) {
        if (child is ChildScalarNode) {
          _fields.add(_LabeledField(keyText: key, valueText: child.value));
        } else if (child is ChildListNode) {
          _fields.add(_LabeledField(keyText: key, valueText: child.items.join('\n')));
        }
      });
      if (_fields.isEmpty) {
        _fields.add(_LabeledField());
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _setMode(_EntryContentMode mode) {
    if (mode == _mode) return;
    VauletMotion.selectionHaptic();
    setState(() {
      _mode = mode;
      if (mode == _EntryContentMode.multiFields) {
        _contentController.clear();
        if (_fields.isEmpty) {
          _fields.add(_LabeledField());
        }
      } else {
        for (final field in _fields) {
          field.dispose();
        }
        _fields.clear();
      }
    });
  }

  void _addLabeledField() {
    VauletMotion.selectionHaptic();
    setState(() => _fields.add(_LabeledField()));
  }

  InputDecoration _roundedDecoration({
    required ColorScheme colorScheme,
    String? hintText,
    EdgeInsetsGeometry? contentPadding,
  }) {
    return InputDecoration(
      hintText: hintText,
      filled: true,
      fillColor: colorScheme.surfaceContainerHigh,
      alignLabelWithHint: true,
      contentPadding: contentPadding ??
          const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colorScheme.primary.withValues(alpha: 0.4)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colorScheme.error),
      ),
    );
  }

  void _showMediaSheet({
    required String title,
    required String subtitle,
    required void Function() onCamera,
    required void Function() onPhoto,
    required void Function() onPdf,
  }) {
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
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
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
                title: const Text('Take photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onCamera();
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
                title: const Text('Choose photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onPhoto();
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
                title: const Text('Choose PDF'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onPdf();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showScanOptionsModal() {
    _showMediaSheet(
      title: 'Scan text',
      subtitle: 'Pull text from a photo or PDF into this entry',
      onCamera: () => _handleDocumentScan(DocumentScannerService.takePhoto),
      onPhoto: () => _handleDocumentScan(DocumentScannerService.uploadPhoto),
      onPdf: () => _handleDocumentScan(DocumentScannerService.uploadPdf),
    );
  }

  void _showAttachOptionsModal() {
    _showMediaSheet(
      title: 'Attach file',
      subtitle: 'Store a photo or PDF for later — no text extraction',
      onCamera: () => _handleAttach(DocumentScannerService.attachCameraPhoto),
      onPhoto: () => _handleAttach(DocumentScannerService.attachGalleryPhoto),
      onPdf: () => _handleAttach(DocumentScannerService.attachPdf),
    );
  }

  Future<void> _handleAttach(Future<AttachedMediaResult?> Function() attachAction) async {
    setState(() => _isScanning = true);
    try {
      final result = await attachAction();
      if (!mounted) return;
      if (result == null) {
        setState(() => _isScanning = false);
        return;
      }
      setState(() {
        _attachedImageBase64 = result.imageBase64;
        if (_titleController.text.trim().isEmpty) {
          _titleController.text = result.sourceName.replaceAll(RegExp(r'\.[^.]+$'), '');
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Attach failed: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _handleDocumentScan(Future<ExtractedDocumentResult?> Function() scanAction) async {
    setState(() => _isScanning = true);

    try {
      final result = await scanAction();
      if (!mounted) return;

      if (result == null) {
        setState(() => _isScanning = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cancelled or nothing found')),
        );
        return;
      }

      final selectionResult = await OcrTextSelectorDialog.show(
        context,
        result: result,
      );

      if (!mounted || selectionResult == null) {
        setState(() => _isScanning = false);
        return;
      }

      setState(() {
        if (selectionResult.imageBase64 != null) {
          _attachedImageBase64 = selectionResult.imageBase64;
        }

        final selectedLines = selectionResult.selectedLines;
        if (selectedLines.isNotEmpty) {
          if (_titleController.text.trim().isEmpty) {
            _titleController.text =
                selectionResult.sourceName.replaceAll(RegExp(r'\.[^.]+$'), '');
          }

          if (_mode == _EntryContentMode.multiFields) {
            _mergeScannedLinesIntoFields(selectedLines);
          } else {
            final text = selectedLines.join('\n');
            if (_contentController.text.trim().isEmpty) {
              _contentController.text = text;
            } else {
              _contentController.text = '${_contentController.text.trim()}\n$text';
            }
          }
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Document error: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  void _mergeScannedLinesIntoFields(List<String> lines) {
    for (final line in lines) {
      if (line.contains(':')) {
        final parts = line.split(':');
        final k = parts.first.trim();
        final v = parts.sublist(1).join(':').trim();
        if (k.isEmpty) continue;
        final existing = _fields.where((f) => f.key.text.trim() == k).toList();
        if (existing.isNotEmpty) {
          existing.first.value.text = v;
        } else {
          _fields.add(_LabeledField(keyText: k, valueText: v));
        }
      } else {
        final blank = _fields.where((f) => f.value.text.trim().isEmpty).toList();
        if (blank.isNotEmpty) {
          if (blank.first.key.text.trim().isEmpty) {
            blank.first.key.text = 'Note';
          }
          blank.first.value.text = line;
        } else {
          _fields.add(_LabeledField(keyText: 'Note', valueText: line));
        }
      }
    }
  }

  VaultNode _buildPayload() {
    if (_mode == _EntryContentMode.multiFields) {
      final labeled = <String, ChildNode>{};
      for (final field in _fields) {
        final key = field.key.text.trim();
        final value = field.value.text.trim();
        if (key.isEmpty || value.isEmpty) continue;
        labeled[key] = ChildScalarNode(value);
      }
      return MapNode(labeled);
    }
    return ScalarNode(_contentController.text.trim());
  }

  Future<void> _saveEntry() async {
    if (!_formKey.currentState!.validate()) return;

    final payload = _buildPayload();
    if (!payload.isValidDepth) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Too nested — keep structure within 2 levels'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final rootKey = _titleController.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;

    if (widget.existingEntry == null) {
      final newEntry = VaultEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        rootKey: rootKey,
        payload: payload,
        attachedImageBase64: _attachedImageBase64,
        createdAt: now,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).addEntry(newEntry);
    } else {
      final updatedEntry = widget.existingEntry!.copyWith(
        rootKey: rootKey,
        payload: payload,
        attachedImageBase64: _attachedImageBase64,
        clearAttachedImage: _attachedImageBase64 == null,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).updateEntry(updatedEntry);
    }

    if (!mounted) return;
    await VauletMotion.mediumHaptic();
    if (!mounted) return;

    if (widget.isEmbedded && widget.onSaveSuccess != null) {
      widget.onSaveSuccess!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: Text(_isEditing ? 'Edit' : 'New'),
              actions: [
                IconButton(
                  icon: Icon(_isEditing ? Icons.check_rounded : Icons.add_rounded),
                  tooltip: _isEditing ? 'Update entry' : 'Create entry',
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
                  Text('Working…'),
                ],
              ),
            )
          : Form(
              key: _formKey,
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      children: [
                        TextFormField(
                          controller: _titleController,
                          autofocus: !_isEditing,
                          textInputAction: TextInputAction.next,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          decoration: _roundedDecoration(
                            colorScheme: colorScheme,
                            hintText: 'Name',
                          ),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) {
                              return 'Name required';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),

                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<_EntryContentMode>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: _EntryContentMode.simpleText,
                                label: Text('Simple text'),
                              ),
                              ButtonSegment(
                                value: _EntryContentMode.multiFields,
                                label: Text('Multi fields'),
                              ),
                            ],
                            selected: {_mode},
                            onSelectionChanged: (set) => _setMode(set.first),
                          ),
                        ),
                        const SizedBox(height: 12),

                        if (_mode == _EntryContentMode.simpleText)
                          TextField(
                            controller: _contentController,
                            minLines: 4,
                            maxLines: 12,
                            decoration: _roundedDecoration(
                              colorScheme: colorScheme,
                              hintText: 'Text to save…',
                              contentPadding: const EdgeInsets.all(16),
                            ),
                          )
                        else ...[
                          ..._fields.asMap().entries.map((e) {
                            final idx = e.key;
                            final field = e.value;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: field.key,
                                      decoration: _roundedDecoration(
                                        colorScheme: colorScheme,
                                        hintText: 'Label',
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 3,
                                    child: TextField(
                                      controller: field.value,
                                      decoration: _roundedDecoration(
                                        colorScheme: colorScheme,
                                        hintText: 'Value',
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove',
                                    icon: const Icon(Icons.close_rounded, size: 20),
                                    onPressed: () {
                                      setState(() {
                                        _fields.removeAt(idx).dispose();
                                        if (_fields.isEmpty) {
                                          _fields.add(_LabeledField());
                                        }
                                      });
                                    },
                                  ),
                                ],
                              ),
                            );
                          }),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _addLabeledField,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add field'),
                            ),
                          ),
                        ],

                        if (_attachedImageBase64 != null) ...[
                          const SizedBox(height: 12),
                          _buildAttachedPreviewCard(context),
                        ],

                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ActionChip(
                              avatar: Icon(LucideIcons.scanLine, size: 18, color: colorScheme.primary),
                              label: const Text('Scan'),
                              onPressed: _showScanOptionsModal,
                            ),
                            ActionChip(
                              avatar: Icon(LucideIcons.paperclip, size: 18, color: colorScheme.primary),
                              label: Text(_attachedImageBase64 == null ? 'Attach' : 'Replace'),
                              onPressed: _showAttachOptionsModal,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      border: Border(
                        top: BorderSide(
                          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: Icon(
                            _isEditing ? Icons.check_rounded : Icons.add_rounded,
                          ),
                          label: Text(_isEditing ? 'Update entry' : 'Create entry'),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: _saveEntry,
                        ),
                      ),
                    ),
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
              'PDF attached',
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
                  tooltip: 'Remove',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => setState(() => _attachedImageBase64 = null),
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
                          isPdf ? 'Encrypted PDF' : 'Encrypted photo',
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.start,
                          style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary),
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.fullscreen_rounded, size: 16),
                  label: const Text('View'),
                  onPressed: () {
                    MediaViewerDialog.show(
                      context,
                      imageBase64: _attachedImageBase64!,
                      title: _titleController.text.isEmpty ? 'Attachment' : _titleController.text,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
