import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';
import 'motion.dart';

class LeafValueWidget extends StatelessWidget {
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

  Future<void> _copy(BuildContext context) async {
    await NativeBridge.copySensitiveText(
      label: label.isEmpty ? 'Vaulet' : label,
      text: value,
    );
    await VauletMotion.selectionHaptic();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Copied ${label.isEmpty ? 'text' : label} · clears in 30 s',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _onMenuSelected(BuildContext context, String val) async {
    if (val == 'copy') {
      await _copy(context);
    } else if (val == 'share') {
      final ok = await ShareService.shareFieldText(label, value);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Share failed')));
      }
    } else if (val == 'pin') {
      onPinTap?.call();
    }
  }

  Future<void> _showFieldMenu(BuildContext context) async {
    await VauletMotion.mediumHaptic();
    if (!context.mounted) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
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
              if (onPinTap != null)
                ListTile(
                  leading: Icon(
                    isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    color: isPinned ? colorScheme.primary : null,
                  ),
                  title: Text(
                    isPinned ? 'Unpin from tile' : 'Pin to Quick Tile',
                  ),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selected != null && context.mounted) {
      await _onMenuSelected(context, selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _copy(context),
        onLongPress: () => _showFieldMenu(context),
        child: Container(
          width: double.infinity,
          margin: EdgeInsets.symmetric(vertical: compact ? 3 : 5),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 6 : 10,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isPinned
                  ? colorScheme.primary.withValues(alpha: 0.6)
                  : colorScheme.outlineVariant.withValues(alpha: 0.4),
              width: isPinned ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (label.isNotEmpty) ...[
                      Row(
                        children: [
                          if (isPinned)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(
                                Icons.push_pin_rounded,
                                size: 14,
                                color: colorScheme.primary,
                              ),
                            ),
                          Expanded(
                            child: Text(
                              label,
                              textAlign: TextAlign.start,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],
                    Text(
                      value,
                      textAlign: TextAlign.start,
                      style: GoogleFonts.firaCode(
                        fontSize: compact ? 13 : 15,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.copy_rounded,
                size: compact ? 16 : 18,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
