import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import 'leaf_value_widget.dart';

class NodeTreeView extends StatelessWidget {
  final VaultEntry entry;
  final bool isRevealed;
  final bool compact;
  final Function(PinnedTarget target) onPinTarget;

  const NodeTreeView({
    super.key,
    required this.entry,
    required this.isRevealed,
    required this.onPinTarget,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return _buildNodeContent(context, entry.payload, [entry.rootKey]);
  }

  Widget _buildNodeContent(BuildContext context, VaultNode node, List<String> path) {
    if (node is ScalarNode) {
      final isPinned = _isPinned(path, null);
      return LeafValueWidget(
        label: path.length > 1 ? path.last : '',
        value: node.value,
        isRevealed: isRevealed,
        isPinned: isPinned,
        compact: compact,
        onPinTap: () => onPinTarget(PinnedTarget(path: path)),
      );
    }

    if (node is ListNode) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: node.items.asMap().entries.map((e) {
          final idx = e.key;
          final item = e.value;
          final isPinned = _isPinned(path, idx);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: LeafValueWidget(
              label: '',
              value: item,
              isRevealed: isRevealed,
              isPinned: isPinned,
              compact: compact,
              onPinTap: () => onPinTarget(PinnedTarget(path: path, listIndex: idx)),
            ),
          );
        }).toList(),
      );
    }

    if (node is MapNode) {
      final colorScheme = Theme.of(context).colorScheme;
      return Material(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: node.entries.entries.map((e) {
            final subKey = e.key;
            final child = e.value;
            final currentPath = [...path, subKey];

            if (child is ChildScalarNode) {
              final isPinned = _isPinned(currentPath, null);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: LeafValueWidget(
                  label: subKey,
                  value: child.value,
                  isRevealed: isRevealed,
                  isPinned: isPinned,
                  compact: compact,
                  onPinTap: () => onPinTarget(PinnedTarget(path: currentPath)),
                ),
              );
            }

            if (child is ChildListNode) {
              return Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: PageStorageKey(currentPath.join('.')),
                  title: Text(
                    subKey,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  children: child.items.asMap().entries.map((le) {
                    final idx = le.key;
                    final item = le.value;
                    final isPinned = _isPinned(currentPath, idx);
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                      child: LeafValueWidget(
                        label: '',
                        value: item,
                        isRevealed: isRevealed,
                        isPinned: isPinned,
                        compact: compact,
                        onPinTap: () => onPinTarget(PinnedTarget(path: currentPath, listIndex: idx)),
                      ),
                    );
                  }).toList(),
                ),
              );
            }

            return const SizedBox.shrink();
          }).toList(),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  bool _isPinned(List<String> path, int? listIndex) {
    for (final pin in entry.pinnedTargets) {
      if (pin.path.length == path.length && pin.listIndex == listIndex) {
        bool match = true;
        for (int i = 0; i < path.length; i++) {
          if (pin.path[i] != path[i]) {
            match = false;
            break;
          }
        }
        if (match) return true;
      }
    }
    return false;
  }
}
