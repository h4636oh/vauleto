// Shared sample data for the link tests (not a test file itself).
import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';

/// A real 64x40 JPEG (coral with a stripe) so browsers can decode it.
final Uint8List samplePhotoJpeg = () {
  final im = img.Image(width: 64, height: 40);
  img.fill(im, color: img.ColorRgb8(250, 110, 90));
  img.fillRect(im, x1: 0, y1: 16, x2: 63, y2: 23, color: img.ColorRgb8(255, 255, 255));
  return img.encodeJpg(im, quality: 90);
}();

final Uint8List samplePdf = Uint8List.fromList(utf8.encode(
  '%PDF-1.4\n1 0 obj <</Type /Catalog /Pages 2 0 R>> endobj\n'
  '2 0 obj <</Type /Pages /Kids [] /Count 0>> endobj\ntrailer <</Root 1 0 R>>\n%%EOF\n',
));

/// Deterministic pseudo-random bytes (not compressible, not all-equal).
Uint8List patternBytes(int n, int seed) {
  final out = Uint8List(n);
  var x = seed;
  for (var i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    out[i] = x >> 16;
  }
  return out;
}

/// 3 MiB PDF-typed file: many chunks.
final Uint8List sampleBigPdf = () {
  final b = patternBytes(3 * 1024 * 1024, 7);
  b.setAll(0, utf8.encode('%PDF-1.4\n'));
  return b;
}();

/// 5 MiB: above the 4 MiB cap the tests set.
final Uint8List sampleHugeFile = patternBytes(5 * 1024 * 1024, 9);

String _dataUri(String mime, Uint8List bytes) => 'data:$mime;base64,${base64Encode(bytes)}';

final List<VaultAttachment> _passportScans = [
  VaultAttachment(id: 'att-photo', dataBase64: _dataUri('image/jpeg', samplePhotoJpeg), createdAt: 1),
  VaultAttachment(id: 'att-pdf', dataBase64: _dataUri('application/pdf', samplePdf), name: 'Passport scan', createdAt: 2),
];

final List<VaultAttachment> _bigScans = [
  VaultAttachment(id: 'att-big', dataBase64: _dataUri('application/pdf', sampleBigPdf), createdAt: 3),
  VaultAttachment(id: 'att-huge', dataBase64: _dataUri('image/jpeg', sampleHugeFile), createdAt: 4),
];

List<VaultEntry> sampleEntries() => [
      VaultEntry(
        id: 'doc-passport',
        rootKey: 'Passport',
        payload: const MapNode({
          'Number': ChildScalarNode('P1234567'),
          'Expiry': ChildScalarNode('2030-01-01'),
          'Emails': ChildListNode(['a@example.com', 'b@example.com']),
        }),
        tags: const ['ids'],
        person: 'Asha',
        attachments: _passportScans,
        createdAt: 1,
        updatedAt: 1,
      ),
      const VaultEntry(
        id: 'doc-wifi',
        rootKey: 'Wi-Fi',
        payload: ScalarNode('hunter2-secret'),
        createdAt: 2,
        updatedAt: 2,
      ),
      VaultEntry(
        id: 'doc-archive',
        rootKey: 'Archive',
        payload: const MapNode({'Note': ChildScalarNode('big files')}),
        attachments: _bigScans,
        createdAt: 3,
        updatedAt: 3,
      ),
    ];
