import 'vault_node.dart';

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

/// Persisted by name (see AppSettings.setSortMode); append new modes only.
enum VaultSortMode {
  recent,
  alphabetical,
  favoritesFirst,

  /// Entries with an expiry date first, soonest (already expired) first;
  /// the rest after them, most recently updated first.
  expiringSoon,
}

class VaultEntry {
  final String id;
  final String rootKey;
  final VaultNode payload;
  final List<VaultAttachment> attachments;
  final List<String> tags;
  final bool isFavorite;
  final int? expiresAt;
  final int? remindAt;
  final String? accentColor;
  final String? iconName;
  final bool isMarkdown;

  /// Label of the field shown on the home card; null picks one automatically.
  final String? cardField;

  /// Family member this document belongs to; null means unassigned (the
  /// vault's owner). Always trimmed and non-empty when set (see
  /// [normalizePerson]).
  final String? person;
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
    this.tags = const [],
    this.isFavorite = false,
    this.expiresAt,
    this.remindAt,
    this.accentColor,
    this.iconName,
    this.isMarkdown = false,
    this.cardField,
    this.person,
    /// Legacy single-attachment constructor arg — migrated into [attachments].
    String? attachedImageBase64,
    required this.createdAt,
    required this.updatedAt,
    this.attachmentsLoaded = true,
  }) : _legacyAttachedImageBase64 = attachedImageBase64;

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

  /// [name] trimmed with inner whitespace collapsed; null when empty.
  static String? normalizePerson(String? name) {
    if (name == null) return null;
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    return n.isEmpty ? null : n;
  }

  /// Whether this document belongs to [name] (case-insensitive).
  bool belongsTo(String name) =>
      person != null && person!.toLowerCase() == name.trim().toLowerCase();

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
    String? person,
    bool clearPerson = false,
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
      tags: tags ?? this.tags,
      isFavorite: isFavorite ?? this.isFavorite,
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
      remindAt: clearRemindAt ? null : (remindAt ?? this.remindAt),
      accentColor: clearAccentColor ? null : (accentColor ?? this.accentColor),
      iconName: clearIconName ? null : (iconName ?? this.iconName),
      isMarkdown: isMarkdown ?? this.isMarkdown,
      cardField: clearCardField ? null : (cardField ?? this.cardField),
      person: clearPerson ? null : (normalizePerson(person) ?? this.person),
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
        if (tags.isNotEmpty) 'tags': tags,
        'isFavorite': isFavorite,
        if (expiresAt != null) 'expiresAt': expiresAt,
        if (remindAt != null) 'remindAt': remindAt,
        if (accentColor != null) 'accentColor': accentColor,
        if (iconName != null) 'iconName': iconName,
        'isMarkdown': isMarkdown,
        if (cardField != null) 'cardField': cardField,
        if (person != null) 'person': person,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  /// Older backups and records may still carry `pinnedTileTargets` /
  /// `pinnedTileTarget` from the removed Quick Settings tile; they are ignored.
  factory VaultEntry.fromJson(Map<String, dynamic> json) {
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
      tags: tags,
      isFavorite: json['isFavorite'] as bool? ?? false,
      expiresAt: json['expiresAt'] as int?,
      remindAt: json['remindAt'] as int?,
      accentColor: json['accentColor'] as String?,
      iconName: json['iconName'] as String?,
      isMarkdown: json['isMarkdown'] as bool? ?? false,
      cardField: json['cardField'] as String?,
      person: normalizePerson(json['person'] is String ? json['person'] as String : null),
      createdAt: json['createdAt'] as int,
      updatedAt: json['updatedAt'] as int,
    );
  }

  /// Parses a backup's decoded JSON (a list of entry maps) completely, so
  /// that nothing is written when any item is bad. Throws a
  /// [FormatException] naming the first bad item (1-based).
  static List<VaultEntry> listFromBackupJson(Object? decoded) {
    if (decoded is! List) {
      throw const FormatException('Backup does not contain a list of documents');
    }
    final out = <VaultEntry>[];
    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      try {
        if (item is! Map<String, dynamic>) throw const FormatException('not an object');
        final e = VaultEntry.fromJson(item);
        if (e.id.trim().isEmpty) throw const FormatException('empty id');
        out.add(e);
      } catch (e) {
        final why = e is FormatException ? e.message : e.toString();
        throw FormatException('Document ${i + 1} of ${decoded.length} is invalid: $why');
      }
    }
    return out;
  }

  /// All non-empty leaf fields as label-value maps.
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
