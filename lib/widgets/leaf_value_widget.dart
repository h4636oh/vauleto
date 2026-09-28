import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';

class LeafValueWidget extends StatefulWidget {
  final String label;
  final String value;
  final bool isRevealed;
  final bool isPinned;
  final VoidCallback? onPinTap;
  final bool compact;

  const LeafValueWidget({
    super.key,
    required this.label,
    required this.value,
    required this.isRevealed,
    this.isPinned = false,
    this.onPinTap,
    this.compact = false,
  });

  @override
  State<LeafValueWidget> createState() => _LeafValueWidgetState();
}

class _LeafValueWidgetState extends State<LeafValueWidget> {
  late bool _isLocallyRevealed;

  @override
  void initState() {
    super.initState();
    _isLocallyRevealed = widget.isRevealed;
  }

  @override
  void didUpdateWidget(covariant LeafValueWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRevealed != widget.isRevealed) {
      _isLocallyRevealed = widget.isRevealed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final displayText = _isLocallyRevealed ? widget.value : '••••••••••••';

    return Container(
      margin: EdgeInsets.symmetric(vertical: widget.compact ? 3 : 5),
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 10 : 12,
        vertical: widget.compact ? 4 : 8,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.isPinned
              ? colorScheme.primary.withValues(alpha: 0.6)
              : colorScheme.outlineVariant.withValues(alpha: 0.4),
          width: widget.isPinned ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.label.isNotEmpty) ...[
                  Text(
                    widget.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  displayText,
                  style: GoogleFonts.firaCode(
                    fontSize: widget.compact ? 13 : 15,
                    fontWeight: FontWeight.w500,
                    color: _isLocallyRevealed ? colorScheme.onSurface : colorScheme.onSurfaceVariant,
                    letterSpacing: _isLocallyRevealed ? 0.0 : 2.0,
                  ),
                ),
              ],
            ),
          ),
          // Action Buttons: Eye Icon + 3-dot Popup Menu for Copy, Share, Pin
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Eye Icon (Toggle View/Hide)
              IconButton(
                icon: Icon(
                  _isLocallyRevealed ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  size: 20,
                  color: _isLocallyRevealed ? colorScheme.primary : colorScheme.onSurfaceVariant,
                ),
                tooltip: _isLocallyRevealed ? 'Hide Secret' : 'View Secret',
                onPressed: () {
                  setState(() {
                    _isLocallyRevealed = !_isLocallyRevealed;
                  });
                },
              ),
              // 3-dot Overflow Menu for Copy, Share, Pin
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                tooltip: 'More actions',
                onSelected: (val) {
                  if (val == 'copy') {
                    NativeBridge.copySensitiveText(
                      label: widget.label.isEmpty ? 'Vaulet' : widget.label,
                      text: widget.value,
                    );
                  } else if (val == 'share') {
                    ShareService.shareFieldText(widget.label, widget.value);
                  } else if (val == 'pin') {
                    widget.onPinTap?.call();
                  }
                },
                itemBuilder: (ctx) => [
                  const PopupMenuItem(
                    value: 'copy',
                    child: Row(
                      children: [
                        Icon(Icons.copy_rounded, size: 20),
                        SizedBox(width: 8),
                        Text('Copy Value'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'share',
                    child: Row(
                      children: [
                        Icon(Icons.share_outlined, size: 20),
                        SizedBox(width: 8),
                        Text('Share Field'),
                      ],
                    ),
                  ),
                  if (widget.onPinTap != null)
                    PopupMenuItem(
                      value: 'pin',
                      child: Row(
                        children: [
                          Icon(
                            widget.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                            size: 20,
                            color: widget.isPinned ? colorScheme.primary : null,
                          ),
                          const SizedBox(width: 8),
                          Text(widget.isPinned ? 'Unpin from Tile' : 'Pin to Quick Tile'),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
