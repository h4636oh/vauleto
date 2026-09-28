import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/document_scanner_service.dart';

class OcrSelectionResult {
  final List<String> selectedLines;
  final String? imageBase64;
  final String sourceName;
  final bool isPdf;

  OcrSelectionResult({
    required this.selectedLines,
    this.imageBase64,
    required this.sourceName,
    this.isPdf = false,
  });
}

class OcrTextSelectorScreen extends StatefulWidget {
  final ExtractedDocumentResult result;

  const OcrTextSelectorScreen({
    super.key,
    required this.result,
  });

  /// Static launcher method that pushes full-page route and returns user selection result
  static Future<OcrSelectionResult?> show(
    BuildContext context, {
    required ExtractedDocumentResult result,
  }) {
    return Navigator.of(context).push<OcrSelectionResult>(
      MaterialPageRoute(
        builder: (ctx) => OcrTextSelectorScreen(result: result),
        fullscreenDialog: true,
      ),
    );
  }

  @override
  State<OcrTextSelectorScreen> createState() => _OcrTextSelectorScreenState();
}

class _OcrTextSelectorScreenState extends State<OcrTextSelectorScreen> {
  late List<bool> _selected;
  late List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    // Default: all extracted lines are initially selected for user convenience
    _selected = List.filled(widget.result.extractedLines.length, true);
    _controllers = widget.result.extractedLines
        .map((line) => TextEditingController(text: line))
        .toList();
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _toggleSelectAll(bool select) {
    setState(() {
      for (int i = 0; i < _selected.length; i++) {
        _selected[i] = select;
      }
    });
  }

  void _confirmSelection() {
    final List<String> chosenLines = [];
    for (int i = 0; i < _selected.length; i++) {
      if (_selected[i]) {
        final text = _controllers[i].text.trim();
        if (text.isNotEmpty) {
          chosenLines.add(text);
        }
      }
    }

    Navigator.of(context).pop(
      OcrSelectionResult(
        selectedLines: chosenLines,
        imageBase64: widget.result.imageBase64,
        sourceName: widget.result.sourceName,
        isPdf: widget.result.isPdf,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final totalLines = widget.result.extractedLines.length;
    final selectedCount = _selected.where((e) => e).length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Extracted Text Selection'),
            Text(
              widget.result.sourceName,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.check_rounded),
            label: Text('Import ($selectedCount)'),
            onPressed: _confirmSelection,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          // Header Media Preview Banner
          if (widget.result.imageBase64 != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: _buildAttachedMediaPreview(context),
            ),

          // Select All / Deselect All Bar & Counter
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Card(
              elevation: 0,
              color: colorScheme.surfaceContainerHigh,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Extracted Snippets ($selectedCount / $totalLines)',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.primary,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => _toggleSelectAll(true),
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: () => _toggleSelectAll(false),
                          child: const Text('Deselect All'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Main List of Extracted Snippets
          Expanded(
            child: totalLines == 0
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.text_snippet_outlined, size: 64, color: colorScheme.outline),
                          const SizedBox(height: 16),
                          Text(
                            'No readable text detected in this document/photo.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'The photo will still be stored securely alongside your record.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: totalLines,
                    separatorBuilder: (ctx, i) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) {
                      final isSelected = _selected[i];
                      return Card(
                        elevation: 0,
                        color: isSelected
                            ? colorScheme.primaryContainer.withValues(alpha: 0.3)
                            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: isSelected ? colorScheme.primary : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Checkbox(
                                value: isSelected,
                                onChanged: (val) {
                                  setState(() {
                                    _selected[i] = val ?? false;
                                  });
                                },
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _controllers[i],
                                  maxLines: null,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    contentPadding: EdgeInsets.symmetric(vertical: 8),
                                  ),
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),

          // Bottom Fixed Action Bar
          SafeArea(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.download_done_rounded),
                      label: Text('Import ($selectedCount Snippets)'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      onPressed: _confirmSelection,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttachedMediaPreview(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final imageBase64 = widget.result.imageBase64!;

    Widget mediaContent;
    if (widget.result.isPdf) {
      mediaContent = Container(
        height: 100,
        color: colorScheme.secondaryContainer,
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.picture_as_pdf_rounded, color: colorScheme.onSecondaryContainer, size: 36),
            const SizedBox(width: 12),
            Text(
              'Attached PDF Document',
              style: theme.textTheme.titleMedium?.copyWith(
                color: colorScheme.onSecondaryContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    } else {
      try {
        final pureBase64 = imageBase64.contains(',') ? imageBase64.split(',').last : imageBase64;
        final bytes = base64Decode(pureBase64);
        mediaContent = Container(
          height: 160,
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              errorBuilder: (ctx, err, stack) => Center(
                child: Icon(Icons.broken_image_rounded, color: colorScheme.error, size: 48),
              ),
            ),
          ),
        );
      } catch (e) {
        mediaContent = const SizedBox.shrink();
      }
    }

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: mediaContent,
    );
  }
}

// Alias for backwards compatibility
typedef OcrTextSelectorDialog = OcrTextSelectorScreen;
