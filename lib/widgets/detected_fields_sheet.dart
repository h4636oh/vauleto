import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../services/field_detector.dart';
import 'document_widgets.dart';
import 'motion.dart';

class DetectionChoice {
  final List<DetectedField> fields;
  final bool useTitle;
  final bool useExpiry;

  /// User preferred the manual line picker.
  final bool pickLines;

  const DetectionChoice({
    this.fields = const [],
    this.useTitle = false,
    this.useExpiry = false,
    this.pickLines = false,
  });
}

/// Review what the scan found before it lands in the document.
class DetectedFieldsSheet extends StatefulWidget {
  final DetectionResult result;
  final bool offerTitle;
  final bool offerExpiry;

  const DetectedFieldsSheet({
    super.key,
    required this.result,
    required this.offerTitle,
    required this.offerExpiry,
  });

  static Future<DetectionChoice?> show(
    BuildContext context, {
    required DetectionResult result,
    required bool offerTitle,
    required bool offerExpiry,
  }) {
    return showModalBottomSheet<DetectionChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DetectedFieldsSheet(result: result, offerTitle: offerTitle, offerExpiry: offerExpiry),
    );
  }

  @override
  State<DetectedFieldsSheet> createState() => _DetectedFieldsSheetState();
}

class _DetectedFieldsSheetState extends State<DetectedFieldsSheet> {
  late final List<bool> _keep =
      widget.result.fields.map((f) => f.kind != FieldKind.labeled).toList();
  late bool _useTitle = widget.offerTitle && widget.result.suggestedTitle != null;
  late bool _useExpiry = widget.offerExpiry && widget.result.expiry != null;

  int get _count => _keep.where((k) => k).length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = widget.result;
    final expiry = r.expiry;
    final showTitle = widget.offerTitle && r.suggestedTitle != null;
    final showExpiry = widget.offerExpiry && expiry != null;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, controller) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: cs.primary),
                    const SizedBox(width: 10),
                    Text('Found in this scan',
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 4),
                Text('Tick what to keep. You can edit everything afterwards.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 12),
                if (showTitle)
                  _Option(
                    icon: Icons.title_rounded,
                    title: 'Name it “${r.suggestedTitle}”',
                    value: _useTitle,
                    onChanged: (v) => setState(() => _useTitle = v),
                  ),
                if (showExpiry)
                  _Option(
                    icon: Icons.event_rounded,
                    title: 'Set expiry to ${DateFormat.yMMMd().format(expiry)}',
                    subtitle: expiryText(_days(expiry)),
                    value: _useExpiry,
                    onChanged: (v) => setState(() => _useExpiry = v),
                  ),
                if (showTitle || showExpiry) const SizedBox(height: 8),
                for (var i = 0; i < r.fields.length; i++)
                  Reveal(
                    delay: Duration(milliseconds: 30 * i.clamp(0, 10)),
                    child: _FieldOption(
                      field: r.fields[i],
                      value: _keep[i],
                      onChanged: (v) => setState(() => _keep[i] = v),
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, const DetectionChoice(pickLines: true)),
                    child: const Text('Pick lines myself'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      VauletMotion.lightHaptic();
                      Navigator.pop(
                        context,
                        DetectionChoice(
                          fields: [
                            for (var i = 0; i < r.fields.length; i++)
                              if (_keep[i]) r.fields[i],
                          ],
                          useTitle: _useTitle && showTitle,
                          useExpiry: _useExpiry && showExpiry,
                        ),
                      );
                    },
                    child: Text(_count == 0 ? 'Keep file only' : 'Add $_count ${_count == 1 ? 'field' : 'fields'}'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _days(DateTime d) {
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }
}

class _Option extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _Option({required this.icon, required this.title, this.subtitle, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: cs.primaryContainer.withValues(alpha: 0.45),
      child: CheckboxListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        secondary: Icon(icon, color: cs.primary),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!),
        value: value,
        onChanged: (v) => onChanged(v ?? false),
      ),
    );
  }
}

class _FieldOption extends StatelessWidget {
  final DetectedField field;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _FieldOption({required this.field, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AnimatedOpacity(
      duration: VauletMotion.fast,
      opacity: value ? 1 : 0.55,
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        color: cs.surfaceContainerLow,
        child: CheckboxListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          value: value,
          onChanged: (v) => onChanged(v ?? false),
          title: Text(field.label,
              style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
          subtitle: Text(
            field.value,
            style: GoogleFonts.firaCode(fontSize: 15, color: cs.onSurface, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}
