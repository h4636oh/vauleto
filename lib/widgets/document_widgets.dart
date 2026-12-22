import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../security/native_bridge.dart';
import 'entry_icon.dart';
import 'motion.dart';

/// One copyable value inside a document.
class DocField {
  final String label;
  final String value;
  const DocField(this.label, this.value);
}

/// Flattened fields of a document, labels without the document-name prefix.
List<DocField> documentFields(VaultEntry entry) {
  final prefix = '${entry.rootKey} > ';
  return entry.resolveAllSearchableFields().map((m) {
    final full = m['label'] ?? '';
    final label = full.startsWith(prefix) ? full.substring(prefix.length) : '';
    return DocField(label, m['value'] ?? '');
  }).toList();
}

final _numberish = RegExp(r'(number|no\.?$|\bid\b|account|policy|registration|licence|license|passport|card)', caseSensitive: false);

/// The field most people want to copy: the document number if there is one.
DocField? primaryField(VaultEntry entry) {
  final fields = documentFields(entry).where((f) => f.value.length <= 60).toList();
  if (fields.isEmpty) return null;
  for (final f in fields) {
    if (_numberish.hasMatch(f.label)) return f;
  }
  return fields.first;
}

Future<void> copyField(BuildContext context, DocField field, {String? documentName}) async {
  final label = field.label.isEmpty ? (documentName ?? 'text') : field.label;
  await NativeBridge.copySensitiveText(label: label, text: field.value);
  await VauletMotion.selectionHaptic();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text('Copied $label · clears in 30 s'),
        duration: const Duration(seconds: 2),
      ),
    );
}

String tagLabel(String tag) {
  const names = {
    'ids': 'IDs',
    'finance': 'Finance',
    'vehicle': 'Vehicle',
    'travel': 'Travel',
    'insurance': 'Insurance',
    'health': 'Health',
    'education': 'Education',
    'receipts': 'Bills',
    'home': 'Home',
    'notes': 'Notes',
    'logins': 'Logins',
    'network': 'Network',
  };
  final known = names[tag.toLowerCase()];
  if (known != null) return known;
  if (tag.isEmpty) return tag;
  return tag[0].toUpperCase() + tag.substring(1);
}

/// Days until expiry (negative when expired), or null when no expiry is set.
int? daysUntilExpiry(VaultEntry entry) {
  final at = entry.expiresAt;
  if (at == null) return null;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final exp = DateTime.fromMillisecondsSinceEpoch(at);
  return DateTime(exp.year, exp.month, exp.day).difference(today).inDays;
}

bool needsAttention(VaultEntry entry) {
  final d = daysUntilExpiry(entry);
  return d != null && d <= 30;
}

String expiryText(int days) {
  if (days < 0) return 'Expired';
  if (days == 0) return 'Expires today';
  if (days == 1) return 'Expires tomorrow';
  if (days < 60) return 'Expires in $days days';
  return 'Expires in ${(days / 30).round()} months';
}

final Map<String, Uint8List> _thumbCache = {};

Uint8List? _decode(VaultAttachment a) {
  final hit = _thumbCache[a.id];
  if (hit != null) return hit;
  try {
    final raw = a.dataBase64;
    final pure = raw.contains(',') ? raw.split(',').last : raw;
    final bytes = base64Decode(pure);
    if (_thumbCache.length > 80) _thumbCache.clear();
    _thumbCache[a.id] = bytes;
    return bytes;
  } catch (_) {
    return null;
  }
}

/// Square preview: first photo of the document, a PDF badge, or its type icon.
class DocumentThumb extends StatelessWidget {
  final VaultEntry entry;
  final double size;
  final double radius;

  const DocumentThumb({super.key, required this.entry, this.size = 56, this.radius = 14});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = parseAccentColor(entry.accentColor) ?? cs.primary;
    final attachments = entry.resolvedAttachments;
    final image = attachments.where((a) => !a.isPdf).firstOrNull;
    final hasPdf = attachments.any((a) => a.isPdf);

    Widget child;
    final bytes = image == null ? null : _decode(image);
    if (bytes != null) {
      final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
      child = Image.memory(
        bytes,
        fit: BoxFit.cover,
        cacheWidth: px,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _iconTile(cs, accent),
      );
    } else if (hasPdf) {
      child = Container(
        color: cs.errorContainer,
        alignment: Alignment.center,
        child: Icon(Icons.picture_as_pdf_rounded, color: cs.onErrorContainer, size: size * 0.45),
      );
    } else {
      child = _iconTile(cs, accent);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: size, height: size, child: child),
    );
  }

  Widget _iconTile(ColorScheme cs, Color accent) {
    return Container(
      color: accent.withValues(alpha: 0.14),
      alignment: Alignment.center,
      child: Icon(entryIconData(entry.iconName), color: accent, size: size * 0.45),
    );
  }
}

/// Full-width image strip for the detail page.
class AttachmentImage extends StatelessWidget {
  final VaultAttachment attachment;
  final double height;
  const AttachmentImage({super.key, required this.attachment, this.height = 200});

  @override
  Widget build(BuildContext context) {
    final bytes = _decode(attachment);
    final cs = Theme.of(context).colorScheme;
    if (bytes == null) {
      return Container(height: height, color: cs.surfaceContainerHigh);
    }
    return Image.memory(
      bytes,
      height: height,
      fit: BoxFit.cover,
      cacheHeight: (height * MediaQuery.devicePixelRatioOf(context)).round(),
      gaplessPlayback: true,
    );
  }
}
