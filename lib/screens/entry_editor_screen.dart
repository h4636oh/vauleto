import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../providers/vault_provider.dart';
import '../services/document_scanner_service.dart';
import '../widgets/document_crop_screen.dart';
import '../services/field_detector.dart';
import '../services/document_pages.dart';
import '../services/tag_matcher.dart';
import '../security/native_bridge.dart';
import '../widgets/image_text_picker.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/joined_cards.dart';
import '../widgets/entry_icon.dart';
import '../widgets/icon_colour_picker.dart';
import '../widgets/media_viewer_dialog.dart';
import '../widgets/document_widgets.dart';
import '../widgets/motion.dart';
import '../widgets/person_picker.dart';
import '../widgets/settings_tiles.dart';

enum _EntryContentMode { simpleText, multiFields }

class EntryEditorScreen extends ConsumerStatefulWidget {
  final VaultEntry? existingEntry;
  final bool isEmbedded;
  final VoidCallback? onSaveSuccess;
  final bool startWithScan;

  /// OCR result shared into the app; reviewed like a fresh scan.
  final ExtractedDocumentResult? initialScan;

  const EntryEditorScreen({
    super.key,
    this.existingEntry,
    this.isEmbedded = false,
    this.onSaveSuccess,
    this.startWithScan = false,
    this.initialScan,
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
  final TextEditingController _tagInput = TextEditingController();
  final FocusNode _tagFocus = FocusNode();
  final List<String> _tags = [];
  final List<_LabeledField> _fields = [];
  final List<VaultAttachment> _attachments = [];
  bool _isScanning = false;
  bool _isFavorite = false;
  bool _isMarkdown = false;

  /// Field label shown on the home card; null = automatic.
  String? _cardField;

  /// Whose document this is; null means the vault owner.
  String? _person;
  String? _accentColor;
  String? _iconName;
  DateTime? _expiresAt;
  DateTime? _remindAt;
  _EntryContentMode _mode = _EntryContentMode.simpleText;

  bool get _isEditing => widget.existingEntry != null;

  /// False while an existing entry's attachments are still being decrypted
  /// after unlock; the form is shown once they are in.
  bool _ready = true;

  /// The document's files could not be decrypted this session. Saving then
  /// leaves the stored files untouched instead of replacing them with none.
  bool _filesUnavailable = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingEntry;
    if (existing != null && !existing.attachmentsLoaded) {
      _ready = false;
      _waitForAttachments(existing);
    } else if (existing != null) {
      _initFrom(existing);
    } else {
      // Documents are mostly label/value pairs; start there.
      _mode = _EntryContentMode.multiFields;
      _fields.add(_LabeledField());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.initialScan != null) {
        await _processScanResult(widget.initialScan!);
      } else if (widget.startWithScan && !_isEditing) {
        _showAddFileSheet();
      }
    });
  }

  /// Waits for the vault to finish loading attachments, then fills the form
  /// from the up-to-date copy of [entry].
  Future<void> _waitForAttachments(VaultEntry entry) async {
    try {
      await ref.read(vaultProvider.notifier).attachmentsReady;
    } catch (_) {
      // Fall through and edit what we have.
    }
    if (!mounted) return;
    final fresh =
        ref
            .read(vaultProvider)
            .entries
            .where((e) => e.id == entry.id)
            .firstOrNull ??
        entry;
    setState(() {
      _initFrom(fresh);
      _filesUnavailable = !fresh.attachmentsLoaded;
      _ready = true;
    });
  }

  void _initFrom(VaultEntry existing) {
    _titleController.text = existing.rootKey;
    _attachments.addAll(existing.resolvedAttachments);
    _isFavorite = existing.isFavorite;
    _isMarkdown = existing.isMarkdown;
    _cardField = existing.cardField;
    _person = existing.person;
    _accentColor = existing.accentColor;
    _iconName = existing.iconName;
    _tags.addAll(existing.tags);
    if (existing.expiresAt != null) {
      _expiresAt = DateTime.fromMillisecondsSinceEpoch(existing.expiresAt!);
    }
    if (existing.remindAt != null) {
      _remindAt = DateTime.fromMillisecondsSinceEpoch(existing.remindAt!);
    }
    _loadPayload(existing.payload);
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
    _tagInput.dispose();
    _tagFocus.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  /// Tags used anywhere in the vault plus the ones on this entry.
  List<String> get _knownTags {
    final seen = <String>{};
    return [
      for (final t in [..._tags, ...ref.read(vaultProvider).allTags])
        if (seen.add(t.toLowerCase())) t,
    ];
  }

  /// Chips plus anything still typed in the tag box.
  List<String> _collectTags() {
    final out = List.of(_tags);
    final known = _knownTags;
    for (final t in _tagInput.text.split(RegExp(r'[,#]+'))) {
      final tag = TagMatcher.correct(t, known);
      if (tag != null &&
          !out.any((x) => x.toLowerCase() == tag.toLowerCase())) {
        out.add(tag);
      }
    }
    return out;
  }

  /// Adds every comma/#-separated tag in [text], snapping each to an
  /// existing tag's spelling when it is the same word or a near-typo.
  void _addTags(String text) {
    final known = _knownTags;
    setState(() {
      for (final t in text.split(RegExp(r'[,#]+'))) {
        final tag = TagMatcher.correct(t, known);
        if (tag != null &&
            !_tags.any((x) => x.toLowerCase() == tag.toLowerCase())) {
          _tags.add(tag);
        }
      }
      _tagInput.clear();
    });
  }

  /// Field label shown on the home card, if [field] can be one.
  String? _cardLabelOf(_LabeledField field) {
    final label = field.key.text.trim();
    return label.isEmpty || field.value.text.trim().isEmpty ? null : label;
  }

  bool _isCardField(_LabeledField field) =>
      _cardField != null && field.key.text.trim() == _cardField;

  void _toggleCardField(_LabeledField field) {
    if (_isCardField(field)) {
      VauletoMotion.selectionHaptic();
      setState(() => _cardField = null);
      return;
    }
    final label = _cardLabelOf(field);
    if (label == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Add a label and value first')),
        );
      return;
    }
    VauletoMotion.selectionHaptic();
    setState(() => _cardField = label);
  }

  /// Fields and note are kept side by side; only the one showing is saved.
  void _setMode(_EntryContentMode mode) {
    if (mode == _mode) return;
    VauletoMotion.selectionHaptic();
    setState(() {
      _mode = mode;
      if (mode == _EntryContentMode.multiFields && _fields.isEmpty) {
        _fields.add(_LabeledField());
      }
    });
  }

  /// Icon for a document type recognised in a scan.
  static const _iconForType = {
    'id': 'id',
    'tax': 'id',
    'licence': 'id',
    'passport': 'passport',
    'vehicle': 'car',
    'bank': 'bank',
    'card': 'card',
    'insurance': 'insurance',
    'health': 'health',
    'education': 'education',
    'receipt': 'receipt',
  };

  void _addLabeledField() {
    VauletoMotion.selectionHaptic();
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

  /// Camera, photos or PDF → crop → read text → review. Reading text is
  /// the default; every review step can be skipped to keep just the file.
  Future<void> _scan(String source, {bool replace = false}) async {
    try {
      ExtractedDocumentResult? result;
      if (source.startsWith('attachment:')) {
        final id = source.substring('attachment:'.length);
        final a = _attachments.where((x) => x.id == id).firstOrNull;
        if (a == null) return;
        setState(() => _isScanning = true);
        result = await DocumentScannerService.recognizeStored([
          a.dataBase64,
        ], a.name ?? 'Scan');
      } else if (source == 'pdf') {
        setState(() => _isScanning = true);
        result = await DocumentScannerService.uploadPdf();
      } else {
        List<Uint8List>? pages;
        if (source == 'camera') {
          final capture = await DocumentScannerService.captureWithCamera();
          if (capture == null || !mounted) return;
          if (capture.cropped) {
            setState(() => _isScanning = true);
            pages = await DocumentScannerService.loadCroppedPages(
              capture.paths,
            );
            for (final path in capture.paths) {
              DocumentScannerService.deleteQuietly(path);
            }
          } else {
            pages = await DocumentCropScreen.show(context, capture.paths);
          }
        } else {
          final paths = await DocumentScannerService.pickPhotos();
          if (paths.isEmpty || !mounted) return;
          pages = await DocumentCropScreen.show(context, paths);
        }
        if (pages == null || pages.isEmpty || !mounted) return;
        setState(() => _isScanning = true);
        final name = pages.length == 1
            ? 'Scan'
            : 'Scan (${pages.length} pages)';
        result = await DocumentScannerService.recognizePages(pages, name);
      }
      if (!mounted || result == null) return;
      setState(() => _isScanning = false);
      await _processScanResult(result, replace: replace);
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

  void _keepScannedFiles(ExtractedDocumentResult result) {
    final now = DateTime.now();
    for (var i = 0; i < result.images.length; i++) {
      final data = result.images[i];
      if (_attachments.any((a) => a.dataBase64 == data)) continue;
      _attachments.add(
        VaultAttachment(
          id: '${now.microsecondsSinceEpoch}_$i',
          dataBase64: data,
          name: result.images.length > 1 ? 'Page ${i + 1}' : result.sourceName,
          createdAt: now.millisecondsSinceEpoch,
        ),
      );
    }
  }

  /// Detect fields and let the user confirm, add more by tapping the page,
  /// or skip to keep only the file.
  ///
  /// With [replace] (scanning again while editing) picked values overwrite
  /// fields that have the same label. The document name, icon and expiry
  /// date are only filled in when the user hasn't set them.
  Future<void> _processScanResult(
    ExtractedDocumentResult result, {
    bool replace = false,
  }) async {
    final detection = FieldDetector.detect(
      result.extractedLines,
      barcodes: result.barcodes,
    );
    final baseName = result.sourceName.replaceAll(RegExp(r'\.[^.]+$'), '');
    final title = _titleController.text.trim();
    final genericTitle = title.isEmpty || title == baseName;

    if (detection.isEmpty && result.extractedLines.isEmpty) {
      setState(() {
        _keepScannedFiles(result);
        if (_titleController.text.trim().isEmpty) {
          _titleController.text = baseName;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No text found. The file is attached.')),
      );
      return;
    }

    final picked = await ImageTextPicker.show(
      context,
      result,
      detected: detection.fields,
    );
    if (!mounted) return;
    final useTitle = genericTitle && detection.suggestedTitle != null;
    setState(() {
      _keepScannedFiles(result);
      if (_titleController.text.trim().isEmpty) {
        _titleController.text = baseName;
      }
    });
    if (picked == null || picked.isEmpty) {
      // Only the file is kept, but it can still be named after what it is.
      if (useTitle || _scanIconFor(detection) != null) {
        setState(() {
          if (useTitle) _titleController.text = detection.suggestedTitle!;
          _iconName = _scanIconFor(detection) ?? _iconName;
        });
      }
      return;
    }
    _applyDetection(
      detection,
      picked,
      result,
      useTitle: useTitle,
      useExpiry: _expiresAt == null,
      replace: replace,
    );
  }

  /// Icon for a recognised document, when the user hasn't chosen one.
  String? _scanIconFor(DetectionResult detection) =>
      _iconName == null && !_isEditing
      ? _iconForType[detection.documentType]
      : null;

  void _applyDetection(
    DetectionResult detection,
    List<DetectedField> fields,
    ExtractedDocumentResult result, {
    required bool useTitle,
    required bool useExpiry,
    bool replace = false,
  }) {
    VauletoMotion.lightHaptic();
    DateTime? expirySet;
    setState(() {
      _keepScannedFiles(result);

      final hasValues =
          _fields.any((f) => f.value.text.trim().isNotEmpty) ||
          _contentController.text.trim().isNotEmpty;
      _iconName = _scanIconFor(detection) ?? _iconName;
      if (!hasValues && !_isEditing) {
        _mode = _EntryContentMode.multiFields;
      } else if (_mode != _EntryContentMode.multiFields) {
        // Notes keep their text; detected fields go below as lines.
        final lines = fields.map((f) => '${f.label}: ${f.value}').join('\n');
        if (lines.isNotEmpty) {
          _contentController.text = [
            _contentController.text.trim(),
            lines,
          ].where((t) => t.isNotEmpty).join('\n');
        }
      }

      if (useTitle && detection.suggestedTitle != null) {
        _titleController.text = detection.suggestedTitle!;
      } else if (_titleController.text.trim().isEmpty) {
        _titleController.text = result.sourceName.replaceAll(
          RegExp(r'\.[^.]+$'),
          '',
        );
      }
      final expiry = fields
          .where((f) => f.kind == FieldKind.expiry && f.date != null)
          .firstOrNull
          ?.date;
      if (useExpiry && expiry != null) {
        final e = expiry;
        _expiresAt = DateTime(e.year, e.month, e.day, 23, 59);
        expirySet = e;
        NativeBridge.requestNotificationPermission();
      }

      if (_mode == _EntryContentMode.multiFields) {
        for (final f in fields) {
          _fillOrAdd(f, replace: replace);
        }
        // Drop rows the user never touched.
        final blanks = _fields
            .where(
              (f) => f.key.text.trim().isEmpty && f.value.text.trim().isEmpty,
            )
            .toList();
        for (final b in blanks) {
          if (_fields.length > 1) {
            _fields.remove(b);
            b.dispose();
          }
        }
      }
    });
    final n = fields.length;
    if (n > 0 && mounted) {
      final added =
          '${replace ? 'Applied' : 'Added'} $n ${n == 1 ? 'field' : 'fields'} from the scan';
      final expiryNote = expirySet == null
          ? ''
          : '\nExpiry date set from scan: ${DateFormat('d MMM y').format(expirySet!)}';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$added$expiryNote')));
    }
  }

  void _fillOrAdd(DetectedField f, {bool replace = false}) {
    bool sameLabel(_LabeledField x, String label) =>
        x.key.text.trim().toLowerCase() == label.toLowerCase();
    final labels = [...f.aliases, f.label].where((l) => l.trim().isNotEmpty);
    for (final label in labels) {
      final slot = _fields
          .where((x) => sameLabel(x, label) && x.value.text.trim().isEmpty)
          .firstOrNull;
      if (slot != null) {
        slot.value.text = f.value;
        return;
      }
    }
    if (replace) {
      for (final label in labels) {
        final slot = _fields.where((x) => sameLabel(x, label)).firstOrNull;
        if (slot != null) {
          slot.value.text = f.value;
          return;
        }
      }
    }
    if (_fields.any((x) => x.value.text.trim() == f.value)) return;
    _fields.add(_LabeledField(keyText: f.label, valueText: f.value));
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
    // Ask once a date matters; Android shows the prompt only if needed.
    NativeBridge.requestNotificationPermission();
  }

  /// The saved choice, or null when it is Auto or its field is gone.
  String? get _effectiveCardField =>
      _mode == _EntryContentMode.multiFields &&
          _cardField != null &&
          _fields.any((f) => _cardLabelOf(f) == _cardField)
      ? _cardField
      : null;

  /// Set while a save is running, so a double tap can't save twice.
  bool _saving = false;

  Future<void> _saveEntry() async {
    if (_saving) return;
    _saving = true;
    try {
      await _saveEntryOnce();
    } finally {
      if (mounted) _saving = false;
    }
  }

  Future<void> _saveEntryOnce() async {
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
    final tags = _collectTags();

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
        cardField: _effectiveCardField,
        person: _person,
        createdAt: now,
        updatedAt: now,
      );
      await ref.read(vaultProvider.notifier).addEntry(newEntry);
    } else {
      final base = widget.existingEntry!;
      final updatedEntry =
          (_filesUnavailable
                  ? base.copyWith(attachmentsLoaded: false)
                  : base.copyWith(
                      attachments: List.of(_attachments),
                      clearAttachments: _attachments.isEmpty,
                    ))
              .copyWith(
                rootKey: rootKey,
                payload: payload,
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
                isMarkdown:
                    _isMarkdown && _mode == _EntryContentMode.simpleText,
                cardField: _effectiveCardField,
                clearCardField: _effectiveCardField == null,
                person: _person,
                clearPerson: _person == null,
                updatedAt: now,
              );
      await ref.read(vaultProvider.notifier).updateEntry(updatedEntry);
    }

    if (!mounted) return;
    await VauletoMotion.mediumHaptic();
    if (!mounted) return;

    if (widget.isEmbedded && widget.onSaveSuccess != null) {
      widget.onSaveSuccess!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  // ------------------------------------------------------------------ UI

  Future<void> _pickIconAndColour() async {
    await VauletoMotion.selectionHaptic();
    if (!mounted) return;
    await IconColourPicker.show(
      context,
      iconName: _iconName,
      accentHex: _accentColor,
      onChanged: (icon, hex) => setState(() {
        _iconName = icon;
        _accentColor = hex;
      }),
    );
  }

  /// Camera / photos / PDF. While editing, fields read from the new file
  /// replace ones with the same label.
  Future<void> _showAddFileSheet() async {
    await VauletoMotion.selectionHaptic();
    if (!mounted) return;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        Widget option(IconData icon, String title, String sub, String value) =>
            SettingsTile(
              key: ValueKey('add-file-$value'),
              leading: Icon(icon, color: cs.primary),
              title: title,
              subtitle: sub,
              onTap: () => Navigator.pop(ctx, value),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SettingsSheetTitle('Add a file'),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: Text(
                      'Fields found in it are filled in for you.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  SettingsGroup(
                    children: [
                      option(
                        Icons.document_scanner_rounded,
                        'Camera',
                        'Scan pages with the camera',
                        'camera',
                      ),
                      option(
                        Icons.photo_library_rounded,
                        'Photo',
                        'Pick from your photos',
                        'photos',
                      ),
                      option(
                        Icons.picture_as_pdf_rounded,
                        'PDF',
                        'Choose a PDF file',
                        'pdf',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (choice != null && mounted) await _scan(choice, replace: _isEditing);
  }

  void _removeField(_LabeledField field) {
    final index = _fields.indexOf(field);
    final keyText = field.key.text;
    final valueText = field.value.text;
    VauletoMotion.selectionHaptic();
    setState(() {
      _fields.remove(field);
      if (_fields.isEmpty) _fields.add(_LabeledField());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
    if (keyText.trim().isEmpty && valueText.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            keyText.trim().isEmpty
                ? 'Field deleted'
                : '${keyText.trim()} deleted',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                final blank =
                    _fields.length == 1 &&
                    _fields.first.key.text.isEmpty &&
                    _fields.first.value.text.isEmpty;
                if (blank) _fields.removeAt(0).dispose();
                _fields.insert(
                  index.clamp(0, _fields.length),
                  _LabeledField(keyText: keyText, valueText: valueText),
                );
              });
            },
          ),
        ),
      );
  }

  void _removeAttachment(VaultAttachment attachment) {
    final index = _attachments.indexOf(attachment);
    VauletoMotion.selectionHaptic();
    setState(() => _attachments.remove(attachment));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('File removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (mounted) {
                setState(
                  () => _attachments.insert(
                    index.clamp(0, _attachments.length),
                    attachment,
                  ),
                );
              }
            },
          ),
        ),
      );
  }

  /// Photos open as one page; PDFs open on their drawn pages.
  Future<void> _openAttachment(VaultAttachment a) async {
    final title = _titleController.text.isEmpty
        ? 'Attachment'
        : _titleController.text;
    if (!a.isPdf) {
      MediaViewerDialog.show(context, imageBase64: a.dataBase64, title: title);
      return;
    }
    int count;
    try {
      count = await DocumentPages.pageCount(a);
    } catch (_) {
      count = 0;
    }
    if (!mounted) return;
    if (count == 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text("Couldn't open this PDF")));
      return;
    }
    // Pages are drawn as they are swiped to, a few at a time.
    MediaViewerDialog.show(
      context,
      pageCount: count,
      loadPage: (i) async => (await DocumentPages.page(a, i))?.bytes,
      cachedPage: (i) => DocumentPages.cachedPage(a, i)?.bytes,
      title: a.name ?? title,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        body: const Center(child: LoadingIndicator()),
      );
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dateFmt = DateFormat.yMMMd();
    final accent = parseAccentColor(_accentColor) ?? cs.primary;
    final isNote = _mode == _EntryContentMode.simpleText;

    final tagSuggestions = ref
        .watch(vaultProvider)
        .allTags
        .where((t) => !_tags.any((x) => x.toLowerCase() == t.toLowerCase()))
        .toList();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          IconButton(
            tooltip: _isFavorite ? 'Remove from favorites' : 'Add to favorites',
            icon: AnimatedSwitcher(
              duration: VauletoMotion.fast,
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: Icon(
                _isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                key: ValueKey(_isFavorite),
                color: _isFavorite ? accent : null,
              ),
            ),
            onPressed: () {
              VauletoMotion.selectionHaptic();
              setState(() => _isFavorite = !_isFavorite);
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 4),
            child: FilledButton.icon(
              onPressed: _isScanning ? null : _saveEntry,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Save'),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          AbsorbPointer(
            absorbing: _isScanning,
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  // Icon + name + type
                  Row(
                    children: [
                      Tooltip(
                        message: 'Change icon and colour',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: _pickIconAndColour,
                          child: AnimatedContainer(
                            duration: VauletoMotion.normal,
                            curve: Curves.easeOutCubic,
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Center(
                                  child: AnimatedSwitcher(
                                    duration: VauletoMotion.normal,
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
                                // Overhangs the corner so it reads on any
                                // accent; the surface ring separates it.
                                Positioned(
                                  right: -4,
                                  bottom: -4,
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: cs.inverseSurface,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: cs.surface,
                                        width: 2,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.edit_rounded,
                                      size: 12,
                                      color: cs.onInverseSurface,
                                    ),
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
                          autofocus: !_isEditing && !widget.startWithScan,
                          textInputAction: TextInputAction.next,
                          textCapitalization: TextCapitalization.sentences,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: joinedFieldDecoration(
                            cs,
                            hintText: 'Name',
                            isDense: null,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                            ),
                          ),
                          validator: (val) =>
                              (val == null || val.trim().isEmpty)
                              ? 'Give it a name'
                              : null,
                        ),
                      ),
                    ],
                  ),

                  // Photos & files
                  _sectionTitle(context, 'Photos & files'),
                  if (_filesUnavailable)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded, color: cs.error),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              "Files couldn't be opened. They stay saved as they are.",
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    SizedBox(
                      height: 96,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        children: [
                          // Add comes first, so it's always in reach.
                          Padding(
                            padding: EdgeInsets.only(
                              right: _attachments.isEmpty ? 0 : 10,
                            ),
                            child: _AddTile(
                              onTap: _showAddFileSheet,
                              label: _attachments.isEmpty
                                  ? 'Scan or add'
                                  : 'Add',
                            ),
                          ),
                          for (final a in _attachments)
                            Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: _AttachmentTile(
                                key: ValueKey(a.id),
                                attachment: a,
                                onRemove: () => _removeAttachment(a),
                                onRescan: _isScanning
                                    ? null
                                    : () => _scan(
                                        'attachment:${a.id}',
                                        replace: true,
                                      ),
                                onOpen: () => _openAttachment(a),
                              ),
                            ),
                        ],
                      ),
                    ),

                  // Details
                  _sectionTitle(context, 'Details'),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<_EntryContentMode>(
                      segments: const [
                        ButtonSegment(
                          value: _EntryContentMode.multiFields,
                          icon: Icon(Icons.view_agenda_outlined),
                          label: Text('Fields'),
                        ),
                        ButtonSegment(
                          value: _EntryContentMode.simpleText,
                          icon: Icon(Icons.notes_rounded),
                          label: Text('Note'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (set) => _setMode(set.first),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AnimatedSize(
                    duration: VauletoMotion.normal,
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
                                textCapitalization:
                                    TextCapitalization.sentences,
                                decoration: _roundedDecoration(
                                  colorScheme: cs,
                                  hintText: _isMarkdown
                                      ? '# Heading\n\nWrite markdown…'
                                      : 'Write anything…',
                                  contentPadding: const EdgeInsets.all(16),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Material(
                                color: cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(16),
                                clipBehavior: Clip.antiAlias,
                                child: SwitchListTile(
                                  secondary: Icon(
                                    LucideIcons.heading,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  title: const Text('Markdown'),
                                  value: _isMarkdown,
                                  onChanged: (v) {
                                    VauletoMotion.selectionHaptic();
                                    setState(() => _isMarkdown = v);
                                  },
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              // Joined cards: a swiped card rounds off
                              // and its neighbours part around it.
                              JoinedCardColumn(
                                items: [
                                  for (final field in _fields)
                                    JoinedCardItem(
                                      key: ObjectKey(field),
                                      start: [
                                        _isCardField(field)
                                            ? JoinedAction(
                                                icon: LucideIcons.pinOff,
                                                label: 'Auto',
                                                background:
                                                    cs.surfaceContainerHighest,
                                                foreground: cs.onSurfaceVariant,
                                                onTap: () =>
                                                    _toggleCardField(field),
                                              )
                                            : JoinedAction(
                                                icon: LucideIcons.pin,
                                                label: 'On card',
                                                background: cs.primaryContainer,
                                                foreground:
                                                    cs.onPrimaryContainer,
                                                onTap: () =>
                                                    _toggleCardField(field),
                                              ),
                                      ],
                                      end: [
                                        JoinedAction(
                                          icon: Icons.delete_outline_rounded,
                                          label: 'Delete',
                                          background: Color.alphaBlend(
                                            cs.error.withValues(alpha: 0.16),
                                            cs.surfaceContainerHigh,
                                          ),
                                          foreground: cs.error,
                                          removes: true,
                                          onTap: () => _removeField(field),
                                        ),
                                      ],
                                      child: _FieldCard(
                                        field: field,
                                        cardField: _cardField,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.tonalIcon(
                                  onPressed: _addLabeledField,
                                  style: FilledButton.styleFrom(
                                    shape: const StadiumBorder(),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                  ),
                                  icon: const Icon(Icons.add_rounded),
                                  label: const Text('Add field'),
                                ),
                              ),
                            ],
                          ),
                  ),

                  // Dates
                  _sectionTitle(context, 'Dates'),
                  _OrganizeGroup(
                    children: [
                      _OrganizeTile(
                        icon: Icons.event_rounded,
                        title: _expiresAt == null
                            ? 'Expiry date'
                            : dateFmt.format(_expiresAt!),
                        subtitle: _expiresAt == null
                            ? null
                            : expiryText(_daysUntil(_expiresAt!)),
                        highlight: _expiresAt != null,
                        onTap: () => _pickDate(isExpiry: true),
                        trailing: _expiresAt == null
                            ? Icon(
                                Icons.chevron_right_rounded,
                                color: cs.onSurfaceVariant,
                              )
                            : TextButton(
                                onPressed: () =>
                                    setState(() => _expiresAt = null),
                                child: const Text('Clear'),
                              ),
                      ),
                      _OrganizeTile(
                        icon: Icons.alarm_rounded,
                        title: _remindAt == null
                            ? 'Reminder'
                            : dateFmt.format(_remindAt!),
                        subtitle: _remindAt == null ? null : 'Reminder at 9:00',
                        highlight: _remindAt != null,
                        onTap: () => _pickDate(isExpiry: false),
                        trailing: _remindAt == null
                            ? Icon(
                                Icons.chevron_right_rounded,
                                color: cs.onSurfaceVariant,
                              )
                            : TextButton(
                                onPressed: () =>
                                    setState(() => _remindAt = null),
                                child: const Text('Clear'),
                              ),
                      ),
                    ],
                  ),

                  // Tags
                  _sectionTitle(context, 'Tags'),
                  _TagsCard(
                    tags: _tags,
                    input: _tagInput,
                    focusNode: _tagFocus,
                    suggestions: tagSuggestions,
                    known: _knownTags,
                    onAdd: _addTags,
                    onRemove: (t) {
                      VauletoMotion.selectionHaptic();
                      setState(() => _tags.remove(t));
                    },
                  ),

                  // Person
                  _sectionTitle(context, 'Belongs to'),
                  PersonPicker(
                    value: _person,
                    known: ref.watch(knownPeopleProvider),
                    onChanged: (p) => setState(() => _person = p),
                  ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_isScanning,
              child: AnimatedOpacity(
                opacity: _isScanning ? 1 : 0,
                duration: VauletoMotion.fast,
                child: ColoredBox(
                  color: cs.surface.withValues(alpha: 0.75),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isScanning)
                          const LoadingIndicator(size: 64, contained: true),
                        const SizedBox(height: 16),
                        Text(
                          'Reading your document…',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _daysUntil(DateTime d) {
    final now = DateTime.now();
    return DateTime(
      d.year,
      d.month,
      d.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;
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
}

class _FieldCard extends StatelessWidget {
  final _LabeledField field;

  /// The explicitly chosen card field label (null = Auto).
  final String? cardField;
  const _FieldCard({required this.field, this.cardField});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: VauletoMotion.normal,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 8),
          child: child,
        ),
      ),
      // The surface and its corners come from the joined group.
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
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
                    decoration: joinedFieldDecoration(cs, hintText: 'Label'),
                  ),
                  TextField(
                    controller: field.value,
                    minLines: 1,
                    maxLines: 4,
                    style: theme.textTheme.bodyLarge,
                    decoration: joinedFieldDecoration(cs, hintText: 'Value'),
                  ),
                ],
              ),
            ),
            // Follows label/value edits without rebuilding the screen.
            ListenableBuilder(
              listenable: Listenable.merge([field.key, field.value]),
              builder: (context, _) {
                final shown =
                    cardField != null &&
                    field.key.text.trim() == cardField &&
                    field.value.text.trim().isNotEmpty;
                return AnimatedSwitcher(
                  duration: VauletoMotion.fast,
                  transitionBuilder: (c, a) =>
                      ScaleTransition(scale: a, child: c),
                  child: shown
                      ? Padding(
                          key: const ValueKey('card'),
                          padding: const EdgeInsets.only(left: 8, top: 4),
                          child: Tooltip(
                            message: 'Shown on card',
                            child: Icon(
                              LucideIcons.pin,
                              size: 16,
                              color: cs.primary,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(key: ValueKey('none')),
                );
              },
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
  final VoidCallback? onRescan;
  const _AttachmentTile({
    super.key,
    required this.attachment,
    required this.onOpen,
    required this.onRemove,
    this.onRescan,
  });

  Widget _cornerButton(
    ColorScheme cs, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // Larger hit area than the visible dot.
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: cs.inverseSurface.withValues(alpha: 0.75),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 14, color: cs.onInverseSurface),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.85, end: 1),
      duration: VauletoMotion.normal,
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
                  onTap: onOpen,
                  child: attachment.isPdf
                      ? _PdfThumb(attachment: attachment)
                      : AttachmentImage(attachment: attachment, height: 96),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: _cornerButton(
                cs,
                icon: Icons.close_rounded,
                tooltip: 'Remove',
                onTap: onRemove,
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              child: _cornerButton(
                cs,
                icon: LucideIcons.scanText,
                tooltip: 'Scan again',
                onTap: onRescan,
              ),
            ),
            if (attachment.isPdf)
              Positioned(
                bottom: 6,
                right: 6,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: cs.errorContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      Icons.picture_as_pdf_rounded,
                      size: 14,
                      color: cs.onErrorContainer,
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

/// First page of a PDF attachment, with the plain PDF tile shown while it
/// is drawn or when no page could be drawn.
class _PdfThumb extends StatefulWidget {
  final VaultAttachment attachment;
  const _PdfThumb({required this.attachment});

  @override
  State<_PdfThumb> createState() => _PdfThumbState();
}

class _PdfThumbState extends State<_PdfThumb> {
  Uint8List? _firstPage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_PdfThumb old) {
    super.didUpdateWidget(old);
    if (old.attachment.id != widget.attachment.id ||
        old.attachment.dataBase64.length !=
            widget.attachment.dataBase64.length) {
      _firstPage = null;
      _load();
    }
  }

  void _load() {
    final a = widget.attachment;
    final cached = DocumentPages.cached(a);
    if (cached != null) {
      _firstPage = cached.isEmpty ? null : cached.first.bytes;
      return;
    }
    DocumentPages.forAttachment(a).then((pages) {
      if (!mounted || widget.attachment.id != a.id || pages.isEmpty) return;
      setState(() => _firstPage = pages.first.bytes);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final page = _firstPage;
    if (page != null) {
      return Container(
        color: Colors.white,
        child: Image.memory(
          page,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 288,
          gaplessPlayback: true,
          errorBuilder: (context, _, _) => _placeholder(context, cs),
        ),
      );
    }
    return _placeholder(context, cs);
  }

  Widget _placeholder(BuildContext context, ColorScheme cs) {
    return Container(
      color: cs.errorContainer,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.picture_as_pdf_rounded, color: cs.onErrorContainer),
          const SizedBox(height: 4),
          Text(
            widget.attachment.name ?? 'PDF',
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: cs.onErrorContainer),
          ),
        ],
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

/// Material 3 Expressive list group: each row its own tile, small gaps,
/// large outer corners and small inner ones.
class _OrganizeGroup extends StatelessWidget {
  final List<Widget> children;
  const _OrganizeGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const outer = Radius.circular(24);
    const inner = Radius.circular(6);
    return Column(
      children: [
        for (var i = 0; i < children.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == children.length - 1 ? 0 : 3),
            child: Material(
              color: cs.surfaceContainerHigh,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.vertical(
                top: i == 0 ? outer : inner,
                bottom: i == children.length - 1 ? outer : inner,
              ),
              child: children[i],
            ),
          ),
      ],
    );
  }
}

class _OrganizeIcon extends StatelessWidget {
  final IconData icon;
  final bool highlight;
  const _OrganizeIcon({required this.icon, this.highlight = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: VauletoMotion.fast,
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: highlight ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        icon,
        size: 20,
        color: highlight ? cs.onPrimaryContainer : cs.onSurfaceVariant,
      ),
    );
  }
}

class _OrganizeTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool highlight;
  final VoidCallback onTap;
  final Widget trailing;
  const _OrganizeTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.highlight = false,
    required this.onTap,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            _OrganizeIcon(icon: icon, highlight: highlight),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _TagOption {
  final String tag;

  /// Offered as a correction of what was typed, not a plain match.
  final bool correction;
  const _TagOption(this.tag, {this.correction = false});
}

/// Current tags as removable chips above a full-width box that autocompletes
/// from tags used elsewhere. Enter, comma or the add button commits; typos
/// of an existing tag snap to its spelling.
class _TagsCard extends StatelessWidget {
  final List<String> tags;
  final TextEditingController input;
  final FocusNode focusNode;

  /// Existing tags not yet on this entry, offered as completions.
  final List<String> suggestions;

  /// Every tag to correct towards (this entry's and the vault's).
  final List<String> known;
  final ValueChanged<String> onAdd;
  final ValueChanged<String> onRemove;
  const _TagsCard({
    required this.tags,
    required this.input,
    required this.focusNode,
    required this.suggestions,
    required this.known,
    required this.onAdd,
    required this.onRemove,
  });

  Iterable<_TagOption> _options(TextEditingValue value) {
    final q = value.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final out = [
      for (final t in TagMatcher.suggestions(q, suggestions)) _TagOption(t),
    ];
    // A misspelling with no plain match: offer the tag it will become.
    final fix = TagMatcher.closest(q, suggestions);
    if (fix != null &&
        fix.toLowerCase() != q &&
        !out.any((o) => o.tag == fix)) {
      out.insert(0, _TagOption(fix, correction: true));
    }
    return out.take(8);
  }

  void _commit() {
    if (input.text.trim().isEmpty) return;
    VauletoMotion.selectionHaptic();
    onAdd(input.text);
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tags.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in tags)
                InputChip(
                  label: Text(t),
                  selected: true,
                  showCheckmark: false,
                  onPressed: () {},
                  onDeleted: () => onRemove(t),
                  deleteButtonTooltipMessage: 'Remove $t',
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        RawAutocomplete<_TagOption>(
          textEditingController: input,
          focusNode: focusNode,
          optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
          displayStringForOption: (o) => o.tag,
          optionsBuilder: _options,
          onSelected: (o) {
            VauletoMotion.selectionHaptic();
            onAdd(o.tag);
            focusNode.requestFocus();
          },
          fieldViewBuilder: (context, controller, node, _) => TextField(
            controller: controller,
            focusNode: node,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (v) {
              if (v.contains(',')) {
                VauletoMotion.selectionHaptic();
                onAdd(v);
              }
            },
            // Commit what was typed (corrected), not the first suggestion.
            onSubmitted: (_) => _commit(),
            // Keep the keyboard up to add several in a row.
            onEditingComplete: () {},
            decoration: InputDecoration(
              hintText: 'Add a tag',
              filled: true,
              fillColor: cs.surfaceContainerHigh,
              prefixIcon: Icon(
                LucideIcons.tag,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
              suffixIcon: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => controller.text.trim().isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Add tag',
                        icon: Icon(Icons.add_rounded, color: cs.primary),
                        onPressed: _commit,
                      ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: border,
              enabledBorder: border,
              focusedBorder: border,
            ),
          ),
          optionsViewBuilder: (context, onSelected, options) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Material(
              elevation: 3,
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  shrinkWrap: true,
                  children: [
                    for (final o in options)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          o.correction
                              ? Icons.spellcheck_rounded
                              : LucideIcons.tag,
                          size: 18,
                          color: o.correction
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                        title: Text(o.correction ? 'Use “${o.tag}”' : o.tag),
                        onTap: () => onSelected(o),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
