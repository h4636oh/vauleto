import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/expressive_shapes.dart';

/// The home screen's Add button: a large 12-sided cookie with a plus.
///
/// Material 3 Expressive press feedback: while held the scallops soften
/// toward a circle, and each tap rolls the cookie on by one scallop, so it
/// answers the touch without moving the plus or the tap target.
class AddButton extends StatefulWidget {
  const AddButton({super.key, required this.onPressed, this.tooltip = 'Add a document', this.heroTag});

  final VoidCallback? onPressed;
  final String tooltip;
  final Object? heroTag;

  @override
  State<AddButton> createState() => _AddButtonState();
}

class _AddButtonState extends State<AddButton> {
  bool _down = false;
  int _rolls = 0;

  @override
  Widget build(BuildContext context) {
    final base = PolarBorder.cookie12.rotated(_rolls / 12);
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() {
        _down = false;
        _rolls++;
      }),
      onPointerCancel: (_) => setState(() => _down = false),
      child: FloatingActionButton.large(
        heroTag: widget.heroTag,
        tooltip: widget.tooltip,
        shape: _down ? base.softened(0.3).rotated(1 / 48) : base,
        onPressed: widget.onPressed,
        child: const Icon(LucideIcons.plus, size: 36),
      ),
    );
  }
}
