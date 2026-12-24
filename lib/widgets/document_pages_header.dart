import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../services/document_pages.dart';
import 'document_widgets.dart';
import 'loading_indicator.dart';
import 'media_viewer_dialog.dart';
import 'motion.dart';

/// Swipeable pages at the top of a document: photos and PDF pages, each
/// shown whole. The strip keeps one height for every page and while
/// loading, so nothing below it jumps; spare space shows a blurred copy of
/// the page.
class DocumentPagesHeader extends StatefulWidget {
  final VaultEntry entry;

  /// Opens a PDF in another app; shown as a button on PDF pages.
  final void Function(VaultAttachment pdf) onOpenPdf;

  const DocumentPagesHeader({super.key, required this.entry, required this.onOpenPdf});

  @override
  State<DocumentPagesHeader> createState() => _DocumentPagesHeaderState();
}

class _DocumentPagesHeaderState extends State<DocumentPagesHeader> {
  /// Beyond this many pages the indicator shows only "n / N".
  static const _maxDots = 8;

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
    );
  }

  Widget _indicator(ColorScheme cs, int count) {
    final fg = cs.onInverseSurface;
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.inverseSurface.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(12),
        ),
        child: count <= _maxDots
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < count; i++)
                    AnimatedContainer(
                      duration: VauletoMotion.fast,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _page ? 16 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == _page ? fg : fg.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              )
            : Text(
                '${_page + 1} / $count',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg),
              ),
      ),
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
          // The page indicator sits over the pages, so the strip keeps one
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
                Positioned(left: 0, right: 0, bottom: 10, child: Center(child: _indicator(cs, pages.length))),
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
      return _PageTile(page: page, onTap: widget.onTap, onOpenPdf: widget.onOpenPdf);
    }
    return GestureDetector(
      onTap: _failed ? widget.onOpenPdf : null,
      child: Container(
        color: cs.surfaceContainerHigh,
        alignment: Alignment.center,
        child: _failed
            ? Icon(Icons.broken_image_rounded, size: 48, color: cs.onSurfaceVariant)
            : const LoadingIndicator.small(),
      ),
    );
  }
}

class _PageTile extends StatelessWidget {
  final DocPage page;
  final VoidCallback onTap;
  final VoidCallback? onOpenPdf;
  const _PageTile({required this.page, required this.onTap, this.onOpenPdf});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Backdrop: the same page, blurred, fills any spare space.
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24, tileMode: TileMode.decal),
            child: Image.memory(page.bytes, fit: BoxFit.cover, cacheWidth: 96, gaplessPlayback: true),
          ),
          ColoredBox(color: cs.surface.withValues(alpha: 0.35)),
          Image.memory(
            page.bytes,
            fit: BoxFit.contain,
            cacheWidth: (MediaQuery.sizeOf(context).width * dpr).round(),
            gaplessPlayback: true,
          ),
          if (onOpenPdf != null)
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: cs.inverseSurface.withValues(alpha: 0.75),
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: onOpenPdf,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.picture_as_pdf_rounded, size: 16, color: cs.onInverseSurface),
                        const SizedBox(width: 4),
                        Icon(Icons.open_in_new_rounded, size: 14, color: cs.onInverseSurface),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
