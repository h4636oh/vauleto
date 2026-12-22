import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../services/document_scanner_service.dart';
import '../services/entry_templates.dart';
import '../widgets/entry_icon.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/motion.dart';
import '../widgets/ocr_text_selector_dialog.dart';

enum _EntryContentMode { simpleText, multiFields }

class EntryEditorScreen extends ConsumerStatefulWidget {
  final VaultEntry? existingEntry;
  final bool isEmbedded;
  final VoidCallback? onSaveSuccess;
  final bool startWithScan;
  final bool startFromClipboard;

  /// Pre-fills fields for a document type picked from the home "Add" sheet.
  final EntryTemplate? initialTemplate;

  const EntryEditorScreen({
    super.key,
    this.existingEntry,
    this.isEmbedded = false,
    this.onSaveSuccess,
    this.startWithScan = false,
    this.startFromClipboard = false,
    this.initialTemplate,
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
  final TextEditingController _tagsController = TextEditingController();
  final List<_LabeledField> _fields = [];
  final List<VaultAttachment> _attachments = [];
  bool _isScanning = false;
  bool _isFavorite = false;
  bool _isMarkdown = false;
  String? _accentColor;
  String? _iconName;
  DateTime? _expiresAt;
  DateTime? _remindAt;
  _EntryContentMode _mode = _EntryContentMode.simpleText;

  bool get _isEditing => widget.existingEntry != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingEntry;
    if (existing != null) {
      _titleController.text = existing.rootKey;
      _attachments.addAll(existing.resolvedAttachments);
      _isFavorite = existing.isFavorite;
      _isMarkdown = existing.isMarkdown;
      _accentColor = existing.accentColor;
      _iconName = existing.iconName;
      _tagsController.text = existing.tags.join(', ');
      if (existing.expiresAt != null) {
        _expiresAt = DateTime.fromMillisecondsSinceEpoch(existing.expiresAt!);
      }
      if (existing.remindAt != null) {
        _remindAt = DateTime.fromMillisecondsSinceEpoch(existing.remindAt!);
      }
      _loadPayload(existing.payload);
    } else if (widget.initialTemplate != null) {
      _applyTemplateFields(widget.initialTemplate!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.startFromClipboard) {
        await _pasteFromClipboard();
      } else if (widget.startWithScan && !_isEditing) {
        _showScanOptionsModal();
      } else if (!_isEditing && existing == null) {
        // Offer templates once when creating blank embedded entries.
      }
    });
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
        final label = key.replaceAll('\u200b', '').trim().isEmpty ? '' : key;
        if (child is ChildScalarNode) {
          _fields.add(_LabeledField(keyText: label, valueText: child.value));
        } else if (child is ChildListNode) {
          _fields.add(_LabeledField(keyText: label, valueText: child.items.join('\n')));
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
    _tagsController.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  List<String> _parseTags() {
    return _tagsController.text
        .split(RegExp(r'[,#]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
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

  void _applyTemplate(EntryTemplate template) {
    VauletMotion.selectionHaptic();
    setState(() => _applyTemplateFields(template));
  }

  void _applyTemplateFields(EntryTemplate template) {
    if (_titleController.text.trim().isEmpty) {
      _titleController.text = template.suggestedTitle;
    }
    _isMarkdown = template.isMarkdown;
    _iconName = template.iconName;
    if (_tagsController.text.trim().isEmpty) {
      _tagsController.text = template.tags.join(', ');
    }
    for (final field in _fields) {
      field.dispose();
    }
    _fields.clear();
    _contentController.clear();
    _loadPayload(template.payload);
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Clipboard is empty')),
        );
      }
      return;
    }
    setState(() {
      if (_titleController.text.trim().isEmpty) {
        _titleController.text = 'Clipboard';
      }
      if (_mode == _EntryContentMode.simpleText) {
        if (_contentController.text.trim().isEmpty) {
          _contentController.text = text;
        } else {
          _contentController.text = '${_contentController.text.trim()}\n$text';
        }
      } else {
        _fields.add(_LabeledField(keyText: 'Note', valueText: text));
      }
    });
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
              Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
              const SizedBox(height: 20),
              ListTile(
                leading: Icon(Icons.camera_alt_rounded, color: colorScheme.primary),
                title: const Text('Take photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onCamera();
                },
              ),
              ListTile(
                leading: Icon(Icons.photo_library_rounded, color: colorScheme.primary),
                title: const Text('Choose photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onPhoto();
                },
              ),
              ListTile(
                leading: Icon(Icons.picture_as_pdf_rounded, color: colorScheme.primary),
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
      subtitle: 'Add a photo or PDF — keep existing attachments',
      onCamera: () => _handleAttach(DocumentScannerService.attachCameraPhoto),
      onPhoto: () => _handleAttach(DocumentScannerService.attachGalleryPhoto),
      onPdf: () => _handleAttach(DocumentScannerService.attachPdf),
    );
  }

  void _addAttachment(String dataBase64, {String? name}) {
    setState(() {
      _attachments.add(
        VaultAttachment(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          dataBase64: dataBase64,
          name: name,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    });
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
      if (_titleController.text.trim().isEmpty) {
        _titleController.text = result.sourceName.replaceAll(RegExp(r'\.[^.]+$'), '');
      }
      _addAttachment(result.imageBase64, name: result.sourceName);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Attach failed: $e'), backgroundColor: Colors.redAccent),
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

      final selectionResult = await OcrTextSelectorDialog.show(context, result: result);
      if (!mounted || selectionResult == null) {
        setState(() => _isScanning = false);
        return;
      }

      setState(() {
        if (selectionResult.imageBase64 != null) {
          _attachments.add(
            VaultAttachment(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              dataBase64: selectionResult.imageBase64!,
              name: selectionResult.sourceName,
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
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
          SnackBar(content: Text('Document error: $e'), backgroundColor: Colors.redAccent),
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
          if (blank.first.key.text.trim().isEmpty) blank.first.key.text = 'Note';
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
      final unlabeled = <String>[];
      for (final field in _fields) {
        final value = field.value.text.trim();
        if (value.isEmpty) continue;
        final key = field.key.text.trim();
        if (key.isEmpty) {
          unlabeled.add(value);
        } else {
          labeled[key] = ChildScalarNode(value);
        }
      }
      if (labeled.isEmpty) {
        if (unlabeled.isEmpty) return const MapNode({});
        if (unlabeled.length == 1) return ScalarNode(unlabeled.first);
        return ListNode(unlabeled);
      }
      var zw = 0;
      for (final value in unlabeled) {
        zw += 1;
        var key = zw == 1 ? '\u200b' : '\u200b$zw';
        while (labeled.containsKey(key)) {
          zw += 1;
          key = '\u200b$zw';
        }
        labeled[key] = ChildScalarNode(value);
      }
      return MapNode(labeled);
    }
    final text = _contentController.text.trim();
    if (text.isEmpty) return const MapNode({});
    return ScalarNode(text);
  }

  Future<void> _pickDate({required bool isExpiry}) async {
    final initial = isExpiry ? (_expiresAt ?? DateTime.now()) : (_remindAt ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isExpiry) {
        _expiresAt = DateTime(picked.year, picked.month, picked.day, 23, 59);
      } else {
        _remindAt = DateTime(picked.year, picked.month, picked.day, 9);
      }
    });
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
    final tags = _parseTags();

    if (widget.existingEntry == null) {
      final newEntry = VaultEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        rootKey: rootKey,
        payload: payload,
        attachments: List.of(_attachments),
        tags: tags,
        isFavorite: _isFavorite,
        expiresAt: _expiresAt?.millisecondsSinceEpoch,
        remindAt: _remindAt?.millisecondsSinceEpoch,
        accentColor: _accentColor,
        iconName: _iconName,
        isMarkdown: _isMarkdown && _mode == _EntryContentMode.simpleText,
        createdAt: now,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).addEntry(newEntry);
    } else {
      final updatedEntry = widget.existingEntry!.copyWith(
        rootKey: rootKey,
        payload: payload,
        attachments: List.of(_attachments),
        clearAttachments: _attachments.isEmpty,
        tags: tags,
        isFavorite: _isFavorite,
        expiresAt: _expiresAt?.millisecondsSinceEpoch,
        clearExpiresAt: _expiresAt == null,
        remindAt: _remindAt?.millisecondsSinceEpoch,
        clearRemindAt: _remindAt == null,
        accentColor: _accentColor,
        clearAccentColor: _accentColor == null,
        iconName: _iconName,
        clearIconName: _iconName == null,
        isMarkdown: _isMarkdown && _mode == _EntryContentMode.simpleText,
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
    final dateFmt = DateFormat.yMMMd();

    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: Text(_isEditing ? 'Edit document' : (widget.initialTemplate?.label ?? 'New document')),
              actions: [
                IconButton(
                  icon: Icon(_isFavorite ? Icons.star_rounded : Icons.star_outline_rounded),
                  tooltip: _isFavorite ? 'Unfavorite' : 'Favorite',
                  onPressed: () => setState(() => _isFavorite = !_isFavorite),
                ),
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
                        if (!_isEditing && widget.initialTemplate == null) ...[
                          Text(
                            'Document type',
                            style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.primary),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 40,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: EntryTemplates.all.length,
                              separatorBuilder: (_, _) => const SizedBox(width: 8),
                              itemBuilder: (ctx, i) {
                                final t = EntryTemplates.all[i];
                                return ActionChip(
                                  avatar: Icon(entryIconData(t.iconName), size: 16),
                                  label: Text(t.label),
                                  onPressed: () => _applyTemplate(t),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: _titleController,
                          autofocus: !_isEditing,
                          textInputAction: TextInputAction.next,
                          scrollPadding: EdgeInsets.zero,
                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                          decoration: _roundedDecoration(colorScheme: colorScheme, hintText: 'Document name'),
                          validator: (val) {
                            if (val == null || val.trim().isEmpty) return 'Name required';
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
                                label: Text('Note'),
                              ),
                              ButtonSegment(
                                value: _EntryContentMode.multiFields,
                                label: Text('Fields'),
                              ),
                            ],
                            selected: {_mode},
                            onSelectionChanged: (set) => _setMode(set.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_mode == _EntryContentMode.simpleText) ...[
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Markdown'),
                            subtitle: const Text('Render formatting when viewing'),
                            value: _isMarkdown,
                            onChanged: (v) => setState(() => _isMarkdown = v),
                          ),
                          TextField(
                            controller: _contentController,
                            minLines: 4,
                            maxLines: 12,
                            scrollPadding: EdgeInsets.zero,
                            decoration: _roundedDecoration(
                              colorScheme: colorScheme,
                              hintText: _isMarkdown ? '# Heading\n\nWrite markdown…' : 'Text to save…',
                              contentPadding: const EdgeInsets.all(16),
                            ),
                          ),
                        ] else ...[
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
                                      scrollPadding: EdgeInsets.zero,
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
                                      scrollPadding: EdgeInsets.zero,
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
                                        if (_fields.isEmpty) _fields.add(_LabeledField());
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
                        const SizedBox(height: 12),
                        TextField(
                          controller: _tagsController,
                          scrollPadding: EdgeInsets.zero,
                          decoration: _roundedDecoration(
                            colorScheme: colorScheme,
                            hintText: 'Tags (comma separated)',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text('Icon', style: theme.textTheme.labelLarge),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: kEntryIconNames.map((name) {
                            final selected = _iconName == name;
                            return ChoiceChip(
                              selected: selected,
                              label: Icon(entryIconData(name), size: 18),
                              onSelected: (_) => setState(() => _iconName = selected ? null : name),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),
                        Text('Accent', style: theme.textTheme.labelLarge),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              selected: _accentColor == null,
                              label: const Text('None'),
                              onSelected: (_) => setState(() => _accentColor = null),
                            ),
                            ...kEntryAccentPresets.map((hex) {
                              final color = parseAccentColor(hex)!;
                              final selected = _accentColor == hex;
                              return ChoiceChip(
                                selected: selected,
                                label: Container(
                                  width: 16,
                                  height: 16,
                                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                                ),
                                onSelected: (_) => setState(() => _accentColor = selected ? null : hex),
                              );
                            }),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_rounded),
                          title: Text(
                            _expiresAt == null ? 'Expiry date' : 'Expires ${dateFmt.format(_expiresAt!)}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_expiresAt != null)
                                IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () => setState(() => _expiresAt = null),
                                ),
                              IconButton(
                                icon: const Icon(Icons.edit_calendar_rounded),
                                onPressed: () => _pickDate(isExpiry: true),
                              ),
                            ],
                          ),
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.alarm_rounded),
                          title: Text(
                            _remindAt == null ? 'Reminder date' : 'Remind ${dateFmt.format(_remindAt!)}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_remindAt != null)
                                IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () => setState(() => _remindAt = null),
                                ),
                              IconButton(
                                icon: const Icon(Icons.edit_calendar_rounded),
                                onPressed: () => _pickDate(isExpiry: false),
                              ),
                            ],
                          ),
                        ),
                        if (widget.isEmbedded)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Favorite'),
                            value: _isFavorite,
                            onChanged: (v) => setState(() => _isFavorite = v),
                          ),
                        if (_attachments.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ..._attachments.asMap().entries.map((e) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _buildAttachedPreviewCard(context, e.key, e.value),
                            );
                          }),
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
                              label: Text(_attachments.isEmpty ? 'Attach' : 'Add attachment'),
                              onPressed: _showAttachOptionsModal,
                            ),
                            ActionChip(
                              avatar: Icon(Icons.content_paste_rounded, size: 18, color: colorScheme.primary),
                              label: const Text('Clipboard'),
                              onPressed: _pasteFromClipboard,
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
                        top: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: Icon(_isEditing ? Icons.check_rounded : Icons.add_rounded),
                          label: Text(_isEditing ? 'Update entry' : 'Create entry'),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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

  Widget _buildAttachedPreviewCard(BuildContext context, int index, VaultAttachment attachment) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final imageBase64 = attachment.dataBase64;
    final isPdf = attachment.isPdf;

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
              attachment.name ?? 'PDF attached',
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
                  onPressed: () => setState(() => _attachments.removeAt(index)),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.lock_outlined, size: 14, color: colorScheme.primary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    isPdf ? 'Encrypted PDF' : 'Encrypted photo',
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.primary),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.fullscreen_rounded, size: 16),
                  label: const Text('View'),
                  onPressed: () {
                    MediaViewerDialog.show(
                      context,
                      imageBase64: imageBase64,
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
