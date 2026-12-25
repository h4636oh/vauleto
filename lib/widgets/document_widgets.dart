import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../security/native_bridge.dart';
import '../services/document_pages.dart';
import 'app_snack.dart';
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

final _numberish = RegExp(
  r'(number|no\.?$|\bid\b|account|policy|registration|licence|license|passport|card)',
  caseSensitive: false,
);

/// The field most people want to copy: the document number if there is one.
DocField? primaryField(VaultEntry entry) {
  final fields = documentFields(
    entry,
  ).where((f) => f.value.length <= 60).toList();
  if (fields.isEmpty) return null;
  final chosen = entry.cardField;
  if (chosen != null) {
    final match = documentFields(entry).where((f) => f.label == chosen).firstOrNull;
    if (match != null) return match;
  }
  for (final f in fields) {
    if (_numberish.hasMatch(f.label)) return f;
  }
  return fields.first;
}

Future<void> copyField(
  BuildContext context,
  DocField field, {
  String? documentName,
}) async {
  final label = field.label.isEmpty ? (documentName ?? 'text') : field.label;
  await NativeBridge.copySensitiveText(label: label, text: field.value);
  await VauletoMotion.selectionHaptic();
  if (!context.mounted) return;
  // Android 13+ confirms clipboard writes itself; say it only before that.
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null || await NativeBridge.systemConfirmsCopy()) return;
  showAppSnackOn(
    messenger,
    'Copied $label · clears in 30 s',
    icon: Icons.check_rounded,
    duration: const Duration(seconds: 2),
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

/// Square preview: first photo of the document, the first page of its PDF,
/// or its type icon.
class DocumentThumb extends StatelessWidget {
  final VaultEntry entry;
  final double size;
  final double radius;

  const DocumentThumb({
    super.key,
    required this.entry,
    this.size = 56,
    this.radius = 14,
  });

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
      final badge = Container(
        color: cs.errorContainer,
        alignment: Alignment.center,
        child: Icon(
          Icons.picture_as_pdf_rounded,
          color: cs.onErrorContainer,
          size: size * 0.45,
        ),
      );
      final pdf = attachments.firstWhere((a) => a.isPdf);
      final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
      // First page once drawn; the PDF badge until then or if it can't be.
      child = FutureBuilder<List<DocPage>>(
        future: DocumentPages.forAttachment(pdf),
        initialData: DocumentPages.cached(pdf),
        builder: (context, snap) {
          final first = snap.data?.firstOrNull;
          if (first == null) return badge;
          return Image.memory(
            first.bytes,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            cacheWidth: px,
            gaplessPlayback: true,
          );
        },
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
      child: Icon(
        entryIconData(entry.iconName),
        color: accent,
        size: size * 0.45,
      ),
    );
  }
}

/// Full-width image strip for the detail page.
class AttachmentImage extends StatelessWidget {
  final VaultAttachment attachment;

  /// Null fills the parent (used inside hero flights).
  final double? height;
  const AttachmentImage({
    super.key,
    required this.attachment,
    this.height = 200,
  });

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
      width: height == null ? double.infinity : null,
      fit: BoxFit.cover,
      cacheHeight: ((height ?? 240) * MediaQuery.devicePixelRatioOf(context))
          .round(),
      gaplessPlayback: true,
    );
  }
}

/// Copy button whose glyph morphs into a check for a moment after copying.
class CopyIconButton extends StatefulWidget {
  final Future<void> Function() onCopy;
  final String tooltip;
  final Color? color;
  const CopyIconButton({
    super.key,
    required this.onCopy,
    this.tooltip = 'Copy',
    this.color,
  });

  @override
  State<CopyIconButton> createState() => _CopyIconButtonState();
}

class _CopyIconButtonState extends State<CopyIconButton> {
  bool _copied = false;

  Future<void> _tap() async {
    await widget.onCopy();
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return IconButton(
      tooltip: widget.tooltip,
      onPressed: _tap,
      icon: CopyGlyph(copied: _copied, color: color),
    );
  }
}

/// Copy ↔ check icon with a springy swap.
class CopyGlyph extends StatelessWidget {
  final bool copied;
  final Color color;
  final double size;
  const CopyGlyph({
    super.key,
    required this.copied,
    required this.color,
    this.size = 22,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: VauletoMotion.normal,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, a) => ScaleTransition(
        scale: a,
        child: RotationTransition(
          turns: Tween<double>(begin: -0.1, end: 0).animate(a),
          child: child,
        ),
      ),
      child: Icon(
        copied ? Icons.check_rounded : Icons.copy_rounded,
        key: ValueKey(copied),
        size: size,
        color: color,
      ),
    );
  }
}

/// One-shot fade + rise. [delay] lets siblings cascade.
class Reveal extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final double offsetY;

  /// When false the child shows immediately (already seen before).
  final bool animate;
  const Reveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offsetY = 14,
    this.animate = true,
  });

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: VauletoMotion.normal,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (!widget.animate) {
      _c.value = 1;
    } else if (widget.delay == Duration.zero) {
      _c.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Opacity(
        opacity: _t.value,
        child: Transform.translate(
          offset: Offset(0, (1 - _t.value) * widget.offsetY),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}
