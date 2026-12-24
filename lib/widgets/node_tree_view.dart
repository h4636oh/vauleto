import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import 'leaf_value_widget.dart';

class NodeTreeView extends StatelessWidget {
  final VaultEntry entry;
  final bool compact;

  /// When set, only this many leaf fields are shown; extras collapse behind a CTA.
  final int? maxVisibleLeaves;
  final VoidCallback? onShowAll;

  const NodeTreeView({
    super.key,
    required this.entry,
    this.compact = false,
    this.maxVisibleLeaves,
    this.onShowAll,
  });

  static int countLeaves(VaultNode node) {
    if (node is ScalarNode) return node.value.trim().isEmpty ? 0 : 1;
    if (node is ListNode) {
      return node.items.where((i) => i.trim().isNotEmpty).length;
    }
    if (node is MapNode) {
      var n = 0;
      for (final child in node.entries.values) {
        if (child is ChildScalarNode) {
          if (child.value.trim().isNotEmpty) n += 1;
        } else if (child is ChildListNode) {
          n += child.items.where((i) => i.trim().isNotEmpty).length;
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

  /// The one card all of a document's fields sit in, split by thin lines.
  Widget _card(BuildContext context, List<Widget> rows) {
    final cs = Theme.of(context).colorScheme;
    final divided = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        divided.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: cs.outlineVariant.withValues(alpha: 0.4),
          ),
        );
      }
      divided.add(rows[i]);
    }
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: divided,
      ),
    );
  }

  Widget _buildNodeContent(
    BuildContext context,
    VaultNode node,
    List<String> path,
  ) {
    if (node is ScalarNode) {
      if (node.value.trim().isEmpty) return const SizedBox.shrink();
      return _card(context, [
        LeafValueWidget(
          label: path.length > 1 ? path.last : '',
          value: node.value,
          compact: compact,
        ),
      ]);
    }

    if (node is ListNode) {
      final items = node.items
          .asMap()
          .entries
          .where((e) => e.value.trim().isNotEmpty)
          .toList();
      if (items.isEmpty) return const SizedBox.shrink();
      final total = items.length;
      final take = maxVisibleLeaves ?? total;
      final visible = items.take(take).toList();
      final hidden = total - visible.length;
      return _card(context, [
        for (final e in visible)
          LeafValueWidget(label: '', value: e.value, compact: compact),
        if (hidden > 0) _moreButton(context, hidden),
      ]);
    }

    if (node is MapNode) {
      if (countLeaves(node) == 0) return const SizedBox.shrink();
      final total = countLeaves(node);
      final budget = maxVisibleLeaves ?? total;
      var used = 0;
      final children = <Widget>[];

      for (final e in node.entries.entries) {
        if (used >= budget) break;
        final subKey = e.key;
        final child = e.value;
        final currentPath = [...path, subKey];

        final visibleLabel = subKey.replaceAll('\u200b', '').trim().isEmpty
            ? ''
            : subKey;

        if (child is ChildScalarNode) {
          if (child.value.trim().isEmpty) continue;
          children.add(
            LeafValueWidget(
              label: visibleLabel,
              value: child.value,
              compact: compact,
            ),
          );
          used += 1;
        } else if (child is ChildListNode) {
          final remaining = budget - used;
          final nonempty = child.items
              .asMap()
              .entries
              .where((le) => le.value.trim().isNotEmpty)
              .toList();
          final listTake = nonempty.take(remaining).toList();
          if (listTake.isEmpty) continue;
          if (visibleLabel.isEmpty) {
            for (final le in listTake) {
              children.add(
                LeafValueWidget(label: '', value: le.value, compact: compact),
              );
            }
          } else {
            children.add(
              Theme(
                data: Theme.of(
                  context,
                ).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: PageStorageKey(currentPath.join('.')),
                  initiallyExpanded: !compact,
                  title: Text(
                    visibleLabel,
                    textAlign: TextAlign.start,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  children: [
                    for (final le in listTake)
                      LeafValueWidget(
                        label: '',
                        value: le.value,
                        compact: compact,
                      ),
                  ],
                ),
              ),
            );
          }
          used += listTake.length;
        }
      }

      if (children.isEmpty) return const SizedBox.shrink();

      final hidden = total - used;
      if (hidden > 0) {
        children.add(_moreButton(context, hidden));
      }

      return _card(context, children);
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
}
