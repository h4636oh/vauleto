import 'package:flutter_test/flutter_test.dart';
import 'package:keyvault/models/vault_node.dart';
import 'package:keyvault/models/vault_entry.dart';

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

    test('PinnedTarget resolves correct target value for Quick Settings Tile', () {
      const entry = VaultEntry(
        id: '101',
        rootKey: 'Identity Documents',
        payload: MapNode({
          'Passport': ChildScalarNode('P987654321'),
          'Backup Codes': ChildListNode(['CODE-A', 'CODE-B']),
        }),
        pinnedTileTarget: PinnedTarget(
          path: ['Identity Documents', 'Passport'],
        ),
        createdAt: 1000,
        updatedAt: 1000,
      );

      final val = entry.resolvePinnedValue();
      expect(val, equals('P987654321'));

      final listEntry = entry.copyWith(
        pinnedTileTarget: const PinnedTarget(
          path: ['Identity Documents', 'Backup Codes'],
          listIndex: 1,
        ),
      );
      expect(listEntry.resolvePinnedValue(), equals('CODE-B'));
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
