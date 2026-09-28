import 'package:flutter/material.dart';
import '../models/vault_node.dart';

enum VaultNodeType { scalar, list, map }

class NodeEditorWidget extends StatefulWidget {
  final VaultNode initialNode;
  final ValueChanged<VaultNode> onChanged;

  const NodeEditorWidget({
    super.key,
    required this.initialNode,
    required this.onChanged,
  });

  @override
  State<NodeEditorWidget> createState() => _NodeEditorWidgetState();
}

class _NodeEditorWidgetState extends State<NodeEditorWidget> {
  late VaultNodeType _selectedType;
  final TextEditingController _scalarController = TextEditingController();
  final List<TextEditingController> _listControllers = [];
  final List<MapEntry<TextEditingController, dynamic>> _mapEntries = [];

  @override
  void initState() {
    super.initState();
    _populateFromNode(widget.initialNode);
  }

  void _populateFromNode(VaultNode node) {
    if (node is ScalarNode) {
      _selectedType = VaultNodeType.scalar;
      _scalarController.text = node.value;
    } else if (node is ListNode) {
      _selectedType = VaultNodeType.list;
      _listControllers.clear();
      for (final item in node.items) {
        _listControllers.add(TextEditingController(text: item));
      }
      if (_listControllers.isEmpty) {
        _listControllers.add(TextEditingController());
      }
    } else if (node is MapNode) {
      _selectedType = VaultNodeType.map;
      _mapEntries.clear();
      node.entries.forEach((key, child) {
        final keyCtrl = TextEditingController(text: key);
        if (child is ChildScalarNode) {
          final valCtrl = TextEditingController(text: child.value);
          _mapEntries.add(MapEntry(keyCtrl, valCtrl));
        } else if (child is ChildListNode) {
          final listCtrls = child.items.map((i) => TextEditingController(text: i)).toList();
          if (listCtrls.isEmpty) listCtrls.add(TextEditingController());
          _mapEntries.add(MapEntry(keyCtrl, listCtrls));
        }
      });
      if (_mapEntries.isEmpty) {
        _mapEntries.add(MapEntry(TextEditingController(), TextEditingController()));
      }
    }
  }

  void _notifyChange() {
    VaultNode node;
    switch (_selectedType) {
      case VaultNodeType.scalar:
        node = ScalarNode(_scalarController.text);
        break;
      case VaultNodeType.list:
        node = ListNode(_listControllers.map((c) => c.text).toList());
        break;
      case VaultNodeType.map:
        final map = <String, ChildNode>{};
        for (final entry in _mapEntries) {
          final key = entry.key.text.trim();
          if (key.isEmpty) continue;
          final val = entry.value;
          if (val is TextEditingController) {
            map[key] = ChildScalarNode(val.text);
          } else if (val is List<TextEditingController>) {
            map[key] = ChildListNode(val.map((c) => c.text).toList());
          }
        }
        node = MapNode(map);
        break;
    }
    widget.onChanged(node);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Structure Type',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        SegmentedButton<VaultNodeType>(
          segments: const [
            ButtonSegment(
              value: VaultNodeType.scalar,
              label: Text('Text'),
              icon: Icon(Icons.title_rounded),
            ),
            ButtonSegment(
              value: VaultNodeType.list,
              label: Text('List'),
              icon: Icon(Icons.format_list_bulleted_rounded),
            ),
            ButtonSegment(
              value: VaultNodeType.map,
              label: Text('Group (Map)'),
              icon: Icon(Icons.account_tree_rounded),
            ),
          ],
          selected: {_selectedType},
          onSelectionChanged: (set) {
            setState(() {
              _selectedType = set.first;
              if (_selectedType == VaultNodeType.list && _listControllers.isEmpty) {
                _listControllers.add(TextEditingController());
              }
              if (_selectedType == VaultNodeType.map && _mapEntries.isEmpty) {
                _mapEntries.add(MapEntry(TextEditingController(), TextEditingController()));
              }
              _notifyChange();
            });
          },
        ),
        const SizedBox(height: 16),
        if (_selectedType == VaultNodeType.scalar) ...[
          TextField(
            controller: _scalarController,
            decoration: const InputDecoration(
              labelText: 'Secret Value String',
              hintText: 'e.g. MySuperSecretPassword123',
            ),
            maxLines: 3,
            onChanged: (_) => _notifyChange(),
          ),
        ] else if (_selectedType == VaultNodeType.list) ...[
          ..._listControllers.asMap().entries.map((e) {
            final idx = e.key;
            final ctrl = e.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: ctrl,
                      decoration: InputDecoration(
                        labelText: 'Item [${idx + 1}]',
                      ),
                      onChanged: (_) => _notifyChange(),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () {
                      setState(() {
                        _listControllers.removeAt(idx);
                        _notifyChange();
                      });
                    },
                  ),
                ],
              ),
            );
          }),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add List Item'),
            onPressed: () {
              setState(() {
                _listControllers.add(TextEditingController());
                _notifyChange();
              });
            },
          ),
        ] else if (_selectedType == VaultNodeType.map) ...[
          Material(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nested Dictionary (Sub-Keys up to Depth 2)',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 8),
                ..._mapEntries.asMap().entries.map((e) {
                  final idx = e.key;
                  final entry = e.value;
                  final keyCtrl = entry.key;
                  final val = entry.value;

                  final isChildList = val is List<TextEditingController>;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: keyCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Sub-Key Name',
                                  hintText: 'e.g. Driver License Number',
                                ),
                                onChanged: (_) => _notifyChange(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(isChildList ? 'List' : 'Value'),
                              selected: isChildList,
                              onSelected: (selected) {
                                setState(() {
                                  if (selected) {
                                    _mapEntries[idx] = MapEntry(
                                      keyCtrl,
                                      [TextEditingController()],
                                    );
                                  } else {
                                    _mapEntries[idx] = MapEntry(
                                      keyCtrl,
                                      TextEditingController(),
                                    );
                                  }
                                  _notifyChange();
                                });
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () {
                                setState(() {
                                  _mapEntries.removeAt(idx);
                                  _notifyChange();
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (!isChildList) ...[
                          TextField(
                            controller: val as TextEditingController,
                            decoration: const InputDecoration(
                              labelText: 'Sub-Key Value',
                            ),
                            onChanged: (_) => _notifyChange(),
                          ),
                        ] else ...[
                          ...(val.asMap().entries.map((le) {
                            final lidx = le.key;
                            final lctrl = le.value;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4.0),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: lctrl,
                                      decoration: InputDecoration(
                                        labelText: 'Item [${lidx + 1}]',
                                      ),
                                      onChanged: (_) => _notifyChange(),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                    onPressed: () {
                                      setState(() {
                                        val.removeAt(lidx);
                                        _notifyChange();
                                      });
                                    },
                                  ),
                                ],
                              ),
                            );
                          })),
                          TextButton.icon(
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Add Sub-List Item'),
                            onPressed: () {
                              setState(() {
                                val.add(TextEditingController());
                                _notifyChange();
                              });
                            },
                          ),
                        ],
                      ],
                    ),
                  );
                }),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add Sub-Key Field'),
                  onPressed: () {
                    setState(() {
                      _mapEntries.add(MapEntry(TextEditingController(), TextEditingController()));
                      _notifyChange();
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      ],
      ],
    );
  }
}
