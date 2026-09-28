import 'package:flutter/material.dart';
import '../models/vault_node.dart';
import '../security/native_bridge.dart';

class NodeSelectorDialog extends StatelessWidget {
  final String title;
  final VaultNode node;

  const NodeSelectorDialog({
    super.key,
    required this.title,
    required this.node,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: Text('Copy Node: $title'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: const Icon(Icons.code_rounded),
              title: const Text('Copy as Clean YAML'),
              subtitle: const Text('Structured YAML representation'),
              onTap: () {
                Navigator.of(context).pop();
                NativeBridge.copySensitiveText(
                  label: '$title (YAML)',
                  text: node.toYamlString(),
                );
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.data_object_rounded),
              title: const Text('Copy as Clean JSON'),
              subtitle: const Text('Formatted JSON payload'),
              onTap: () {
                Navigator.of(context).pop();
                NativeBridge.copySensitiveText(
                  label: '$title (JSON)',
                  text: node.toJsonString(),
                );
              },
            ),
            if (node is ListNode) ...[
              const Divider(),
              Text(
                'Copy Specific Item:',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
              ...((node as ListNode).items.asMap().entries.map((e) {
                final idx = e.key;
                final item = e.value;
                return ListTile(
                  dense: true,
                  title: Text('Item [${idx + 1}]: $item'),
                  trailing: const Icon(Icons.copy_rounded, size: 16),
                  onTap: () {
                    Navigator.of(context).pop();
                    NativeBridge.copySensitiveText(
                      label: '$title [${idx + 1}]',
                      text: item,
                    );
                  },
                );
              })),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
