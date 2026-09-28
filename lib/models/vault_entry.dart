import 'vault_node.dart';

class PinnedTarget {
  final List<String> path;
  final int? listIndex;

  const PinnedTarget({
    required this.path,
    this.listIndex,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        'listIndex': listIndex,
      };

  factory PinnedTarget.fromJson(Map<String, dynamic> json) {
    return PinnedTarget(
      path: (json['path'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      listIndex: json['listIndex'] as int?,
    );
  }
}

class VaultEntry {
  final String id;
  final String rootKey;
  final VaultNode payload;
  final String? attachedImageBase64;
  final List<PinnedTarget> pinnedTileTargets;
  final int createdAt;
  final int updatedAt;

  const VaultEntry({
    required this.id,
    required this.rootKey,
    required this.payload,
    this.attachedImageBase64,
    this.pinnedTileTargets = const [],
    PinnedTarget? pinnedTileTarget,
    required this.createdAt,
    required this.updatedAt,
  }) : _legacyPinnedTileTarget = pinnedTileTarget;

  final PinnedTarget? _legacyPinnedTileTarget;

  PinnedTarget? get pinnedTileTarget =>
      pinnedTileTargets.isNotEmpty ? pinnedTileTargets.first : _legacyPinnedTileTarget;

  List<PinnedTarget> get pinnedTargets {
    if (pinnedTileTargets.isNotEmpty) return pinnedTileTargets;
    if (_legacyPinnedTileTarget != null) return [_legacyPinnedTileTarget];
    return const [];
  }

  VaultEntry copyWith({
    String? id,
    String? rootKey,
    VaultNode? payload,
    String? attachedImageBase64,
    bool clearAttachedImage = false,
    List<PinnedTarget>? pinnedTileTargets,
    PinnedTarget? pinnedTileTarget,
    bool clearPinnedTarget = false,
    int? createdAt,
    int? updatedAt,
  }) {
    return VaultEntry(
      id: id ?? this.id,
      rootKey: rootKey ?? this.rootKey,
      payload: payload ?? this.payload,
      attachedImageBase64: clearAttachedImage ? null : (attachedImageBase64 ?? this.attachedImageBase64),
      pinnedTileTargets: clearPinnedTarget ? const [] : (pinnedTileTargets ?? this.pinnedTileTargets),
      pinnedTileTarget: clearPinnedTarget ? null : (pinnedTileTarget ?? _legacyPinnedTileTarget),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'rootKey': rootKey,
        'payload': payload.toJson(),
        if (attachedImageBase64 != null) 'attachedImageBase64': attachedImageBase64,
        if (pinnedTargets.isNotEmpty) 'pinnedTileTargets': pinnedTargets.map((e) => e.toJson()).toList(),
        if (pinnedTileTarget != null) 'pinnedTileTarget': pinnedTileTarget!.toJson(),
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory VaultEntry.fromJson(Map<String, dynamic> json) {
    List<PinnedTarget> targets = [];
    if (json['pinnedTileTargets'] != null) {
      targets = (json['pinnedTileTargets'] as List<dynamic>)
          .map((e) => PinnedTarget.fromJson(e as Map<String, dynamic>))
          .toList();
    } else if (json['pinnedTileTarget'] != null) {
      targets = [PinnedTarget.fromJson(json['pinnedTileTarget'] as Map<String, dynamic>)];
    }

    return VaultEntry(
      id: json['id'] as String,
      rootKey: json['rootKey'] as String,
      payload: VaultNode.fromJson(json['payload'] as Map<String, dynamic>),
      attachedImageBase64: json['attachedImageBase64'] as String?,
      pinnedTileTargets: targets,
      pinnedTileTarget: json['pinnedTileTarget'] != null
          ? PinnedTarget.fromJson(json['pinnedTileTarget'] as Map<String, dynamic>)
          : null,
      createdAt: json['createdAt'] as int,
      updatedAt: json['updatedAt'] as int,
    );
  }

  /// Resolves the value for a specific target
  String? resolvePinnedValueForTarget(PinnedTarget target) {
    if (target.path.isEmpty) return null;

    final subPath = target.path.first == rootKey ? target.path.sublist(1) : target.path;

    if (subPath.isEmpty) {
      if (payload is ScalarNode) return (payload as ScalarNode).value;
      if (payload is ListNode) {
        final list = (payload as ListNode).items;
        if (target.listIndex != null && target.listIndex! < list.length) {
          return list[target.listIndex!];
        }
        return list.join('\n');
      }
      return payload.toYamlString();
    }

    if (payload is MapNode) {
      final entries = (payload as MapNode).entries;
      final childKey = subPath.first;
      final child = entries[childKey];
      if (child == null) return null;

      if (child is ChildScalarNode) return child.value;
      if (child is ChildListNode) {
        final items = child.items;
        if (target.listIndex != null && target.listIndex! < items.length) {
          return items[target.listIndex!];
        }
        return items.join('\n');
      }
    }

    return null;
  }

  /// Evaluates target value string for Quick Tile clipboard copy
  String? resolvePinnedValue() {
    final firstTarget = pinnedTargets.firstOrNull;
    if (firstTarget == null) return null;
    return resolvePinnedValueForTarget(firstTarget);
  }

  /// Resolves all pinned targets into label-value maps
  List<Map<String, String>> resolveAllPinnedTargets() {
    final List<Map<String, String>> list = [];
    for (final target in pinnedTargets) {
      final val = resolvePinnedValueForTarget(target);
      if (val != null && val.isNotEmpty) {
        final subLabel = target.path.length > 1 ? target.path.sublist(1).join(' > ') : target.path.first;
        final indexSuffix = target.listIndex != null ? ' [${target.listIndex! + 1}]' : '';
        final fullLabel = '$rootKey > $subLabel$indexSuffix';
        list.add({
          'label': fullLabel,
          'value': val,
          'entryId': id,
        });
      }
    }
    return list;
  }
}
