// Shared sample data for the link tests (not a test file itself).
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';

List<VaultEntry> sampleEntries() => [
      const VaultEntry(
        id: 'doc-passport',
        rootKey: 'Passport',
        payload: MapNode({
          'Number': ChildScalarNode('P1234567'),
          'Expiry': ChildScalarNode('2030-01-01'),
          'Emails': ChildListNode(['a@example.com', 'b@example.com']),
        }),
        tags: ['ids'],
        person: 'Asha',
        createdAt: 1,
        updatedAt: 1,
      ),
      const VaultEntry(
        id: 'doc-wifi',
        rootKey: 'Wi-Fi',
        payload: ScalarNode('hunter2-secret'),
        createdAt: 2,
        updatedAt: 2,
      ),
    ];
