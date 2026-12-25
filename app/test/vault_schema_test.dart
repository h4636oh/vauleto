import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/models/vault_entry.dart';

void main() {
  group('VaultNode Depth & Schema Validation', () {
    test('ScalarNode depth is 1 and valid', () {
      const node = ScalarNode('Hello World');
      expect(node.depth, equals(1));
      expect(node.isValidDepth, isTrue);
    });

    test('ListNode depth is 1 and valid', () {
      const node = ListNode(['Item 1', 'Item 2']);
      expect(node.depth, equals(1));
      expect(node.isValidDepth, isTrue);
    });

    test('MapNode with ChildScalarNode & ChildListNode depth is 2 and valid', () {
      const node = MapNode({
        'SubKey A': ChildScalarNode('Value A'),
        'SubKey B': ChildListNode(['Val 1', 'Val 2']),
      });
      expect(node.depth, equals(2));
      expect(node.isValidDepth, isTrue);
    });

    test('YAML serialization outputs clean formatted YAML string', () {
      const node = MapNode({
        'Driver License': ChildScalarNode('DL12345678'),
        'Emergency Contacts': ChildListNode(['Mom', 'Dad']),
      });

      final yaml = node.toYamlString();
      expect(yaml, contains('Driver License:'));
      expect(yaml, contains('DL12345678'));
      expect(yaml, contains('- Mom'));
      expect(yaml, contains('- Dad'));
    });

    test('VaultEntry.fromJson ignores pinned targets from old data', () {
      final entry = VaultEntry.fromJson({
        'id': '101',
        'rootKey': 'Identity Documents',
        'payload': const MapNode({
          'Passport': ChildScalarNode('P987654321'),
        }).toJson(),
        'pinnedTileTargets': [
          {'path': ['Identity Documents', 'Passport'], 'listIndex': null},
        ],
        'pinnedTileTarget': {'path': ['Identity Documents', 'Passport']},
        'createdAt': 1000,
        'updatedAt': 1000,
      });

      expect(entry.rootKey, equals('Identity Documents'));
      final json = entry.toJson();
      expect(json.containsKey('pinnedTileTargets'), isFalse);
      expect(json.containsKey('pinnedTileTarget'), isFalse);
    });

    test('VaultEntry attachedImageBase64 serializes and deserializes correctly', () {
      const entry = VaultEntry(
        id: '202',
        rootKey: 'ID Card Photo',
        payload: ScalarNode('Front side scan'),
        attachedImageBase64: 'data:image/jpeg;base64,QUJDREVGR0g=',
        createdAt: 2000,
        updatedAt: 2000,
      );

      final jsonMap = entry.toJson();
      expect(jsonMap['attachedImageBase64'], equals('data:image/jpeg;base64,QUJDREVGR0g='));

      final reconstructed = VaultEntry.fromJson(jsonMap);
      expect(reconstructed.attachedImageBase64, equals('data:image/jpeg;base64,QUJDREVGR0g='));
    });
  });
}
