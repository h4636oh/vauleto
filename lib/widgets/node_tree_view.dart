import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import 'leaf_value_widget.dart';

class NodeTreeView extends StatelessWidget {
  final VaultEntry entry;

  const NodeTreeView({super.key, required this.entry});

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
      return _card(context, [
        for (final e in items) LeafValueWidget(label: '', value: e.value),
      ]);
    }

    if (node is MapNode) {
      if (countLeaves(node) == 0) return const SizedBox.shrink();
      final children = <Widget>[];

      for (final e in node.entries.entries) {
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
            ),
          );
        } else if (child is ChildListNode) {
          final listTake = child.items
              .asMap()
              .entries
              .where((le) => le.value.trim().isNotEmpty)
              .toList();
          if (listTake.isEmpty) continue;
          if (visibleLabel.isEmpty) {
            for (final le in listTake) {
              children.add(
                LeafValueWidget(label: '', value: le.value),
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
                  initiallyExpanded: true,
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
                      ),
                  ],
                ),
              ),
            );
          }
        }
      }

      if (children.isEmpty) return const SizedBox.shrink();

      return _card(context, children);
    }

    return const SizedBox.shrink();
  }
}
