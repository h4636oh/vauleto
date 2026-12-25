import 'dart:convert';
import 'dart:typed_data';

import '../database/vault_database.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../services/document_pages.dart';
import '../widgets/document_widgets.dart' show primaryField, tagLabel;

/// One field as listed to the browser: a [path] to ask for and a [label] to
/// show. Never carries the value.
class LinkField {
  final String path;
  final String label;
  const LinkField(this.path, this.label);
  Map<String, Object?> toJson() => {'path': path, 'label': label};
}

/// A scan (photo or PDF) as listed to the browser: metadata only, no bytes.
class LinkFileInfo {
  final String id;
  final String name;
  final String kind; // 'image' | 'pdf'
  final String mime;
  final int size;
  final int? pages;
  const LinkFileInfo({
    required this.id,
    required this.name,
    required this.kind,
    required this.mime,
    required this.size,
    this.pages,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'mime': mime,
        'size': size,
        if (pages != null) 'pages': pages,
      };
}

class LinkDoc {
  final String id;
  final String title;
  final String? person;
  final List<String> tags;
  final List<LinkField> fields;
  final List<LinkFileInfo> files;

  /// True when the phone has not decrypted this document's scans yet.
  final bool filesPending;

  /// Path of the field most people copy (see [primaryField]); may be null.
  final String? primary;

  const LinkDoc({
    required this.id,
    required this.title,
    this.person,
    this.tags = const [],
    this.fields = const [],
    this.files = const [],
    this.filesPending = false,
    this.primary,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        if (person != null) 'person': person,
        'tags': tags,
        if (primary != null) 'primary': primary,
        'fields': [for (final f in fields) f.toJson()],
        'files': [for (final f in files) f.toJson()],
        if (filesPending) 'filesPending': true,
      };
}

class LinkValue {
  final String label;
  final String value;
  const LinkValue(this.label, this.value);
}

/// A scan's bytes, decoded only when the browser asks for it.
class LinkFile {
  final String name;
  final String kind;
  final String mime;
  final Uint8List bytes;
  const LinkFile(this.name, this.kind, this.mime, this.bytes);
}

/// What the link server may read from the vault.
abstract class LinkDataSource {
  /// False once the vault locks; the server then stops.
  bool get isAvailable;
  Future<List<LinkDoc>> listDocs();
  Future<LinkValue?> value(String id, String path);

  /// Size of a scan without decoding it (null: no such scan). Lets the server
  /// refuse oversized files before decoding them.
  Future<int?> fileSize(String docId, String fileId);
  Future<LinkFile?> file(String docId, String fileId);
}

class _Field {
  final String path; // full searchable label, unique within a document
  final String docLabel; // label as documentFields() gives it ('' at the root)
  final String value;
  const _Field(this.path, this.docLabel, this.value);
}

List<_Field> _fieldsOf(VaultEntry e) {
  final prefix = '${e.rootKey} > ';
  return [
    for (final m in e.resolveAllSearchableFields())
      _Field(
        m['label'] ?? '',
        (m['label'] ?? '').startsWith(prefix) ? m['label']!.substring(prefix.length) : '',
        m['value'] ?? '',
      ),
  ];
}

/// Label shown in the browser: the field label, or the full path for
/// root-level values (e.g. "Wi-Fi [2]").
String _shownLabel(_Field f) => f.docLabel.isEmpty ? f.path : f.docLabel;

// ------------------------------------------------------------ attachments --

/// MIME type from a `data:<mime>;base64,` prefix; photos default to JPEG.
String attachmentMime(VaultAttachment a) {
  final d = a.dataBase64;
  if (d.startsWith('data:')) {
    final end = d.indexOf(';');
    final comma = d.indexOf(',');
    final stop = end > 0 && (comma < 0 || end < comma) ? end : comma;
    if (stop > 5) return d.substring(5, stop).toLowerCase();
  }
  return 'image/jpeg';
}

String attachmentKind(VaultAttachment a) =>
    attachmentMime(a) == 'application/pdf' ? 'pdf' : 'image';

/// Decoded size from the base64 length (no decoding).
int attachmentSize(VaultAttachment a) {
  final d = a.dataBase64;
  final start = d.startsWith('data:') ? d.indexOf(',') + 1 : 0;
  var len = d.length - start;
  if (len <= 0) return 0;
  var pad = 0;
  if (d.endsWith('==')) {
    pad = 2;
  } else if (d.endsWith('=')) {
    pad = 1;
  }
  len = len * 3 ~/ 4 - pad;
  return len < 0 ? 0 : len;
}

Uint8List attachmentBytes(VaultAttachment a) {
  final d = a.dataBase64;
  return base64Decode(d.startsWith('data:') ? d.substring(d.indexOf(',') + 1) : d);
}

String _extFor(String mime) => switch (mime) {
      'application/pdf' => 'pdf',
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/gif' => 'gif',
      'image/heic' => 'heic',
      _ => 'jpg',
    };

/// File name for the browser: the attachment's own name, else
/// "(title) (n).(ext)"; never contains path separators or control characters.
String attachmentFileName(VaultEntry e, VaultAttachment a, int index, int count) {
  final ext = _extFor(attachmentMime(a));
  var base = (a.name ?? '').trim();
  if (base.isEmpty) {
    base = count > 1 ? '${e.rootKey} ${index + 1}' : e.rootKey;
  }
  base = base.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), '_').trim();
  if (base.isEmpty) base = 'scan';
  if (base.length > 80) base = base.substring(0, 80);
  return base.toLowerCase().endsWith('.$ext') ? base : '$base.$ext';
}

List<LinkFileInfo> linkFilesOf(VaultEntry e) {
  final list = e.resolvedAttachments;
  return [
    for (var i = 0; i < list.length; i++)
      LinkFileInfo(
        id: list[i].id,
        name: attachmentFileName(e, list[i], i, list.length),
        kind: attachmentKind(list[i]),
        mime: attachmentMime(list[i]),
        size: attachmentSize(list[i]),
        pages: list[i].isPdf ? DocumentPages.cachedPageCount(list[i]) : null,
      ),
  ];
}

LinkDoc linkDocOf(VaultEntry e) {
  final fields = _fieldsOf(e);
  final p = primaryField(e);
  String? primary;
  if (p != null) {
    for (final f in fields) {
      if (f.docLabel == p.label && f.value == p.value) {
        primary = f.path;
        break;
      }
    }
  }
  return LinkDoc(
    id: e.id,
    title: e.rootKey,
    person: e.person,
    tags: [for (final t in e.tags) tagLabel(t)],
    fields: [for (final f in fields) LinkField(f.path, _shownLabel(f))],
    files: e.attachmentsLoaded ? linkFilesOf(e) : const [],
    filesPending: !e.attachmentsLoaded,
    primary: primary,
  );
}

LinkValue? linkValueOf(VaultEntry e, String path) {
  for (final f in _fieldsOf(e)) {
    if (f.path == path) return LinkValue(_shownLabel(f), f.value);
  }
  return null;
}

(VaultEntry, VaultAttachment, int, int)? _findAttachment(VaultEntry e, List<VaultAttachment> list, String fileId) {
  for (var i = 0; i < list.length; i++) {
    if (list[i].id == fileId) return (e, list[i], i, list.length);
  }
  return null;
}

LinkFile linkFileOf(VaultEntry e, VaultAttachment a, int index, int count) => LinkFile(
      attachmentFileName(e, a, index, count),
      attachmentKind(a),
      attachmentMime(a),
      attachmentBytes(a),
    );

// ---------------------------------------------------------------- sources --

/// Reads the live vault state on every request, so edits show up at once and
/// nothing is cached in the server.
class VaultLinkDataSource implements LinkDataSource {
  final VaultState Function() read;

  /// [VaultNotifier.attachmentsReady]: scans decrypt in the background after
  /// unlock; listing waits for them (briefly).
  final Future<void> Function()? attachmentsReady;

  /// Reads one document's scans from the database when they are not in
  /// memory yet (defaults to [VaultDatabase.getAttachments]).
  final Future<List<VaultAttachment>> Function(String recordId) loadAttachments;

  VaultLinkDataSource(
    this.read, {
    this.attachmentsReady,
    Future<List<VaultAttachment>> Function(String recordId)? loadAttachments,
  }) : loadAttachments = loadAttachments ?? VaultDatabase.getAttachments;

  @override
  bool get isAvailable => read().isAppUnlocked;

  Future<void> _waitForAttachments() async {
    final ready = attachmentsReady;
    if (ready == null || read().entries.every((e) => e.attachmentsLoaded)) return;
    try {
      await ready().timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  @override
  Future<List<LinkDoc>> listDocs() async {
    if (!read().isAppUnlocked) return const [];
    await _waitForAttachments();
    final s = read();
    if (!s.isAppUnlocked) return const [];
    return [for (final e in s.entries) linkDocOf(e)];
  }

  @override
  Future<LinkValue?> value(String id, String path) async {
    final s = read();
    if (!s.isAppUnlocked) return null;
    for (final e in s.entries) {
      if (e.id == id) return linkValueOf(e, path);
    }
    return null;
  }

  Future<(VaultEntry, VaultAttachment, int, int)?> _locate(String docId, String fileId) async {
    final s = read();
    if (!s.isAppUnlocked) return null;
    for (final e in s.entries) {
      if (e.id != docId) continue;
      final list = e.attachmentsLoaded ? e.resolvedAttachments : await loadAttachments(e.id);
      if (!read().isAppUnlocked) return null;
      return _findAttachment(e, list, fileId);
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
}

/// Fixed documents for tests.
class StaticLinkDataSource implements LinkDataSource {
  final List<VaultEntry> entries;
  @override
  bool isAvailable = true;
  StaticLinkDataSource(this.entries);

  @override
  Future<List<LinkDoc>> listDocs() async => [for (final e in entries) linkDocOf(e)];

  @override
  Future<LinkValue?> value(String id, String path) async {
    for (final e in entries) {
      if (e.id == id) return linkValueOf(e, path);
    }
    return null;
  }

  (VaultEntry, VaultAttachment, int, int)? _locate(String docId, String fileId) {
    for (final e in entries) {
      if (e.id == docId) return _findAttachment(e, e.resolvedAttachments, fileId);
    }
    return null;
  }

  @override
  Future<int?> fileSize(String docId, String fileId) async {
    final hit = _locate(docId, fileId);
    return hit == null ? null : attachmentSize(hit.$2);
  }

  @override
  Future<LinkFile?> file(String docId, String fileId) async {
    final hit = _locate(docId, fileId);
    return hit == null ? null : linkFileOf(hit.$1, hit.$2, hit.$3, hit.$4);
  }
}
