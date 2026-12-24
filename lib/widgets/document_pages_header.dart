import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../services/document_pages.dart';
import 'document_widgets.dart';
import 'loading_indicator.dart';
import 'media_viewer_dialog.dart';
import 'page_indicator.dart';

/// Swipeable pages at the top of a document: photos and PDF pages, each
/// shown whole on a plain surface, with one small page indicator at the
/// bottom. The strip keeps one height for every page and while loading, so
/// nothing below it jumps. Tapping a page opens the full-screen viewer,
/// which also offers opening a PDF in another app.
class DocumentPagesHeader extends StatefulWidget {
  final VaultEntry entry;

  /// Opens a PDF in another app: offered in the full-screen viewer on PDF
  /// pages, and used when a PDF page can't be drawn here.
  final void Function(VaultAttachment pdf) onOpenPdf;

  const DocumentPagesHeader({super.key, required this.entry, required this.onOpenPdf});

  @override
  State<DocumentPagesHeader> createState() => _DocumentPagesHeaderState();
}

class _DocumentPagesHeaderState extends State<DocumentPagesHeader> {
  EntryPages? _ready;
  int _page = 0;

  /// Bumped per load so a slow, outdated load can't replace a newer one.
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DocumentPagesHeader old) {
    super.didUpdateWidget(old);
    if (old.entry != widget.entry) _load();
  }

  void _load() {
    final id = ++_loadId;
    _ready = DocumentPages.cachedForEntry(widget.entry);
    if (_ready != null) {
      if (_page >= _ready!.length) _page = 0;
      return;
    }
    DocumentPages.forEntry(widget.entry).then((p) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _ready = p;
        if (_page >= p.length) _page = 0;
      });
    }, onError: (_) {
      if (!mounted || id != _loadId) return;
      setState(() => _ready = DocumentPages.cachedForEntry(widget.entry));
    });
  }

  /// Fixed for a given screen: tall enough for a portrait page to read,
  /// short enough to leave the fields in view.
  double _height(double width) {
    final max = (MediaQuery.sizeOf(context).height * 0.42).clamp(220.0, 400.0);
    return (width * 0.8).clamp(200.0, max);
  }

  void _openViewer(EntryPages pages, int index) {
    MediaViewerDialog.show(
      context,
      pageCount: pages.length,
      loadPage: (i) async => (await pages.load(i))?.bytes,
      cachedPage: (i) => pages.cachedAt(i)?.bytes,
      initialPage: index,
      title: widget.entry.rootKey,
      openPdf: (i) {
        final source = pages.sourceAt(i);
        return source.isPdf ? () => widget.onOpenPdf(source) : null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pages = _ready;

    return LayoutBuilder(
      builder: (context, box) {
        final height = _height(box.maxWidth);

        final Widget strip;
        if (pages == null) {
          strip = Container(color: cs.surfaceContainerHigh, alignment: Alignment.center, child: const LoadingIndicator.small());
        } else if (pages.isEmpty) {
          // Nothing could be drawn (e.g. a damaged PDF): fall back to the icon.
          strip = Container(
            color: cs.surfaceContainerHigh,
            alignment: Alignment.center,
            child: DocumentThumb(entry: widget.entry, size: 72),
          );
        } else {
          // The indicator sits over the pages, so the strip keeps one
          // height whatever the page count.
          strip = Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                itemCount: pages.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (ctx, i) {
                  final source = pages.sourceAt(i);
                  return _LazyTile(
                    key: ValueKey('${source.id}:$i'),
                    pages: pages,
                    index: i,
                    onTap: () => _openViewer(pages, i),
                    onOpenPdf: source.isPdf ? () => widget.onOpenPdf(source) : null,
                  );
                },
              ),
              if (pages.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 10,
                  child: Center(child: PageIndicator(count: pages.length, current: _page)),
                ),
            ],
          );
        }

        final first = pages?.cachedAt(0);
        return Hero(
          tag: 'doc-thumb-${widget.entry.id}',
          flightShuttleBuilder: (ctx, anim, dir, from, to) => AnimatedBuilder(
            animation: anim,
            builder: (ctx, _) => ClipRRect(
              borderRadius: BorderRadius.circular(14 + 6 * anim.value),
              child: first != null
                  ? Image.memory(first.bytes, fit: BoxFit.cover, gaplessPlayback: true)
                  : ColoredBox(color: cs.surfaceContainerHigh),
            ),
          ),
          child: SizedBox(
            height: height,
            child: ClipRRect(borderRadius: BorderRadius.circular(20), child: strip),
          ),
        );
      },
    );
  }
}

/// One page of the strip, drawn when it first comes into view.
class _LazyTile extends StatefulWidget {
  final EntryPages pages;
  final int index;
  final VoidCallback onTap;
  final VoidCallback? onOpenPdf;
  const _LazyTile({super.key, required this.pages, required this.index, required this.onTap, this.onOpenPdf});

  @override
  State<_LazyTile> createState() => _LazyTileState();
}

class _LazyTileState extends State<_LazyTile> {
  DocPage? _page;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _page = widget.pages.cachedAt(widget.index);
    // Even when this page is ready, asking keeps the next ones coming.
    widget.pages.load(widget.index).then((p) {
      if (!mounted || identical(p, _page)) return;
      setState(() => p == null ? _failed = true : _page = p);
    }, onError: (_) {
      if (mounted && _page == null) setState(() => _failed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final page = _page;
    if (page != null) {
      return _PageTile(page: page, onTap: widget.onTap);
    }
    // Still drawing: just the plain surface. A page that can't be drawn
    // shows a quiet icon; a PDF one then opens in another app.
    return GestureDetector(
      onTap: _failed ? (widget.onOpenPdf ?? widget.onTap) : null,
      child: Container(
        color: cs.surfaceContainerHigh,
        alignment: Alignment.center,
        child: _failed ? Icon(Icons.broken_image_rounded, size: 40, color: cs.onSurfaceVariant) : null,
      ),
    );
  }
}

class _PageTile extends StatelessWidget {
  final DocPage page;
  final VoidCallback onTap;
  const _PageTile({required this.page, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      onTap: onTap,
      child: ColoredBox(
        color: cs.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Image.memory(
            page.bytes,
            fit: BoxFit.contain,
            cacheWidth: (MediaQuery.sizeOf(context).width * dpr).round(),
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }
}
