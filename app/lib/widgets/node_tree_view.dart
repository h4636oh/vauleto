import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import 'field_selection.dart';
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

  // Selection ids of the rows, shared by [leavesOf] and the rows built.
  static String _rootId() => 'f';
  static String _rootItemId(int i) => 'f[$i]';
  static String _keyId(String key) => 'f.$key';
  static String _keyItemId(String key, int i) => 'f.$key[$i]';

  static String _visible(String key) =>
      key.replaceAll('\u200b', '').trim().isEmpty ? '' : key;

  /// Every row this view shows, in screen order, labelled as copied or
  /// shared text should call them (a list's items take the list's label).
  static List<FieldLeaf> leavesOf(VaultEntry entry) {
    final node = entry.payload;
    if (node is ScalarNode) {
      if (node.value.trim().isEmpty) return const [];
      return [FieldLeaf(id: _rootId(), label: '', value: node.value)];
    }
    if (node is ListNode) {
      return [
        for (final e in node.items.asMap().entries)
          if (e.value.trim().isNotEmpty)
            FieldLeaf(id: _rootItemId(e.key), label: '', value: e.value),
      ];
    }
    if (node is MapNode) {
      final out = <FieldLeaf>[];
      for (final e in node.entries.entries) {
        final label = _visible(e.key);
        final child = e.value;
        if (child is ChildScalarNode) {
          if (child.value.trim().isEmpty) continue;
          out.add(
            FieldLeaf(id: _keyId(e.key), label: label, value: child.value),
          );
        } else if (child is ChildListNode) {
          for (final le in child.items.asMap().entries) {
            if (le.value.trim().isEmpty) continue;
            out.add(
              FieldLeaf(
                id: _keyItemId(e.key, le.key),
                label: label,
                value: le.value,
              ),
            );
          }
        }
      }
      return out;
    }
    return const [];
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
          selectionId: _rootId(),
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
        for (final e in items)
          LeafValueWidget(
            label: '',
            value: e.value,
            selectionId: _rootItemId(e.key),
          ),
      ]);
    }

    if (node is MapNode) {
      if (countLeaves(node) == 0) return const SizedBox.shrink();
      final children = <Widget>[];

      for (final e in node.entries.entries) {
        final subKey = e.key;
        final child = e.value;
        final currentPath = [...path, subKey];

        final visibleLabel = _visible(subKey);

        if (child is ChildScalarNode) {
          if (child.value.trim().isEmpty) continue;
          children.add(
            LeafValueWidget(
              label: visibleLabel,
              value: child.value,
              selectionId: _keyId(subKey),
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
                LeafValueWidget(
                  label: '',
                  value: le.value,
                  selectionId: _keyItemId(subKey, le.key),
                ),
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
                        selectionId: _keyItemId(subKey, le.key),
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
