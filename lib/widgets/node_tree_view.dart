import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import 'leaf_value_widget.dart';

class NodeTreeView extends StatelessWidget {
  final VaultEntry entry;
  final bool compact;
  final Function(PinnedTarget target) onPinTarget;

  /// When set, only this many leaf fields are shown; extras collapse behind a CTA.
  final int? maxVisibleLeaves;
  final VoidCallback? onShowAll;

  const NodeTreeView({
    super.key,
    required this.entry,
    required this.onPinTarget,
    this.compact = false,
    this.maxVisibleLeaves,
    this.onShowAll,
  });

  static int countLeaves(VaultNode node) {
    if (node is ScalarNode) return 1;
    if (node is ListNode) return node.items.length;
    if (node is MapNode) {
      var n = 0;
      for (final child in node.entries.values) {
        if (child is ChildScalarNode) {
          n += 1;
        } else if (child is ChildListNode) {
          n += child.items.length;
        }
      }
      return n;
    }
    return 0;
  }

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
        isPinned: isPinned,
        compact: compact,
        onPinTap: () => onPinTarget(PinnedTarget(path: path)),
      );
    }

    if (node is ListNode) {
      final total = node.items.length;
      final take = maxVisibleLeaves ?? total;
      final visible = node.items.take(take).toList();
      final hidden = total - visible.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var idx = 0; idx < visible.length; idx++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: LeafValueWidget(
                label: '',
                value: visible[idx],
                isPinned: _isPinned(path, idx),
                compact: compact,
                onPinTap: () => onPinTarget(PinnedTarget(path: path, listIndex: idx)),
              ),
            ),
          if (hidden > 0) _moreButton(context, hidden),
        ],
      );
    }

    if (node is MapNode) {
      final colorScheme = Theme.of(context).colorScheme;
      final total = countLeaves(node);
      final budget = maxVisibleLeaves ?? total;
      var used = 0;
      final children = <Widget>[];

      for (final e in node.entries.entries) {
        if (used >= budget) break;
        final subKey = e.key;
        final child = e.value;
        final currentPath = [...path, subKey];

        if (child is ChildScalarNode) {
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: LeafValueWidget(
                label: subKey,
                value: child.value,
                isPinned: _isPinned(currentPath, null),
                compact: compact,
                onPinTap: () => onPinTarget(PinnedTarget(path: currentPath)),
              ),
            ),
          );
          used += 1;
        } else if (child is ChildListNode) {
          final remaining = budget - used;
          final listTake = child.items.take(remaining).toList();
          children.add(
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: PageStorageKey(currentPath.join('.')),
                initiallyExpanded: !compact,
                title: Text(
                  subKey,
                  textAlign: TextAlign.start,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                children: [
                  for (var idx = 0; idx < listTake.length; idx++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                      child: LeafValueWidget(
                        label: '',
                        value: listTake[idx],
                        isPinned: _isPinned(currentPath, idx),
                        compact: compact,
                        onPinTap: () =>
                            onPinTarget(PinnedTarget(path: currentPath, listIndex: idx)),
                      ),
                    ),
                ],
              ),
            ),
          );
          used += listTake.length;
        }
      }

      final hidden = total - used;
      if (hidden > 0) {
        children.add(_moreButton(context, hidden));
      }

      return Material(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _moreButton(BuildContext context, int hidden) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onShowAll,
          child: Text(
            '+$hidden more · view all',
            style: TextStyle(color: colorScheme.primary),
          ),
        ),
      ),
    );
  }

  bool _isPinned(List<String> path, int? listIndex) {
    for (final pin in entry.pinnedTargets) {
      if (pin.path.length == path.length && pin.listIndex == listIndex) {
        var match = true;
        for (var i = 0; i < path.length; i++) {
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
