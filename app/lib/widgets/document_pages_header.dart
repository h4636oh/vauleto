import 'dart:typed_data';
import 'dart:ui' show lerpDouble;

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

  const DocumentPagesHeader({
    super.key,
    required this.entry,
    required this.onOpenPdf,
  });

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
    DocumentPages.forEntry(widget.entry).then(
      (p) {
        if (!mounted || id != _loadId) return;
        setState(() {
          _ready = p;
          if (_page >= p.length) _page = 0;
        });
      },
      onError: (_) {
        if (!mounted || id != _loadId) return;
        setState(() => _ready = DocumentPages.cachedForEntry(widget.entry));
      },
    );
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
          strip = Container(
            color: cs.surfaceContainerHigh,
            alignment: Alignment.center,
            child: const LoadingIndicator.small(),
          );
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
                    onOpenPdf: source.isPdf
                        ? () => widget.onOpenPdf(source)
                        : null,
                  );
                },
              ),
              if (pages.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 10,
                  child: Center(
                    child: PageIndicator(count: pages.length, current: _page),
                  ),
                ),
            ],
          );
        }

        return DocumentHero(
          entry: widget.entry,
          radius: DocumentHero.detailRadius,
          child: SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(DocumentHero.detailRadius),
              child: strip,
            ),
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
  const _LazyTile({
    super.key,
    required this.pages,
    required this.index,
    required this.onTap,
    this.onOpenPdf,
  });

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
    widget.pages
        .load(widget.index)
        .then(
          (p) {
            if (!mounted || identical(p, _page)) return;
            setState(() => p == null ? _failed = true : _page = p);
          },
          onError: (_) {
            if (mounted && _page == null) setState(() => _failed = true);
          },
        );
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
        child: _failed
            ? Icon(
                Icons.broken_image_rounded,
                size: 40,
                color: cs.onSurfaceVariant,
              )
            : null,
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
    // Fills the strip (edges may be cut off; tap shows the whole page), in
    // the same decode the hero flight lands on, so nothing re-lays out.
    return GestureDetector(
      onTap: onTap,
      child: ColoredBox(
        color: cs.surfaceContainerHigh,
        child: Image(
          image: DocumentHero.imageFor(
            page.bytes,
            DocumentHero.decodeWidth(context),
          ),
          fit: BoxFit.cover,
          alignment: DocumentHero.alignmentFor(page.source),
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}

/// The preview a document flies between its home card and its page: the
/// card's thumbnail grows into the page strip (and back), always filling
/// its box (BoxFit.cover, edges may be cut off) while the box's rect and
/// corner radius tween linearly, so nothing jumps or overshoots.
///
/// Both ends and the flight draw the same [ImageProvider] (the first page,
/// decoded at screen width), and [prepare] decodes it before the page is
/// pushed, so the image is there on the flight's first frame.
class DocumentHero extends StatelessWidget {
  final VaultEntry entry;

  /// Corner radius of [child] at this end; the flight tweens between ends.
  final double radius;
  final Widget child;

  const DocumentHero({
    super.key,
    required this.entry,
    required this.radius,
    required this.child,
  });

  /// The home card thumbnail's corner radius ([DocumentThumb]'s default).
  static const double cardRadius = 14;

  /// The detail page strip's corner radius.
  static const double detailRadius = 20;

  static String tagFor(VaultEntry entry) => 'doc-thumb-${entry.id}';

  /// What the card shows: the first photo, else the first PDF's first page
  /// (as [DocumentThumb] picks).
  static VaultAttachment? sourceFor(VaultEntry entry) {
    final attachments = entry.resolvedAttachments;
    return attachments.where((a) => !a.isPdf).firstOrNull ??
        attachments.where((a) => a.isPdf).firstOrNull;
  }

  /// PDF pages show their top (the title), photos their middle.
  static Alignment alignmentFor(VaultAttachment source) =>
      source.isPdf ? Alignment.topCenter : Alignment.center;

  /// One decode size for the strip and the flight: the screen's width.
  static int decodeWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width *
              MediaQuery.devicePixelRatioOf(context))
          .round();

  /// Same key for the same bytes and width, so every user hits one cache entry.
  static ImageProvider imageFor(Uint8List bytes, int width) =>
      ResizeImage.resizeIfNeeded(width, null, MemoryImage(bytes));

  /// Draws and decodes what the flight and the page's first frame show,
  /// waiting at most [timeout]; the page opens regardless.
  static Future<void> prepare(
    BuildContext context,
    VaultEntry entry, {
    Duration timeout = const Duration(milliseconds: 250),
  }) async {
    final source = sourceFor(entry);
    if (source == null) return;
    final width = decodeWidth(context);
    Future<void> decode(DocPage? page) async {
      if (page == null || !context.mounted) return;
      await precacheImage(imageFor(page.bytes, width), context);
    }

    Future<void> work() async {
      // Page counts too, so the strip is laid out on its first frame.
      final pages = DocumentPages.forEntry(entry);
      await decode(await DocumentPages.page(source, 0));
      final ready = await pages;
      if (!ready.isEmpty) await decode(await ready.load(0));
    }

    try {
      await work().timeout(timeout);
    } catch (_) {
      // Too slow or not drawable: the flight shows the surface instead.
    }
  }

  static Tween<Rect?> _rectTween(Rect? begin, Rect? end) =>
      RectTween(begin: begin, end: end);

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: tagFor(entry),
      createRectTween: _rectTween,
      flightShuttleBuilder: _shuttle,
      child: child,
    );
  }

  static Widget _shuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromContext,
    BuildContext toContext,
  ) {
    final from = fromContext.findAncestorWidgetOfExactType<DocumentHero>();
    final to = toContext.findAncestorWidgetOfExactType<DocumentHero>();
    // The animation reads 0 at the card and 1 on the page, both ways.
    final card = direction == HeroFlightDirection.push ? from : to;
    final page = direction == HeroFlightDirection.push ? to : from;
    final hero = page ?? card;
    // No picture (an icon tile, same size at both ends): fly it as is.
    if (hero == null || sourceFor(hero.entry) == null) {
      return (toContext.widget as Hero).child;
    }
    return DocumentHeroShuttle(
      entry: hero.entry,
      animation: animation,
      beginRadius: card?.radius ?? cardRadius,
      endRadius: page?.radius ?? detailRadius,
    );
  }
}

/// What flies: a clip whose radius follows [animation], around the
/// document's first page filling it (BoxFit.cover). When the page strip
/// starts on a different page than the card shows, that page fades in on
/// the way.
class DocumentHeroShuttle extends StatelessWidget {
  final VaultEntry entry;
  final Animation<double> animation;
  final double beginRadius;
  final double endRadius;

  const DocumentHeroShuttle({
    super.key,
    required this.entry,
    required this.animation,
    required this.beginRadius,
    required this.endRadius,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final width = DocumentHero.decodeWidth(context);
    final source = DocumentHero.sourceFor(entry);
    final attachments = entry.resolvedAttachments;
    final pageSource = attachments.firstOrNull;

    Widget? image(VaultAttachment? a, {double opacity = 1}) {
      if (a == null) return null;
      final page = DocumentPages.cachedPage(a, 0);
      if (page == null) return null;
      return Opacity(
        opacity: opacity,
        child: Image(
          image: DocumentHero.imageFor(page.bytes, width),
          fit: BoxFit.cover,
          alignment: DocumentHero.alignmentFor(a),
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
        ),
      );
    }

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value.clamp(0.0, 1.0);
        final cardImage = image(source);
        final pageImage = pageSource == null || pageSource.id == source?.id
            ? null
            : image(pageSource, opacity: Curves.easeIn.transform(t));
        return ClipRRect(
          borderRadius: BorderRadius.circular(
            lerpDouble(beginRadius, endRadius, t)!,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: cs.surfaceContainerHigh),
              ?cardImage,
              ?pageImage,
            ],
          ),
        );
      },
    );
  }
}
