import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/vault_entry.dart';
import '../services/pdf_export.dart';
import 'document_widgets.dart';
import 'motion.dart';

/// Pick what goes into "Export as PDF": the details page and which
/// attachments. Everything starts selected. With no attachments it exports
/// straight away.
class ExportPdfSheet extends StatefulWidget {
  final VaultEntry entry;
  const ExportPdfSheet._(this.entry);

  static Future<void> show(BuildContext context, VaultEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    (bool, Set<String>)? picked;
    if (entry.resolvedAttachments.isEmpty) {
      picked = (true, const <String>{});
    } else {
      VauletoMotion.selectionHaptic();
      picked = await showModalBottomSheet<(bool, Set<String>)>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => ExportPdfSheet._(entry),
      );
    }
    if (picked == null) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('Making PDF…'), duration: Duration(seconds: 2)),
    );
    final ok = await PdfExport.share(entry, includeText: picked.$1, attachmentIds: picked.$2);
    messenger.hideCurrentSnackBar();
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('PDF export failed')));
  }

  @override
  State<ExportPdfSheet> createState() => _ExportPdfSheetState();
}

class _ExportPdfSheetState extends State<ExportPdfSheet> {
  late final List<VaultAttachment> _files = widget.entry.resolvedAttachments;
  late final Set<String> _selected = {for (final a in _files) a.id};
  bool _text = true;

  bool get _all => _text && _selected.length == _files.length;
  bool get _any => _text || _selected.isNotEmpty;

  void _toggleAll() {
    VauletoMotion.selectionHaptic();
    setState(() {
      final select = !_all;
      _text = select;
      _selected.clear();
      if (select) _selected.addAll(_files.map((a) => a.id));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Widget tile(IconData icon, Color bg, Color fg) => SizedBox.square(
          dimension: 44,
          child: DecoratedBox(
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: fg, size: 22),
          ),
        );

    Widget thumb(VaultAttachment a) => a.isPdf
        ? tile(Icons.picture_as_pdf_rounded, cs.errorContainer, cs.onErrorContainer)
        : ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(dimension: 44, child: AttachmentImage(attachment: a, height: null)),
          );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Export as PDF',
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    onPressed: _toggleAll,
                    child: Text(_all ? 'Deselect all' : 'Select all'),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  CheckboxListTile(
                    value: _text,
                    onChanged: (v) => setState(() => _text = v ?? false),
                    secondary: tile(LucideIcons.textQuote, cs.secondaryContainer, cs.onSecondaryContainer),
                    title: const Text('Details page'),
                    subtitle: const Text('Name, fields, notes, tags and expiry'),
                  ),
                  for (var i = 0; i < _files.length; i++)
                    CheckboxListTile(
                      value: _selected.contains(_files[i].id),
                      onChanged: (v) => setState(() {
                        v == true ? _selected.add(_files[i].id) : _selected.remove(_files[i].id);
                      }),
                      secondary: thumb(_files[i]),
                      title: Text(
                        _files[i].name ?? (_files[i].isPdf ? 'PDF ${i + 1}' : 'Photo ${i + 1}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: FilledButton.icon(
                icon: const Icon(LucideIcons.fileText),
                label: const Text('Export PDF'),
                onPressed: _any ? () => Navigator.pop(context, (_text, Set.of(_selected))) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
