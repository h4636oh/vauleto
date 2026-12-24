import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/vault_entry.dart';
import '../services/share_service.dart';
import 'document_widgets.dart';
import 'motion.dart';

/// Pick what to share from a document: its text and any attached files.
/// Everything starts selected. With no attachments it shares the text
/// straight away.
class ShareEntrySheet extends StatefulWidget {
  final VaultEntry entry;
  const ShareEntrySheet._(this.entry);

  static Future<void> show(BuildContext context, VaultEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    if (entry.resolvedAttachments.isEmpty) {
      final ok = await ShareService.shareEntry(entry, includeText: true, attachmentIds: const {});
      if (!ok) messenger.showSnackBar(const SnackBar(content: Text('Share failed')));
      return;
    }
    VauletoMotion.selectionHaptic();
    final picked = await showModalBottomSheet<(bool, Set<String>)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ShareEntrySheet._(entry),
    );
    if (picked == null) return;
    final ok = await ShareService.shareEntry(entry, includeText: picked.$1, attachmentIds: picked.$2);
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('Share failed')));
  }

  @override
  State<ShareEntrySheet> createState() => _ShareEntrySheetState();
}

class _ShareEntrySheetState extends State<ShareEntrySheet> {
  late final List<VaultAttachment> _files = widget.entry.resolvedAttachments;
  late final Set<String> _selected = {for (final a in _files) a.id};
  bool _text = true;

  bool get _all => _text && _selected.length == _files.length;
  int get _count => (_text ? 1 : 0) + _selected.length;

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

    Widget thumb(VaultAttachment a) => ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox.square(
            dimension: 44,
            child: a.isPdf
                ? ColoredBox(
                    color: cs.errorContainer,
                    child: Icon(Icons.picture_as_pdf_rounded, color: cs.onErrorContainer, size: 22),
                  )
                : AttachmentImage(attachment: a, height: null),
          ),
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
                    child: Text('Share', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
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
                    secondary: SizedBox.square(
                      dimension: 44,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: cs.secondaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(LucideIcons.textQuote, color: cs.onSecondaryContainer, size: 22),
                      ),
                    ),
                    title: const Text('Text'),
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
                icon: const Icon(Icons.share_rounded),
                label: Text(_count == 0 ? 'Share' : 'Share $_count'),
                onPressed: _count == 0 ? null : () => Navigator.pop(context, (_text, Set.of(_selected))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
