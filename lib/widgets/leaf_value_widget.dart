import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';
import 'document_widgets.dart';
import 'motion.dart';

/// A label/value row: tap copies (icon morphs to a check), long-press for more.
class LeafValueWidget extends StatefulWidget {
  final String label;
  final String value;
  final bool isPinned;
  final VoidCallback? onPinTap;
  final bool compact;

  const LeafValueWidget({
    super.key,
    required this.label,
    required this.value,
    this.isPinned = false,
    this.onPinTap,
    this.compact = false,
  });

  @override
  State<LeafValueWidget> createState() => _LeafValueWidgetState();
}

class _LeafValueWidgetState extends State<LeafValueWidget> {
  bool _copied = false;

  String get _label => widget.label;

  Future<void> _copy() async {
    await NativeBridge.copySensitiveText(
      label: _label.isEmpty ? 'Vauleto' : _label,
      text: widget.value,
    );
    await VauletoMotion.selectionHaptic();
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('Copied ${_label.isEmpty ? 'text' : _label} · clears in 30 s'),
          duration: const Duration(seconds: 2),
        ),
      );
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) setState(() => _copied = false);
  }

  Future<void> _showFieldMenu() async {
    await VauletoMotion.mediumHaptic();
    if (!mounted) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy value'),
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('Share field'),
                onTap: () => Navigator.pop(ctx, 'share'),
              ),
              if (widget.onPinTap != null)
                ListTile(
                  leading: Icon(
                    widget.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    color: widget.isPinned ? colorScheme.primary : null,
                  ),
                  title: Text(widget.isPinned ? 'Remove from Quick copy' : 'Add to Quick copy'),
                  subtitle: const Text('Home strip and Quick Settings tile'),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'copy':
        await _copy();
      case 'share':
        final ok = await ShareService.shareFieldText(_label, widget.value);
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Share failed')),
          );
        }
      case 'pin':
        widget.onPinTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final compact = widget.compact;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _copy,
        onLongPress: _showFieldMenu,
        child: AnimatedContainer(
          duration: VauletoMotion.normal,
          curve: Curves.easeOutCubic,
          width: double.infinity,
          margin: EdgeInsets.symmetric(vertical: compact ? 3 : 4),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 14,
            vertical: compact ? 8 : 12,
          ),
          decoration: BoxDecoration(
            color: _copied ? cs.primaryContainer.withValues(alpha: 0.55) : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.isPinned
                  ? cs.primary.withValues(alpha: 0.6)
                  : cs.outlineVariant.withValues(alpha: 0.35),
              width: widget.isPinned ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_label.isNotEmpty) ...[
                      Row(
                        children: [
                          if (widget.isPinned)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(Icons.push_pin_rounded, size: 13, color: cs.primary),
                            ),
                          Expanded(
                            child: Text(
                              _label,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      widget.value,
                      style: GoogleFonts.firaCode(
                        fontSize: compact ? 13 : 16,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              CopyGlyph(
                copied: _copied,
                color: _copied ? cs.primary : cs.onSurfaceVariant,
                size: compact ? 16 : 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
