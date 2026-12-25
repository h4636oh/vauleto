import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/security/native_bridge.dart';
import 'package:vauleto/services/document_pages.dart';

/// Pretends every PDF has [pages] pages; records each call.
class FakeRenderer {
  final int pages;
  final int pageBytes;
  final calls = <(int, int)>[];
  FakeRenderer(this.pages, {this.pageBytes = 10});

  Future<PdfRender> call(Uint8List pdf, {required int from, required int count}) async {
    calls.add((from, count));
    await Future<void>.delayed(Duration.zero);
    final end = (from + count).clamp(0, pages);
    return PdfRender(
      pageCount: pages,
      pages: [for (var i = from; i < end; i++) Uint8List(pageBytes)..[0] = i % 256],
      aspects: [for (var i = from; i < end; i++) 0.7],
    );
  }
}

VaultAttachment pdf(String id) =>
    VaultAttachment(id: id, dataBase64: 'data:application/pdf;base64,JVBERg==', createdAt: 0);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRenderer fake;

  setUp(() {
    DocumentPages.clear();
    fake = FakeRenderer(100);
    DocumentPages.renderer = fake.call;
  });

  test('page count comes with the first chunk only', () async {
    final a = pdf('a');
    expect(DocumentPages.cachedPageCount(a), isNull);
    expect(await DocumentPages.pageCount(a), 100);
    expect(fake.calls, [(0, DocumentPages.chunkSize)]);
    expect(DocumentPages.cachedPageCount(a), 100);
    expect(DocumentPages.cachedPage(a, 5), isNotNull);
    expect(DocumentPages.cachedPage(a, 6), isNull);
  });

  test('pages load lazily in aligned chunks, concurrent requests deduped', () async {
    final a = pdf('a');
    final results = await Future.wait([
      DocumentPages.page(a, 50),
      DocumentPages.page(a, 51),
      DocumentPages.page(a, 53),
    ]);
    expect(results.map((p) => p!.index), [50, 51, 53]);
    expect(fake.calls, [(48, DocumentPages.chunkSize)]);
    expect(results.first!.bytes[0], 50);

    // Already cached: no new render.
    await DocumentPages.page(a, 49);
    expect(fake.calls.length, 1);

    // Past the end.
    expect(await DocumentPages.page(a, 100), isNull);
  });

  test('cache stays bounded and evicted pages are drawn again', () async {
    final a = pdf('a');
    for (var i = 0; i < 100; i += DocumentPages.chunkSize) {
      await DocumentPages.page(a, i);
      expect(DocumentPages.cachedPageCountForTesting, lessThanOrEqualTo(DocumentPages.maxCachedPages));
    }
    expect(DocumentPages.cachedPage(a, 0), isNull);
    final before = fake.calls.length;
    expect((await DocumentPages.page(a, 0))!.index, 0);
    expect(fake.calls.length, before + 1);
  });

  test('cache is bounded by bytes', () async {
    fake = FakeRenderer(100, pageBytes: DocumentPages.maxCachedBytes ~/ 10);
    DocumentPages.renderer = fake.call;
    final a = pdf('a');
    for (var i = 0; i < 60; i += DocumentPages.chunkSize) {
      await DocumentPages.page(a, i);
    }
    expect(DocumentPages.cachedBytesForTesting, lessThanOrEqualTo(DocumentPages.maxCachedBytes));
    expect(DocumentPages.cachedPageCountForTesting, lessThanOrEqualTo(10));
  });

  test('entry pages span attachments and prefetch ahead', () async {
    final entry = VaultEntry(
      id: 'e',
      rootKey: 'Doc',
      payload: const ScalarNode(''),
      attachments: [pdf('a'), pdf('b')],
      createdAt: 0,
      updatedAt: 0,
    );
    expect(DocumentPages.cachedForEntry(entry), isNull);
    final pages = await DocumentPages.forEntry(entry);
    expect(pages.length, 200);
    expect(pages.sourceAt(99).id, 'a');
    expect(pages.sourceAt(100).id, 'b');
    expect(DocumentPages.cachedForEntry(entry)!.length, 200);

    // Showing page 3 of a chunk starts drawing the next chunk.
    fake.calls.clear();
    await pages.load(DocumentPages.chunkSize - DocumentPages.lookahead);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(fake.calls, [(DocumentPages.chunkSize, DocumentPages.chunkSize)]);
    expect(pages.cachedAt(DocumentPages.chunkSize), isNotNull);
    expect((await pages.load(102))!.source.id, 'b');
  });

  test('unreadable PDF has no pages', () async {
    DocumentPages.renderer = (_, {required from, required count}) async => PdfRender.empty;
    final a = pdf('bad');
    expect(await DocumentPages.pageCount(a), 0);
    expect(DocumentPages.cached(a), isEmpty);
    expect(await DocumentPages.forAttachment(a), isEmpty);
  });

  test('clear drops loads still in flight', () async {
    final a = pdf('a');
    final pending = DocumentPages.page(a, 0);
    DocumentPages.clear();
    expect(await pending, isNotNull);
    expect(DocumentPages.cachedPage(a, 0), isNull);
    expect(DocumentPages.cachedPageCount(a), isNull);
  });
}
