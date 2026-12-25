import 'dart:typed_data';

import '../database/vault_database.dart';
import '../models/vault_entry.dart';
import 'link_data.dart';

/// A data source the link server can wipe when the session that opened it
/// ends (Browser link "Use while locked").
abstract class LinkWipeable {
  void wipe();
}

/// Reads the vault database with a key the browser's PIN (or ticket) opened
/// while Vauleto is locked. Belongs to one connection: it never touches the
/// app's own key or state (the app stays locked), and [wipe] zeroes the key
/// and drops everything decrypted when that connection ends.
class KeyedVaultLinkDataSource implements LinkDataSource, LinkWipeable {
  KeyedVaultLinkDataSource(this._key);

  Uint8List? _key;
  List<VaultEntry>? _entries;
  Map<String, List<VaultAttachment>>? _attachments;

  @override
  bool get isAvailable => _key != null;

  Uint8List get _k {
    final k = _key;
    if (k == null) throw StateError('wiped');
    return k;
  }

  /// Re-read on every listing, so edits made since show up.
  Future<List<VaultEntry>> _load({bool fresh = false}) async {
    if (!fresh && _entries != null) return _entries!;
    final read = await VaultDatabase.readAllEntries(withAttachments: false, keyBytes: _k);
    final att = await VaultDatabase.getAllAttachments(keyBytes: _k);
    if (_key == null) return const [];
    _attachments = att;
    return _entries = [for (final e in read.entries) e.copyWith(attachments: att[e.id] ?? const [])];
  }

  @override
  Future<List<LinkDoc>> listDocs() async {
    if (_key == null) return const [];
    return [for (final e in await _load(fresh: true)) linkDocOf(e)];
  }

  @override
  Future<LinkValue?> value(String id, String path) async {
    if (_key == null) return null;
    for (final e in await _load()) {
      if (e.id == id) return linkValueOf(e, path);
    }
    return null;
  }

  Future<(VaultEntry, VaultAttachment, int, int)?> _locate(String docId, String fileId) async {
    if (_key == null) return null;
    for (final e in await _load()) {
      if (e.id != docId) continue;
      final list = _attachments?[e.id] ?? const <VaultAttachment>[];
      for (var i = 0; i < list.length; i++) {
        if (list[i].id == fileId) return (e, list[i], i, list.length);
      }
    }
    return null;
  }

  @override
  Future<int?> fileSize(String docId, String fileId) async {
    final hit = await _locate(docId, fileId);
    return hit == null ? null : attachmentSize(hit.$2);
  }

  @override
  Future<LinkFile?> file(String docId, String fileId) async {
    final hit = await _locate(docId, fileId);
    return hit == null ? null : linkFileOf(hit.$1, hit.$2, hit.$3, hit.$4);
  }

  @override
  void wipe() {
    final k = _key;
    if (k != null) k.fillRange(0, k.length, 0);
    _key = null;
    _entries = null;
    _attachments = null;
  }
}
