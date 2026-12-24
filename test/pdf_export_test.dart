import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/services/pdf_export.dart';

Uint8List _jpeg(int w, int h) => img.encodeJpg(img.Image(width: w, height: h));
Uint8List _png(int w, int h) => img.encodePng(img.Image(width: w, height: h));

Uint8List _pdfWithPages(int n) {
  final doc = PdfDocument();
  for (var i = 0; i < n; i++) {
    doc.pages.add().graphics.drawString('Page $i', PdfStandardFont(PdfFontFamily.helvetica, 12));
  }
  final bytes = Uint8List.fromList(doc.saveSync());
  doc.dispose();
  return bytes;
}

int _pageCount(Uint8List bytes) {
  final doc = PdfDocument(inputBytes: bytes);
  final n = doc.pages.count;
  doc.dispose();
  return n;
}

VaultEntry _entry() => VaultEntry(
      id: 'p1',
      rootKey: 'Passport',
      payload: const MapNode({
        'Number': ChildScalarNode('X1234567'),
        'Name': ChildScalarNode('Jane Doe — Müller'),
        'Visas​': ChildListNode(['US', 'JP']),
        'Empty': ChildScalarNode('  '),
      }),
      tags: const ['travel'],
      expiresAt: DateTime(2030, 5, 1).millisecondsSinceEpoch,
      attachments: [
        VaultAttachment(id: 'a', dataBase64: 'data:image/jpeg;base64,${base64Encode(_jpeg(40, 30))}', createdAt: 0),
        VaultAttachment(id: 'b', dataBase64: 'data:application/pdf;base64,${base64Encode(_pdfWithPages(3))}', createdAt: 0),
        VaultAttachment(id: 'c', dataBase64: 'data:image/png;base64,${base64Encode(_png(20, 50))}', createdAt: 0),
      ],
      createdAt: 0,
      updatedAt: 0,
    );

void main() {
  test('input: fields in order, blanks dropped, invisible markers stripped', () {
    final input = PdfExport.inputFor(_entry(), includeText: true, attachmentIds: const {});
    expect(input.title, 'Passport');
    expect(input.fields.map((f) => f.$1), ['Number', 'Name', 'Visas']);
    expect(input.fields.last.$2, contains('US'));
    expect(input.subtitleParts.join(' '), contains('Expires'));
    expect(input.attachments, isEmpty);
  });

  test('details page + photo + 3 PDF pages + photo = 6 pages', () {
    final input = PdfExport.inputFor(_entry(), includeText: true, attachmentIds: const {'a', 'b', 'c'});
    final bytes = PdfExport.buildSync(input);
    expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(_pageCount(bytes), 6);
  });

  test('text off, only the PDF attachment = 3 pages', () {
    final input = PdfExport.inputFor(_entry(), includeText: false, attachmentIds: const {'b'});
    expect(_pageCount(PdfExport.buildSync(input)), 3);
  });

  test('long notes paginate', () {
    final input = PdfExportInput(title: 'Notes', notes: List.generate(400, (i) => 'Line $i').join('\n'));
    expect(_pageCount(PdfExport.buildSync(input)), greaterThan(1));
  });

  test('a damaged PDF becomes a notice page instead of failing', () {
    final input = PdfExportInput(
      title: '',
      attachments: [PdfExportAttachment(isPdf: true, bytes: Uint8List.fromList(utf8.encode('not a pdf')))],
    );
    expect(_pageCount(PdfExport.buildSync(input)), 1);
  });

  test('nothing selected throws', () {
    expect(() => PdfExport.buildSync(const PdfExportInput(title: '')), throwsStateError);
  });

  test('build() on a background isolate gives the same page count', () async {
    final input = PdfExport.inputFor(_entry(), includeText: true, attachmentIds: const {'a', 'b'});
    expect(_pageCount(await PdfExport.build(input)), 5);
  });

  test('system font only when the text needs it', () {
    expect(PdfExport.needsUnicodeFont(const PdfExportInput(title: 'Müller — 12 · •')), isFalse);
    expect(PdfExport.needsUnicodeFont(const PdfExportInput(title: 'x', fields: [('Name', 'Иван')])), isTrue);
  });

  test('non-Latin text with built-in fonts does not fail', () {
    final bytes = PdfExport.buildSync(const PdfExportInput(title: 'राम 山田', notes: 'Ελληνικά'));
    expect(_pageCount(bytes), 1);
  });
}
