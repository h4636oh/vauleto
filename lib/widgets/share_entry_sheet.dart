import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../link/link_actions.dart';
import '../models/vault_entry.dart';
import '../screens/mask_editor_screen.dart';
import '../services/share_service.dart';
import 'app_snack.dart';
import 'document_widgets.dart';
import 'motion.dart';

/// What the sheet hands back: whether to include the text, which
/// attachments, and masked copies to send instead of some photos.
typedef _Picked = ({bool text, Set<String> ids, Map<String, Uint8List> masked});

/// Pick what to share from a document: its text and any attached files.
/// Everything starts selected. Photos can be masked (areas blacked out) for
/// this share only; the stored photo is never changed. With no attachments
/// it shares the text straight away.
class ShareEntrySheet extends StatefulWidget {
  final VaultEntry entry;
  const ShareEntrySheet._(this.entry);

  static Future<void> show(BuildContext context, VaultEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    if (entry.resolvedAttachments.isEmpty) {
      final ok = await ShareService.shareEntry(entry, includeText: true, attachmentIds: const {});
      if (!ok) showAppSnackOn(messenger, 'Share failed', icon: Icons.error_outline_rounded);
      return;
    }
    VauletoMotion.selectionHaptic();
    final picked = await showModalBottomSheet<_Picked>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ShareEntrySheet._(entry),
    );
    if (picked == null) return;
    final masked = {
      for (final e in picked.masked.entries)
        if (picked.ids.contains(e.key)) e.key: e.value,
    };
    final ok = masked.isEmpty
        ? await ShareService.shareEntry(entry, includeText: picked.text, attachmentIds: picked.ids)
        : await _shareWithMasks(entry, includeText: picked.text, attachmentIds: picked.ids, masked: masked);
    if (!ok) showAppSnackOn(messenger, 'Share failed', icon: Icons.error_outline_rounded);
  }

  /// Like [ShareService.shareEntry], but sends [masked] JPEG bytes in place
  /// of those attachments. Files go to a folder of their own in the cache
  /// and are deleted once the share sheet returns.
  static Future<bool> _shareWithMasks(
    VaultEntry entry, {
    required bool includeText,
    required Set<String> attachmentIds,
    required Map<String, Uint8List> masked,
  }) async {
    final chosen = entry.resolvedAttachments.where((a) => attachmentIds.contains(a.id)).toList();
    final text = includeText ? ShareService.entryText(entry) : null;
    if (chosen.isEmpty) return false;

    return AppLifecycleManager.runWithPickerIgnore(() async {
      Directory? dir;
      try {
        final tempDir = await getTemporaryDirectory();
        dir = await Directory('${tempDir.path}/share-${DateTime.now().microsecondsSinceEpoch}').create();
        final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
        final base = safe.isEmpty ? 'document' : safe;
        final files = <XFile>[];
        for (var i = 0; i < chosen.length; i++) {
          final att = chosen[i];
          final Uint8List bytes;
          final replacement = masked[att.id];
          if (replacement != null) {
            bytes = replacement;
          } else {
            final raw = att.dataBase64;
            bytes = base64Decode(raw.contains(',') ? raw.split(',').last : raw);
          }
          final isPdf = replacement == null && att.isPdf;
          final ext = isPdf ? 'pdf' : 'jpg';
          final name = chosen.length == 1 ? '$base.$ext' : '$base ${i + 1}.$ext';
          final file = File('${dir.path}/$name');
          await file.writeAsBytes(bytes, flush: true);
          files.add(XFile(file.path, mimeType: isPdf ? 'application/pdf' : 'image/jpeg', name: name));
        }
        await Share.shareXFiles(files, text: text, subject: entry.rootKey);
        return true;
      } catch (e) {
        debugPrint('Error sharing masked document: $e');
        return false;
      } finally {
        try {
          if (dir != null && await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
  }

  @override
  State<ShareEntrySheet> createState() => _ShareEntrySheetState();
}

class _ShareEntrySheetState extends State<ShareEntrySheet> {
  late final List<VaultAttachment> _files = widget.entry.resolvedAttachments;
  late final Set<String> _selected = {for (final a in _files) a.id};
  bool _text = true;

  /// Masked copies for this share only, by attachment id.
  final Map<String, MaskResult> _masks = {};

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

  void _toggle(VaultAttachment a, bool on) {
    setState(() => on ? _selected.add(a.id) : _selected.remove(a.id));
  }

  Future<void> _mask(VaultAttachment a) async {
    final raw = a.dataBase64;
    final Uint8List bytes;
    try {
      bytes = base64Decode(raw.contains(',') ? raw.split(',').last : raw);
    } catch (_) {
      return;
    }
    final result = await MaskEditorScreen.open(
      context,
      bytes,
      initialBoxes: _masks[a.id]?.boxes ?? const [],
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.boxes.isEmpty) {
        _masks.remove(a.id);
      } else {
        _masks[a.id] = result;
        _selected.add(a.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Widget thumb(VaultAttachment a) {
      final masked = _masks[a.id];
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox.square(
          dimension: 44,
          child: a.isPdf
              ? ColoredBox(
                  color: cs.errorContainer,
                  child: Icon(Icons.picture_as_pdf_rounded, color: cs.onErrorContainer, size: 22),
                )
              : masked != null
                  ? Image.memory(masked.bytes, fit: BoxFit.cover, cacheHeight: (44 * MediaQuery.devicePixelRatioOf(context)).round())
                  : AttachmentImage(attachment: a, height: null),
        ),
      );
    }

    Widget maskedBadge() => Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.squareDashed, size: 12, color: cs.onTertiaryContainer),
                const SizedBox(width: 4),
                Text('Masked', style: theme.textTheme.labelSmall?.copyWith(color: cs.onTertiaryContainer)),
              ],
            ),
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
                    Builder(builder: (context) {
                      final a = _files[i];
                      final on = _selected.contains(a.id);
                      final isMasked = _masks.containsKey(a.id);
                      return ListTile(
                        onTap: () => _toggle(a, !on),
                        leading: thumb(a),
                        title: Text(
                          a.name ?? (a.isPdf ? 'PDF ${i + 1}' : 'Photo ${i + 1}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: isMasked ? maskedBadge() : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!a.isPdf)
                              IconButton(
                                tooltip: isMasked ? 'Edit mask' : 'Mask',
                                onPressed: () => _mask(a),
                                icon: Icon(
                                  LucideIcons.squareDashed,
                                  color: isMasked ? cs.tertiary : null,
                                ),
                              ),
                            if (canSendToComputer)
                              IconButton(
                                tooltip: 'Send to computer',
                                icon: const Icon(LucideIcons.monitorUp),
                                // A masked photo goes out masked.
                                onPressed: () => sendFileToComputer(
                                  context,
                                  widget.entry,
                                  _masks.containsKey(a.id)
                                      ? VaultAttachment(
                                          id: a.id,
                                          name: a.name,
                                          createdAt: a.createdAt,
                                          dataBase64:
                                              'data:image/jpeg;base64,${base64Encode(_masks[a.id]!.bytes)}',
                                        )
                                      : a,
                                ),
                              ),
                            Checkbox(value: on, onChanged: (v) => _toggle(a, v ?? false)),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: FilledButton.icon(
                icon: const Icon(Icons.share_rounded),
                label: Text(_count == 0 ? 'Share' : 'Share $_count'),
                onPressed: _count == 0
                    ? null
                    : () => Navigator.pop<_Picked>(context, (
                          text: _text,
                          ids: Set.of(_selected),
                          masked: {for (final e in _masks.entries) e.key: e.value.bytes},
                        )),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
