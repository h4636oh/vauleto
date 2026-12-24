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

class VaultAttachment {
  final String id;
  final String dataBase64;
  final String? name;
  final int createdAt;

  const VaultAttachment({
    required this.id,
    required this.dataBase64,
    this.name,
    required this.createdAt,
  });

  bool get isPdf => dataBase64.startsWith('data:application/pdf');

  Map<String, dynamic> toJson() => {
        'id': id,
        'dataBase64': dataBase64,
        if (name != null) 'name': name,
        'createdAt': createdAt,
      };

  factory VaultAttachment.fromJson(Map<String, dynamic> json) {
    return VaultAttachment(
      id: json['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
      dataBase64: json['dataBase64'] as String? ?? '',
      name: json['name'] as String?,
      createdAt: json['createdAt'] as int? ?? 0,
    );
  }
}

enum VaultSortMode { recent, alphabetical, favoritesFirst }

class VaultEntry {
  final String id;
  final String rootKey;
  final VaultNode payload;
  final List<VaultAttachment> attachments;
  final List<PinnedTarget> pinnedTileTargets;
  final List<String> tags;
  final bool isFavorite;
  final int? expiresAt;
  final int? remindAt;
  final String? accentColor;
  final String? iconName;
  final bool isMarkdown;

  /// Label of the field shown on the home card; null picks one automatically.
  final String? cardField;
  final int createdAt;
  final int updatedAt;

  /// Transient, never serialized: false while the vault is still decrypting
  /// this entry's attachments in the background, in which case [attachments]
  /// is empty only because it has not been read yet. Saving such an entry
  /// leaves its stored attachments untouched.
  final bool attachmentsLoaded;

  const VaultEntry({
    required this.id,
    required this.rootKey,
    required this.payload,
    this.attachments = const [],
    this.pinnedTileTargets = const [],
    PinnedTarget? pinnedTileTarget,
    this.tags = const [],
    this.isFavorite = false,
    this.expiresAt,
    this.remindAt,
    this.accentColor,
    this.iconName,
    this.isMarkdown = false,
    this.cardField,
    /// Legacy single-attachment constructor arg — migrated into [attachments].
    String? attachedImageBase64,
    required this.createdAt,
    required this.updatedAt,
    this.attachmentsLoaded = true,
  })  : _legacyPinnedTileTarget = pinnedTileTarget,
        _legacyAttachedImageBase64 = attachedImageBase64;

  final PinnedTarget? _legacyPinnedTileTarget;
  final String? _legacyAttachedImageBase64;

  List<VaultAttachment> get resolvedAttachments {
    if (attachments.isNotEmpty) return attachments;
    final legacy = _legacyAttachedImageBase64;
    if (legacy == null || legacy.isEmpty) return const [];
    return [
      VaultAttachment(
        id: 'legacy-$id',
        dataBase64: legacy,
        createdAt: createdAt,
      ),
    ];
  }

  /// Backward-compatible primary attachment (first).
  String? get attachedImageBase64 {
    final list = resolvedAttachments;
    return list.isEmpty ? null : list.first.dataBase64;
  }

  PinnedTarget? get pinnedTileTarget =>
      pinnedTileTargets.isNotEmpty ? pinnedTileTargets.first : _legacyPinnedTileTarget;

  List<PinnedTarget> get pinnedTargets {
    if (pinnedTileTargets.isNotEmpty) return pinnedTileTargets;
    if (_legacyPinnedTileTarget != null) return [_legacyPinnedTileTarget];
    return const [];
  }

  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().millisecondsSinceEpoch >= expiresAt!;
  }

  bool get isExpiringSoon {
    if (expiresAt == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final week = const Duration(days: 7).inMilliseconds;
    return expiresAt! >= now && expiresAt! - now <= week;
  }

  VaultEntry copyWith({
    String? id,
    String? rootKey,
    VaultNode? payload,
    List<VaultAttachment>? attachments,
    bool clearAttachments = false,
    String? attachedImageBase64,
    bool clearAttachedImage = false,
    List<PinnedTarget>? pinnedTileTargets,
    PinnedTarget? pinnedTileTarget,
    bool clearPinnedTarget = false,
    List<String>? tags,
    bool? isFavorite,
    int? expiresAt,
    bool clearExpiresAt = false,
    int? remindAt,
    bool clearRemindAt = false,
    String? accentColor,
    bool clearAccentColor = false,
    String? iconName,
    bool clearIconName = false,
    bool? isMarkdown,
    String? cardField,
    bool clearCardField = false,
    int? createdAt,
    int? updatedAt,
    bool? attachmentsLoaded,
  }) {
    // Passing attachments explicitly means the caller knows the full list.
    final attachmentsGiven = clearAttachments ||
        clearAttachedImage ||
        attachments != null ||
        attachedImageBase64 != null;
    List<VaultAttachment> nextAttachments;
    if (clearAttachments || clearAttachedImage) {
      nextAttachments = const [];
    } else if (attachments != null) {
      nextAttachments = attachments;
    } else if (attachedImageBase64 != null) {
      nextAttachments = [
        VaultAttachment(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          dataBase64: attachedImageBase64,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ];
    } else {
      nextAttachments = this.attachments.isNotEmpty
          ? this.attachments
          : resolvedAttachments;
    }

    return VaultEntry(
      id: id ?? this.id,
      rootKey: rootKey ?? this.rootKey,
      payload: payload ?? this.payload,
      attachments: nextAttachments,
      pinnedTileTargets: clearPinnedTarget ? const [] : (pinnedTileTargets ?? this.pinnedTileTargets),
      pinnedTileTarget: clearPinnedTarget ? null : (pinnedTileTarget ?? _legacyPinnedTileTarget),
      tags: tags ?? this.tags,
      isFavorite: isFavorite ?? this.isFavorite,
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
      remindAt: clearRemindAt ? null : (remindAt ?? this.remindAt),
      accentColor: clearAccentColor ? null : (accentColor ?? this.accentColor),
      iconName: clearIconName ? null : (iconName ?? this.iconName),
      isMarkdown: isMarkdown ?? this.isMarkdown,
      cardField: clearCardField ? null : (cardField ?? this.cardField),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      attachmentsLoaded:
          attachmentsLoaded ?? (attachmentsGiven ? true : this.attachmentsLoaded),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'rootKey': rootKey,
        'payload': payload.toJson(),
        if (resolvedAttachments.isNotEmpty)
          'attachments': resolvedAttachments.map((e) => e.toJson()).toList(),
        // Keep legacy key for older backup importers.
        if (attachedImageBase64 != null) 'attachedImageBase64': attachedImageBase64,
        if (pinnedTargets.isNotEmpty) 'pinnedTileTargets': pinnedTargets.map((e) => e.toJson()).toList(),
        if (pinnedTileTarget != null) 'pinnedTileTarget': pinnedTileTarget!.toJson(),
        if (tags.isNotEmpty) 'tags': tags,
        'isFavorite': isFavorite,
        if (expiresAt != null) 'expiresAt': expiresAt,
        if (remindAt != null) 'remindAt': remindAt,
        if (accentColor != null) 'accentColor': accentColor,
        if (iconName != null) 'iconName': iconName,
        'isMarkdown': isMarkdown,
        if (cardField != null) 'cardField': cardField,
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

    List<VaultAttachment> attachments = [];
    if (json['attachments'] is List) {
      attachments = (json['attachments'] as List<dynamic>)
          .map((e) => VaultAttachment.fromJson(e as Map<String, dynamic>))
          .where((a) => a.dataBase64.isNotEmpty)
          .toList();
    }
    final legacyAttach = json['attachedImageBase64'] as String?;
    if (attachments.isEmpty && legacyAttach != null && legacyAttach.isNotEmpty) {
      attachments = [
        VaultAttachment(
          id: 'legacy-${json['id']}',
          dataBase64: legacyAttach,
          createdAt: json['createdAt'] as int? ?? 0,
        ),
      ];
    }

    final rawTags = json['tags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString().trim()).where((t) => t.isNotEmpty).toList()
        : <String>[];

    return VaultEntry(
      id: json['id'] as String,
      rootKey: json['rootKey'] as String,
      payload: VaultNode.fromJson(json['payload'] as Map<String, dynamic>),
      attachments: attachments,
      pinnedTileTargets: targets,
      pinnedTileTarget: json['pinnedTileTarget'] != null
          ? PinnedTarget.fromJson(json['pinnedTileTarget'] as Map<String, dynamic>)
          : null,
      tags: tags,
      isFavorite: json['isFavorite'] as bool? ?? false,
      expiresAt: json['expiresAt'] as int?,
      remindAt: json['remindAt'] as int?,
      accentColor: json['accentColor'] as String?,
      iconName: json['iconName'] as String?,
      isMarkdown: json['isMarkdown'] as bool? ?? false,
      cardField: json['cardField'] as String?,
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

  /// All searchable leaf fields for the Vauleto Keyboard (not just pinned).
  List<Map<String, String>> resolveAllSearchableFields() {
    final List<Map<String, String>> list = [];

    void add(String label, String value) {
      final v = value.trim();
      if (v.isEmpty) return;
      list.add({'label': label, 'value': v, 'entryId': id});
    }

    if (payload is ScalarNode) {
      add(rootKey, (payload as ScalarNode).value);
    } else if (payload is ListNode) {
      final items = (payload as ListNode).items;
      for (var i = 0; i < items.length; i++) {
        add('$rootKey [${i + 1}]', items[i]);
      }
    } else if (payload is MapNode) {
      (payload as MapNode).entries.forEach((key, child) {
        final visible = key.replaceAll('\u200b', '').trim();
        final label = visible.isEmpty ? rootKey : '$rootKey > $visible';
        if (child is ChildScalarNode) {
          add(label, child.value);
        } else if (child is ChildListNode) {
          for (var i = 0; i < child.items.length; i++) {
            add('$label [${i + 1}]', child.items[i]);
          }
        }
      });
    }
    return list;
  }
}
