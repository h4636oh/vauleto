import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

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

/// Decodes photos and draws PDF pages once, keeping the results in memory
/// (cleared when the vault locks).
class DocumentPages {
  static const _maxCached = 40;
  static final _cache = <String, List<DocPage>>{};
  static final _pending = <String, Future<List<DocPage>>>{};

  static String _key(VaultAttachment a) => '${a.id}:${a.dataBase64.length}';

  static Uint8List _decode(String data) =>
      base64Decode(data.contains(',') ? data.split(',').last : data);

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

  static List<DocPage>? cached(VaultAttachment a) => _cache[_key(a)];

  static Future<List<DocPage>> forAttachment(VaultAttachment a) {
    final key = _key(a);
    final hit = _cache[key];
    if (hit != null) return Future.value(hit);
    return _pending[key] ??= _load(a).then((pages) {
      _pending.remove(key);
      if (_cache.length >= _maxCached) _cache.remove(_cache.keys.first);
      _cache[key] = pages;
      return pages;
    });
  }

  static Future<List<DocPage>> _load(VaultAttachment a) async {
    final raw = _decode(a.dataBase64);
    if (!a.isPdf) return [DocPage(a, 0, raw, await _aspect(raw))];
    final drawn = await NativeBridge.renderPdfPages(raw);
    return [
      for (var i = 0; i < drawn.length; i++)
        DocPage(a, i, drawn[i], await _aspect(drawn[i])),
    ];
  }

  /// Every page of a document, attachments in their saved order.
  static Future<List<DocPage>> forEntry(VaultEntry entry) async {
    final all = await Future.wait(entry.resolvedAttachments.map(forAttachment));
    return [for (final pages in all) ...pages];
  }

  /// The pages if every attachment is already loaded, else null.
  static List<DocPage>? cachedForEntry(VaultEntry entry) {
    final out = <DocPage>[];
    for (final a in entry.resolvedAttachments) {
      final pages = _cache[_key(a)];
      if (pages == null) return null;
      out.addAll(pages);
    }
    return out;
  }

  static void clear() {
    _cache.clear();
    _pending.clear();
  }
}
