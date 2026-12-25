import 'package:flutter/material.dart';
import '../security/native_bridge.dart';
import 'app_snack.dart';
import 'field_selection.dart';
import 'motion.dart';

/// A label/value row: tap copies (icon morphs to a check). With a
/// [FieldSelectionScope] above and a [selectionId], long-press selects it and
/// starts selection mode, where taps toggle rows instead of copying.
class LeafValueWidget extends StatefulWidget {
  final String label;
  final String value;

  /// This row's id in the surrounding [FieldSelection]; null: not selectable.
  final String? selectionId;

  const LeafValueWidget({
    super.key,
    required this.label,
    required this.value,
    this.selectionId,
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
    // Android 13+ confirms clipboard writes itself; say it only before that.
    final messenger = ScaffoldMessenger.of(context);
    if (!await NativeBridge.systemConfirmsCopy()) {
      showAppSnackOn(
        messenger,
        'Copied ${_label.isEmpty ? 'text' : _label} · clears in 30 s',
        icon: Icons.check_rounded,
        duration: const Duration(seconds: 2),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) setState(() => _copied = false);
  }

  /// Long-press: starts selection mode with this row, or toggles it.
  void _onLongPress(FieldSelection selection) {
    final id = widget.selectionId!;
    if (selection.active) {
      VauletoMotion.selectionHaptic();
      selection.toggle(id);
    } else {
      VauletoMotion.mediumHaptic();
      selection.select(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final id = widget.selectionId;
    final selection = id == null ? null : FieldSelectionScope.maybeOf(context);
    final selecting = selection?.active ?? false;
    final selected = selecting && selection!.isSelected(id!);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: selecting
            ? () {
                VauletoMotion.selectionHaptic();
                selection!.toggle(id!);
              }
            : _copy,
        onLongPress: selection == null ? null : () => _onLongPress(selection),
        child: AnimatedContainer(
          duration: VauletoMotion.normal,
          curve: Curves.easeOutCubic,
          width: double.infinity,
          // A plain row inside the document's one card: no box of its own.
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          color: selected
              ? cs.secondaryContainer
              : _copied
              ? cs.primaryContainer.withValues(alpha: 0.55)
              : Colors.transparent,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_label.isNotEmpty) ...[
                      Text(
                        _label,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      widget.value,
                      style: TextStyle(
                        fontFamily: 'FiraCode', // bundled in assets/fonts
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              // Tapping the row copies; a tick fades in while copied. Its
              // space is always kept so the text never moves. In selection
              // mode the same slot shows whether the row is selected.
              SizedBox(
                width: 30,
                child: selecting
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: AnimatedSwitcher(
                          duration: VauletoMotion.fast,
                          child: Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            key: ValueKey(selected),
                            color: selected ? cs.primary : cs.outline,
                            size: 22,
                            semanticLabel: selected
                                ? 'Selected'
                                : 'Not selected',
                          ),
                        ),
                      )
                    : AnimatedOpacity(
                        duration: VauletoMotion.fast,
                        opacity: _copied ? 1 : 0,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Icon(
                            Icons.check_rounded,
                            color: cs.primary,
                            size: 20,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
