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
import '../widgets/document_widgets.dart';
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
    } else {
      // Documents are mostly label/value pairs; start there.
      _mode = _EntryContentMode.multiFields;
      _fields.add(_LabeledField());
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
          _fields.add(
            _LabeledField(keyText: label, valueText: child.items.join('\n')),
          );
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
        // Keep what was typed: "Label: value" lines become fields.
        final lines = _contentController.text
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
        _contentController.clear();
        for (final f in _fields) {
          f.dispose();
        }
        _fields.clear();
        _mergeScannedLinesIntoFields(lines);
        if (_fields.isEmpty) _fields.add(_LabeledField());
      } else {
        final text = _fields
            .where((f) => f.value.text.trim().isNotEmpty)
            .map((f) {
              final k = f.key.text.trim();
              final v = f.value.text.trim();
              return k.isEmpty ? v : '$k: $v';
            })
            .join('\n');
        for (final field in _fields) {
          field.dispose();
        }
        _fields.clear();
        if (text.isNotEmpty) _contentController.text = text;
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Clipboard is empty')));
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
      contentPadding:
          contentPadding ??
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
        borderSide: BorderSide(
          color: colorScheme.primary.withValues(alpha: 0.4),
        ),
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
                leading: Icon(
                  Icons.camera_alt_rounded,
                  color: colorScheme.primary,
                ),
                title: const Text('Take photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onCamera();
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.photo_library_rounded,
                  color: colorScheme.primary,
                ),
                title: const Text('Choose photo'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onPhoto();
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.picture_as_pdf_rounded,
                  color: colorScheme.primary,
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

  Future<void> _handleAttach(
    Future<AttachedMediaResult?> Function() attachAction,
  ) async {
    setState(() => _isScanning = true);
    try {
      final result = await attachAction();
      if (!mounted) return;
      if (result == null) {
        setState(() => _isScanning = false);
        return;
      }
      if (_titleController.text.trim().isEmpty) {
        _titleController.text = result.sourceName.replaceAll(
          RegExp(r'\.[^.]+$'),
          '',
        );
      }
      _addAttachment(result.imageBase64, name: result.sourceName);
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

  Future<void> _handleDocumentScan(
    Future<ExtractedDocumentResult?> Function() scanAction,
  ) async {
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
            _titleController.text = selectionResult.sourceName.replaceAll(
              RegExp(r'\.[^.]+$'),
              '',
            );
          }
          if (_mode == _EntryContentMode.multiFields) {
            _mergeScannedLinesIntoFields(selectedLines);
          } else {
            final text = selectedLines.join('\n');
            if (_contentController.text.trim().isEmpty) {
              _contentController.text = text;
            } else {
              _contentController.text =
                  '${_contentController.text.trim()}\n$text';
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
        final blank = _fields
            .where((f) => f.value.text.trim().isEmpty)
            .toList();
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
    final initial = isExpiry
        ? (_expiresAt ?? DateTime.now())
        : (_remindAt ?? DateTime.now());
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

  // ------------------------------------------------------------------ UI

  Future<void> _pickIconAndColour() async {
    await VauletMotion.selectionHaptic();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final theme = Theme.of(ctx);
          final cs = theme.colorScheme;
          final accent = parseAccentColor(_accentColor) ?? cs.primary;
          void update(VoidCallback fn) {
            VauletMotion.selectionHaptic();
            setState(fn);
            setSheet(() {});
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Icon',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    crossAxisCount: 6,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    children: [
                      for (final name in kEntryIconNames)
                        _SelectableTile(
                          selected: (_iconName ?? 'wallet') == name,
                          color: accent,
                          onTap: () => update(() => _iconName = name),
                          child: Icon(entryIconData(name), size: 22),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Colour',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _ColourDot(
                        color: cs.primary,
                        selected: _accentColor == null,
                        onTap: () => update(() => _accentColor = null),
                      ),
                      for (final hex in kEntryAccentPresets)
                        _ColourDot(
                          color: parseAccentColor(hex)!,
                          selected: _accentColor == hex,
                          onTap: () => update(() => _accentColor = hex),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAddFileSheet() async {
    await VauletMotion.selectionHaptic();
    if (!mounted) return;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget tile(IconData icon, String label, String value) => Expanded(
          child: Material(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.pop(ctx, value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Column(
                  children: [
                    Icon(icon, color: cs.primary),
                    const SizedBox(height: 6),
                    Text(label, style: theme.textTheme.labelLarge),
                  ],
                ),
              ),
            ),
          ),
        );
        Widget row(String prefix) => Row(
          children: [
            tile(Icons.camera_alt_rounded, 'Camera', '$prefix:camera'),
            const SizedBox(width: 8),
            tile(Icons.photo_library_rounded, 'Photo', '$prefix:photo'),
            const SizedBox(width: 8),
            tile(Icons.picture_as_pdf_rounded, 'PDF', '$prefix:pdf'),
          ],
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Scan and read text',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'Keeps the file and lets you pick lines to turn into fields',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                row('scan'),
                const SizedBox(height: 20),
                Text(
                  'Only attach',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                row('attach'),
              ],
            ),
          ),
        );
      },
    );
    switch (choice) {
      case 'scan:camera':
        await _handleDocumentScan(DocumentScannerService.takePhoto);
      case 'scan:photo':
        await _handleDocumentScan(DocumentScannerService.uploadPhoto);
      case 'scan:pdf':
        await _handleDocumentScan(DocumentScannerService.uploadPdf);
      case 'attach:camera':
        await _handleAttach(DocumentScannerService.attachCameraPhoto);
      case 'attach:photo':
        await _handleAttach(DocumentScannerService.attachGalleryPhoto);
      case 'attach:pdf':
        await _handleAttach(DocumentScannerService.attachPdf);
    }
  }

  void _removeField(_LabeledField field) {
    VauletMotion.selectionHaptic();
    setState(() {
      _fields.remove(field);
      field.dispose();
      if (_fields.isEmpty) _fields.add(_LabeledField());
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dateFmt = DateFormat.yMMMd();
    final accent = parseAccentColor(_accentColor) ?? cs.primary;
    final isNote = _mode == _EntryContentMode.simpleText;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          _isEditing
              ? 'Edit'
              : (widget.initialTemplate?.label ?? 'New document'),
        ),
        actions: [
          IconButton(
            tooltip: _isFavorite ? 'Remove from favorites' : 'Add to favorites',
            icon: AnimatedSwitcher(
              duration: VauletMotion.fast,
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: Icon(
                _isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                key: ValueKey(_isFavorite),
                color: _isFavorite ? accent : null,
              ),
            ),
            onPressed: () {
              VauletMotion.selectionHaptic();
              setState(() => _isFavorite = !_isFavorite);
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'paste') _pasteFromClipboard();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'paste',
                child: Text('Paste from clipboard'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 4),
            child: FilledButton(
              onPressed: _isScanning ? null : _saveEntry,
              child: const Text('Save'),
            ),
          ),
        ],
        bottom: _isScanning
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: AbsorbPointer(
        absorbing: _isScanning,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              // Icon + name
              Row(
                children: [
                  Tooltip(
                    message: 'Change icon and colour',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: _pickIconAndColour,
                      child: AnimatedContainer(
                        duration: VauletMotion.normal,
                        curve: Curves.easeOutCubic,
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Stack(
                          children: [
                            Center(
                              child: AnimatedSwitcher(
                                duration: VauletMotion.normal,
                                switchInCurve: Curves.easeOutBack,
                                transitionBuilder: (c, a) =>
                                    ScaleTransition(scale: a, child: c),
                                child: Icon(
                                  entryIconData(_iconName),
                                  key: ValueKey(_iconName),
                                  color: accent,
                                  size: 26,
                                ),
                              ),
                            ),
                            Positioned(
                              right: 4,
                              bottom: 4,
                              child: Icon(
                                Icons.expand_more_rounded,
                                size: 14,
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _titleController,
                      autofocus:
                          !_isEditing &&
                          widget.initialTemplate == null &&
                          !widget.startWithScan,
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.sentences,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Document name',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 8),
                      ),
                      validator: (val) => (val == null || val.trim().isEmpty)
                          ? 'Give it a name'
                          : null,
                    ),
                  ),
                ],
              ),

              if (!_isEditing && widget.initialTemplate == null) ...[
                const SizedBox(height: 12),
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
              ],

              // Photos & files
              _sectionTitle(context, 'Photos & files'),
              SizedBox(
                height: 96,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < _attachments.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _AttachmentTile(
                          key: ValueKey(_attachments[i].id),
                          attachment: _attachments[i],
                          onOpen: () => MediaViewerDialog.show(
                            context,
                            imageBase64: _attachments[i].dataBase64,
                            title: _titleController.text.isEmpty
                                ? 'Attachment'
                                : _titleController.text,
                          ),
                          onRemove: () =>
                              setState(() => _attachments.removeAt(i)),
                        ),
                      ),
                    _AddTile(
                      onTap: _showAddFileSheet,
                      label: _attachments.isEmpty ? 'Scan or add' : 'Add',
                    ),
                  ],
                ),
              ),

              // Details
              Row(
                children: [
                  Expanded(child: _sectionTitle(context, 'Details')),
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: SegmentedButton<_EntryContentMode>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(
                          value: _EntryContentMode.multiFields,
                          label: Text('Fields'),
                        ),
                        ButtonSegment(
                          value: _EntryContentMode.simpleText,
                          label: Text('Note'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (set) => _setMode(set.first),
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: VauletMotion.normal,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: isNote
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _contentController,
                            minLines: 5,
                            maxLines: 14,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: _roundedDecoration(
                              colorScheme: cs,
                              hintText: _isMarkdown
                                  ? '# Heading\n\nWrite markdown…'
                                  : 'Write anything…',
                              contentPadding: const EdgeInsets.all(16),
                            ),
                          ),
                          const SizedBox(height: 8),
                          FilterChip(
                            label: const Text('Markdown formatting'),
                            selected: _isMarkdown,
                            onSelected: (v) => setState(() => _isMarkdown = v),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          for (final field in _fields)
                            _FieldCard(
                              key: ValueKey(field),
                              field: field,
                              onRemove: () => _removeField(field),
                            ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _addLabeledField,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add field'),
                            ),
                          ),
                        ],
                      ),
              ),

              // Organize
              _sectionTitle(context, 'Organize'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _dateChip(
                    icon: Icons.event_rounded,
                    emptyLabel: 'Expiry date',
                    value: _expiresAt == null
                        ? null
                        : 'Expires ${dateFmt.format(_expiresAt!)}',
                    onPick: () => _pickDate(isExpiry: true),
                    onClear: () => setState(() => _expiresAt = null),
                  ),
                  _dateChip(
                    icon: Icons.alarm_rounded,
                    emptyLabel: 'Reminder',
                    value: _remindAt == null
                        ? null
                        : 'Remind ${dateFmt.format(_remindAt!)}',
                    onPick: () => _pickDate(isExpiry: false),
                    onClear: () => setState(() => _remindAt = null),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tagsController,
                decoration:
                    _roundedDecoration(
                      colorScheme: cs,
                      hintText: 'Tags, e.g. ids, travel',
                    ).copyWith(
                      prefixIcon: const Icon(Icons.sell_outlined, size: 20),
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _dateChip({
    required IconData icon,
    required String emptyLabel,
    required String? value,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) {
    if (value == null) {
      return ActionChip(
        avatar: Icon(icon, size: 18),
        label: Text(emptyLabel),
        onPressed: onPick,
      );
    }
    return InputChip(
      avatar: Icon(icon, size: 18),
      label: Text(value),
      onPressed: onPick,
      onDeleted: onClear,
    );
  }
}

class _FieldCard extends StatelessWidget {
  final _LabeledField field;
  final VoidCallback onRemove;
  const _FieldCard({super.key, required this.field, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const bare = InputDecoration(
      filled: false,
      isDense: true,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.symmetric(vertical: 4),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: VauletMotion.normal,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 8),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: field.key,
                    textCapitalization: TextCapitalization.sentences,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: cs.primary,
                    ),
                    decoration: bare.copyWith(hintText: 'Label'),
                  ),
                  TextField(
                    controller: field.value,
                    minLines: 1,
                    maxLines: 4,
                    style: theme.textTheme.bodyLarge,
                    decoration: bare.copyWith(hintText: 'Value'),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove field',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentTile extends StatelessWidget {
  final VaultAttachment attachment;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  const _AttachmentTile({
    super.key,
    required this.attachment,
    required this.onOpen,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.85, end: 1),
      duration: VauletMotion.normal,
      curve: Curves.easeOutBack,
      builder: (context, s, child) => Transform.scale(scale: s, child: child),
      child: SizedBox(
        width: 96,
        height: 96,
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: GestureDetector(
                  onTap: attachment.isPdf ? null : onOpen,
                  child: attachment.isPdf
                      ? Container(
                          color: cs.errorContainer,
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.picture_as_pdf_rounded,
                                color: cs.onErrorContainer,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                attachment.name ?? 'PDF',
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: cs.onErrorContainer),
                              ),
                            ],
                          ),
                        )
                      : AttachmentImage(attachment: attachment, height: 96),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onRemove,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  final VoidCallback onTap;
  final String label;
  const _AddTile({required this.onTap, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          width: 96,
          height: 96,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.scanLine, color: cs.onPrimaryContainer),
              const SizedBox(height: 6),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: cs.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectableTile extends StatelessWidget {
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final Widget child;
  const _SelectableTile({
    required this.selected,
    required this.color,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: VauletMotion.fast,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected
            ? color.withValues(alpha: 0.18)
            : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(selected ? 14 : 22),
        border: Border.all(
          color: selected ? color : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: IconTheme(
          data: IconThemeData(color: selected ? color : cs.onSurfaceVariant),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class _ColourDot extends StatelessWidget {
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _ColourDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: VauletMotion.fast,
        curve: Curves.easeOutCubic,
        width: 36,
        height: 36,
        padding: EdgeInsets.all(selected ? 4 : 0),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? color : Colors.transparent,
            width: 2,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: selected
              ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
              : null,
        ),
      ),
    );
  }
}
