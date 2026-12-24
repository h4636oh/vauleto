import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../models/vault_entry.dart';
import '../services/document_pages.dart';
import 'document_widgets.dart';
import 'loading_indicator.dart';
import 'media_viewer_dialog.dart';
import 'motion.dart';

/// Swipeable pages at the top of a document: photos and PDF pages, each
/// shown whole. The strip's height follows the page's shape (within
/// limits); spare space shows a blurred copy of the page.
class DocumentPagesHeader extends StatefulWidget {
  final VaultEntry entry;

  /// Opens a PDF in another app; shown as a button on PDF pages.
  final void Function(VaultAttachment pdf) onOpenPdf;

  const DocumentPagesHeader({super.key, required this.entry, required this.onOpenPdf});

  @override
  State<DocumentPagesHeader> createState() => _DocumentPagesHeaderState();
}

class _DocumentPagesHeaderState extends State<DocumentPagesHeader> {
  late Future<List<DocPage>> _pages;
  List<DocPage>? _ready;
  int _page = 0;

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
    _ready = DocumentPages.cachedForEntry(widget.entry);
    _pages = _ready != null ? Future.value(_ready!) : DocumentPages.forEntry(widget.entry);
    _pages.then((p) {
      if (!mounted) return;
      setState(() {
        _ready = p;
        if (_page >= p.length) _page = 0;
      });
    });
  }

  double _heightFor(double width, DocPage? page) {
    final max = (MediaQuery.sizeOf(context).height * 0.5).clamp(220.0, 440.0);
    if (page == null) return 220;
    return (width / page.aspect).clamp(160.0, max);
  }

  void _openViewer(List<DocPage> pages, int index) {
    MediaViewerDialog.show(
      context,
      pages: [for (final p in pages) p.dataUri],
      initialPage: index,
      title: widget.entry.rootKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pages = _ready;

    return LayoutBuilder(
      builder: (context, box) {
        final current = pages == null || pages.isEmpty ? null : pages[_page.clamp(0, pages.length - 1)];
        final height = _heightFor(box.maxWidth, current);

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
          strip = PageView.builder(
            itemCount: pages.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (ctx, i) => _PageTile(
              page: pages[i],
              onTap: () => _openViewer(pages, i),
              onOpenPdf: pages[i].fromPdf ? () => widget.onOpenPdf(pages[i].source) : null,
            ),
          );
        }

        return Column(
          children: [
            Hero(
              tag: 'doc-thumb-${widget.entry.id}',
              flightShuttleBuilder: (ctx, anim, dir, from, to) => AnimatedBuilder(
                animation: anim,
                builder: (ctx, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(14 + 6 * anim.value),
                  child: pages != null && pages.isNotEmpty
                      ? Image.memory(pages.first.bytes, fit: BoxFit.cover, gaplessPlayback: true)
                      : ColoredBox(color: cs.surfaceContainerHigh),
                ),
              ),
              child: AnimatedContainer(
                duration: VauletMotion.normal,
                curve: Curves.easeOutCubic,
                height: height,
                child: ClipRRect(borderRadius: BorderRadius.circular(20), child: strip),
              ),
            ),
            if (pages != null && pages.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      AnimatedContainer(
                        duration: VauletMotion.fast,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _page ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _page ? cs.primary : cs.outlineVariant,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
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
