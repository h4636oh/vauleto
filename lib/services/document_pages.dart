import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../models/vault_entry.dart';
import '../security/native_bridge.dart';

/// One viewable page of a document: a photo, or a drawn page of a PDF.
class DocPage {
  final VaultAttachment source;

  /// Page number within a PDF; 0 for photos.
  final int index;
  final Uint8List bytes;

  /// Width / height.
  final double aspect;

  const DocPage(this.source, this.index, this.bytes, this.aspect);

  bool get fromPdf => source.isPdf;

  String get dataUri => 'data:image/jpeg;base64,${base64Encode(bytes)}';
}

/// Draws pages [from] until [from] + [count] of a PDF.
typedef PdfChunkRenderer = Future<PdfRender> Function(Uint8List pdf, {required int from, required int count});

/// The pages of one document (all its attachments, in saved order), with
/// the page count known up front and the pages themselves drawn on demand.
class EntryPages {
  final List<(VaultAttachment, int)> _refs;

  EntryPages._(this._refs);

  int get length => _refs.length;
  bool get isEmpty => _refs.isEmpty;

  VaultAttachment sourceAt(int i) => _refs[i].$1;

  /// The page if it is in memory right now.
  DocPage? cachedAt(int i) {
    if (i < 0 || i >= _refs.length) return null;
    final (a, index) = _refs[i];
    return DocumentPages.cachedPage(a, index);
  }

  /// Draws (or recalls) page [i], and starts drawing the pages a little
  /// ahead so swiping on finds them ready. Null if it can't be drawn.
  Future<DocPage?> load(int i) {
    if (i < 0 || i >= _refs.length) return Future.value(null);
    final ahead = i + DocumentPages.lookahead;
    if (ahead < _refs.length && cachedAt(ahead) == null) {
      final (a, index) = _refs[ahead];
      unawaited(DocumentPages.page(a, index).catchError((_) => null));
    }
    final (a, index) = _refs[i];
    return DocumentPages.page(a, index);
  }
}

/// Decodes photos and draws PDF pages a few at a time, keeping recent pages
/// in a bounded memory cache (cleared when the vault locks). Pages pushed
/// out of the cache are simply drawn again when next needed.
class DocumentPages {
  /// PDF pages drawn per native call.
  static const chunkSize = 6;

  /// How far ahead of the page being shown to start drawing.
  static const lookahead = 3;

  static const maxCachedPages = 48;
  static const maxCachedBytes = 32 * 1024 * 1024;

  /// Draws PDF pages; tests swap in a fake.
  @visibleForTesting
  static PdfChunkRenderer renderer = _nativeRenderer;

  static Future<PdfRender> _nativeRenderer(Uint8List pdf, {required int from, required int count}) =>
      NativeBridge.renderPdfPages(pdf, from: from, count: count);

  /// Least recently used first.
  static final _pages = <String, DocPage>{};
  static int _bytes = 0;

  /// Page counts of PDFs seen so far (photos are always 1).
  static final _counts = <String, int>{};
  static final _pending = <String, Future<List<DocPage>>>{};

  /// Bumped by [clear] so loads already under way don't refill the cache.
  static int _generation = 0;

  /// The decoded bytes of the PDF drawn last, so reading on through one
  /// document doesn't decode its base64 for every chunk.
  static String? _rawKey;
  static Uint8List? _raw;

  static String _key(VaultAttachment a) => '${a.id}:${a.dataBase64.length}';
  static String _pageKey(String key, int index) => '$key#$index';

  static Uint8List _decode(String data) =>
      base64Decode(data.contains(',') ? data.split(',').last : data);

  static Uint8List _pdfBytes(VaultAttachment a, String key) {
    if (_rawKey == key && _raw != null) return _raw!;
    final raw = _decode(a.dataBase64);
    _rawKey = key;
    _raw = raw;
    return raw;
  }

  static Future<double> _aspect(Uint8List bytes) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final aspect = descriptor.width / descriptor.height;
      descriptor.dispose();
      buffer.dispose();
      return aspect.isFinite && aspect > 0 ? aspect : 1;
    } catch (_) {
      return 1;
    }
  }

  @visibleForTesting
  static int get cachedPageCountForTesting => _pages.length;

  @visibleForTesting
  static int get cachedBytesForTesting => _bytes;

  /// Page count if already known: 1 for photos, else once a PDF was opened.
  static int? cachedPageCount(VaultAttachment a) => a.isPdf ? _counts[_key(a)] : 1;

  /// Number of pages; opening a PDF for this also draws its first pages.
  static Future<int> pageCount(VaultAttachment a) async {
    if (!a.isPdf) return 1;
    final key = _key(a);
    final known = _counts[key];
    if (known != null) return known;
    await _chunk(a, key, 0);
    return _counts[key] ?? 0;
  }

  /// Page [index] of [a] if it is in memory right now.
  static DocPage? cachedPage(VaultAttachment a, int index) {
    final k = _pageKey(_key(a), index);
    final hit = _pages.remove(k);
    if (hit != null) _pages[k] = hit; // most recently used
    return hit;
  }

  /// Page [index] of [a], drawing the run of pages around it if needed.
  /// Null when there is no such page or it can't be drawn.
  static Future<DocPage?> page(VaultAttachment a, int index) async {
    final hit = cachedPage(a, index);
    if (hit != null) return hit;
    if (index < 0) return null;
    final key = _key(a);
    if (!a.isPdf) {
      if (index != 0) return null;
      final pages = await _chunk(a, key, 0);
      return pages.firstOrNull;
    }
    final count = _counts[key];
    if (count != null && index >= count) return null;
    final start = index - index % chunkSize;
    final pages = await _chunk(a, key, start);
    for (final p in pages) {
      if (p.index == index) return p;
    }
    return null;
  }

  /// Draws the pages from [start] (photos: the photo), deduplicating
  /// concurrent requests for the same run.
  static Future<List<DocPage>> _chunk(VaultAttachment a, String key, int start) {
    final pendingKey = '$key@$start';
    final existing = _pending[pendingKey];
    if (existing != null) return existing;
    final generation = _generation;
    final future = _draw(a, key, start).then((pages) {
      if (generation == _generation) {
        for (final p in pages) {
          _put(_pageKey(key, p.index), p);
        }
      }
      return pages;
    }).whenComplete(() {
      if (generation == _generation) _pending.remove(pendingKey);
    });
    return _pending[pendingKey] = future;
  }

  static Future<List<DocPage>> _draw(VaultAttachment a, String key, int start) async {
    if (!a.isPdf) {
      final raw = _decode(a.dataBase64);
      return [DocPage(a, 0, raw, await _aspect(raw))];
    }
    final generation = _generation;
    final drawn = await renderer(_pdfBytes(a, key), from: start, count: chunkSize);
    // A later chunk failing must not hide pages already known to exist.
    if (generation == _generation && (drawn.pageCount > 0 || !_counts.containsKey(key))) {
      _counts[key] = drawn.pageCount;
    }
    final aspects = drawn.aspects;
    return [
      for (var i = 0; i < drawn.pages.length; i++)
        DocPage(a, start + i, drawn.pages[i], aspects?[i] ?? await _aspect(drawn.pages[i])),
    ];
  }

  static void _put(String k, DocPage page) {
    final old = _pages.remove(k);
    if (old != null) _bytes -= old.bytes.length;
    _pages[k] = page;
    _bytes += page.bytes.length;
    while (_pages.length > 1 && (_pages.length > maxCachedPages || _bytes > maxCachedBytes)) {
      final oldest = _pages.keys.first;
      _bytes -= _pages.remove(oldest)!.bytes.length;
    }
  }

  /// The first page as a one-item list (empty if it can't be drawn), for
  /// thumbnails.
  static Future<List<DocPage>> forAttachment(VaultAttachment a) async {
    final first = await page(a, 0);
    return first == null ? const [] : [first];
  }

  /// What [forAttachment] would give, if known without waiting; else null.
  static List<DocPage>? cached(VaultAttachment a) {
    final first = cachedPage(a, 0);
    if (first != null) return [first];
    return cachedPageCount(a) == 0 ? const [] : null;
  }

  /// Every page of a document, attachments in their saved order. Waits
  /// only for page counts (and so the first pages of each PDF).
  static Future<EntryPages> forEntry(VaultEntry entry) async {
    final attachments = entry.resolvedAttachments;
    final counts = await Future.wait(attachments.map(pageCount));
    return _entryPages(attachments, counts);
  }

  /// The document's pages if every page count is already known, else null.
  static EntryPages? cachedForEntry(VaultEntry entry) {
    final attachments = entry.resolvedAttachments;
    final counts = <int>[];
    for (final a in attachments) {
      final n = cachedPageCount(a);
      if (n == null) return null;
      counts.add(n);
    }
    return _entryPages(attachments, counts);
  }

  static EntryPages _entryPages(List<VaultAttachment> attachments, List<int> counts) => EntryPages._([
        for (var i = 0; i < attachments.length; i++)
          for (var p = 0; p < counts[i]; p++) (attachments[i], p),
      ]);

  static void clear() {
    _generation++;
    _pages.clear();
    _bytes = 0;
    _counts.clear();
    _pending.clear();
    _rawKey = null;
    _raw = null;
  }
}
