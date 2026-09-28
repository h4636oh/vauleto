import 'dart:convert';

/// Represents a value node in KeyVault.
/// Enforces a maximum nesting depth of 2 (Depth 0: Root Key -> Depth 1 -> Depth 2).
sealed class VaultNode {
  const VaultNode();

  /// Calculates the maximum depth of this node.
  int get depth;

  /// Returns true if the node conforms strictly to depth <= 2 requirements.
  bool get isValidDepth => depth <= 2;

  Map<String, dynamic> toJson();

  factory VaultNode.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String?;
    switch (type) {
      case 'scalar':
        return ScalarNode(json['value'] as String? ?? '');
      case 'list':
        final rawList = json['items'] as List<dynamic>? ?? [];
        return ListNode(rawList.map((e) => e.toString()).toList());
      case 'map':
        final rawEntries = json['entries'] as Map<String, dynamic>? ?? {};
        final map = <String, ChildNode>{};
        rawEntries.forEach((key, val) {
          map[key] = ChildNode.fromJson(val as Map<String, dynamic>);
        });
        return MapNode(map);
      default:
        return const ScalarNode('');
    }
  }

  /// Exports formatted YAML representation of this node.
  String toYamlString([int indent = 0]);

  /// Exports formatted JSON representation of this node.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Depth 1: Direct Scalar Text Value
class ScalarNode extends VaultNode {
  final String value;
  const ScalarNode(this.value);

  @override
  int get depth => 1;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'scalar',
        'value': value,
      };

  @override
  String toYamlString([int indent = 0]) {
    final prefix = ' ' * indent;
    return '$prefix$value';
  }
}

/// Depth 1: Ordered Collection of Plaintext Items
class ListNode extends VaultNode {
  final List<String> items;
  const ListNode(this.items);

  @override
  int get depth => 1;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'list',
        'items': items,
      };

  @override
  String toYamlString([int indent = 0]) {
    final prefix = ' ' * indent;
    final buffer = StringBuffer();
    for (final item in items) {
      buffer.writeln('$prefix- $item');
    }
    return buffer.toString().trimRight();
  }
}

/// Depth 1 -> Depth 2: Map of sub-keys mapping to ChildNodes
class MapNode extends VaultNode {
  final Map<String, ChildNode> entries;
  const MapNode(this.entries);

  @override
  int get depth {
    if (entries.isEmpty) return 1;
    int maxChild = 1;
    for (final child in entries.values) {
      final childD = child.depth;
      if (childD > maxChild) maxChild = childD;
    }
    return 1 + maxChild;
  }

  @override
  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    entries.forEach((k, v) {
      map[k] = v.toJson();
    });
    return {
      'type': 'map',
      'entries': map,
    };
  }

  @override
  String toYamlString([int indent = 0]) {
    final prefix = ' ' * indent;
    final buffer = StringBuffer();
    entries.forEach((key, child) {
      buffer.writeln('$prefix$key:');
      buffer.writeln(child.toYamlString(indent + 2));
    });
    return buffer.toString().trimRight();
  }
}

/// Depth 2 (Terminal Level Child Nodes under a Depth 1 sub-key)
sealed class ChildNode {
  const ChildNode();

  int get depth;

  Map<String, dynamic> toJson();

  factory ChildNode.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String?;
    switch (type) {
      case 'scalar':
        return ChildScalarNode(json['value'] as String? ?? '');
      case 'list':
        final rawList = json['items'] as List<dynamic>? ?? [];
        return ChildListNode(rawList.map((e) => e.toString()).toList());
      default:
        return const ChildScalarNode('');
    }
  }

  String toYamlString([int indent = 0]);
}

class ChildScalarNode extends ChildNode {
  final String value;
  const ChildScalarNode(this.value);

  @override
  int get depth => 1;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'scalar',
        'value': value,
      };

  @override
  String toYamlString([int indent = 0]) {
    final prefix = ' ' * indent;
    return '$prefix$value';
  }
}

class ChildListNode extends ChildNode {
  final List<String> items;
  const ChildListNode(this.items);

  @override
  int get depth => 1;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'list',
        'items': items,
      };

  @override
  String toYamlString([int indent = 0]) {
    final prefix = ' ' * indent;
    final buffer = StringBuffer();
    for (final item in items) {
      buffer.writeln('$prefix- $item');
    }
    return buffer.toString().trimRight();
  }
}
