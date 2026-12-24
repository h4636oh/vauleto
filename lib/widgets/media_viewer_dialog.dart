import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../security/native_bridge.dart';
import '../services/share_service.dart';

/// Full-screen view of a document's pages: swipe between them, pinch to
/// zoom, with a page indicator when there is more than one.
///
/// Pages are either given up front as data URIs ([pages]), or, for long
/// documents, counted up front and drawn only as they come into view
/// ([MediaViewerDialog.lazy]).
class MediaViewerDialog extends StatefulWidget {
  final List<String>? pages;
  final int pageCount;

  /// JPEG bytes of a page, drawn on demand; null if it can't be drawn.
  final Future<Uint8List?> Function(int index)? loadPage;

  /// The page's bytes if available without waiting.
  final Uint8List? Function(int index)? cachedPage;

  final int initialPage;
  final String title;

  const MediaViewerDialog({
    super.key,
    required List<String> this.pages,
    this.initialPage = 0,
    required this.title,
  })  : pageCount = pages.length,
        loadPage = null,
        cachedPage = null;

  const MediaViewerDialog.lazy({
    super.key,
    required this.pageCount,
    required Future<Uint8List?> Function(int index) this.loadPage,
    this.cachedPage,
    this.initialPage = 0,
    required this.title,
  }) : pages = null;

  /// [imageBase64] alone shows one page; [pages] shows several; or
  /// [pageCount] pages fetched with [loadPage] as they are shown. Opens on
  /// [initialPage].
  static void show(
    BuildContext context, {
    String? imageBase64,
    List<String>? pages,
    int? pageCount,
    Future<Uint8List?> Function(int index)? loadPage,
    Uint8List? Function(int index)? cachedPage,
    int initialPage = 0,
    required String title,
  }) {
    if (loadPage != null && pageCount != null) {
      if (pageCount <= 0) return;
      showDialog(
        context: context,
        builder: (ctx) => MediaViewerDialog.lazy(
          pageCount: pageCount,
          loadPage: loadPage,
          cachedPage: cachedPage,
          initialPage: initialPage.clamp(0, pageCount - 1),
          title: title,
        ),
      );
      return;
    }
    final all = pages ?? [?imageBase64];
    if (all.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) => MediaViewerDialog(
        pages: all,
        initialPage: initialPage.clamp(0, all.length - 1),
        title: title,
      ),
    );
  }

  @override
  State<MediaViewerDialog> createState() => _MediaViewerDialogState();
}

class _MediaViewerDialogState extends State<MediaViewerDialog> {
  late final PageController _controller = PageController(initialPage: widget.initialPage);
  late int _page = widget.initialPage;

  /// While zoomed in, a drag pans the image instead of turning the page.
  bool _zoomed = false;

  String get title => widget.title;

  /// The page being shown, as a data URI (drawn first if need be).
  Future<String?> _currentData() async {
    final pages = widget.pages;
    if (pages != null) return pages[_page];
    final bytes = await widget.loadPage!(_page);
    return bytes == null ? null : 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openPdf(BuildContext context, String imageBase64) async {
    try {
      final pureBase64 = imageBase64.contains(',') ? imageBase64.split(',').last : imageBase64;
      final bytes = base64Decode(pureBase64);
      final dir = await getTemporaryDirectory();
      final safeName = title.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final file = File(
        '${dir.path}/${safeName.isEmpty ? 'vauleto' : safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await file.writeAsBytes(bytes, flush: true);
      final ok = await NativeBridge.openExternalFile(
        path: file.path,
        mimeType: 'application/pdf',
      );
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No PDF viewer found')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open PDF: $e')),
        );
      }
    }
  }

  Widget _pageView(BuildContext context, String data) {
    final isPdf = data.startsWith('data:application/pdf');
    final pure = data.contains(',') ? data.split(',').last : data;
    if (isPdf) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.picture_as_pdf_rounded, size: 80, color: Theme.of(context).colorScheme.error),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('Open PDF'),
                  onPressed: () => _openPdf(context, data),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _zoomableImage(base64Decode(pure));
  }

  void _onZoomChanged(bool z) {
    if (z != _zoomed) setState(() => _zoomed = z);
  }

  Widget _zoomableImage(Uint8List bytes) {
    return _ZoomablePage(
      onZoomChanged: _onZoomChanged,
      child: Image.memory(
        bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (ctx, err, stack) => const Center(
          child: Icon(Icons.broken_image_rounded, size: 64, color: Colors.grey),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final count = widget.pageCount;

    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.share_rounded),
              tooltip: count > 1 ? 'Share this page' : 'Share',
              onPressed: () async {
                final imageBase64 = await _currentData();
                if (imageBase64 == null) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Could not share')),
                    );
                  }
                  return;
                }
                final dummyEntry = VaultEntry(
                  id: 'temp',
                  rootKey: title,
                  payload: const ScalarNode(''),
                  attachedImageBase64: imageBase64,
                  createdAt: 0,
                  updatedAt: 0,
                );
                final ok = await ShareService.shareAttachedMedia(dummyEntry);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Could not share')),
                  );
                }
              },
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: Stack(
          children: [
            PageView.builder(
              controller: _controller,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: count,
              onPageChanged: (i) => setState(() {
                _page = i;
                _zoomed = false;
              }),
              itemBuilder: (ctx, i) {
                final pages = widget.pages;
                if (pages != null) return _pageView(ctx, pages[i]);
                return _LazyPage(
                  key: ValueKey(i),
                  initial: widget.cachedPage?.call(i),
                  load: () => widget.loadPage!(i),
                  builder: _zoomableImage,
                );
              },
            ),
            if (count > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: cs.inverseSurface.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (count <= _maxDots) ...[
                          for (var i = 0; i < count; i++)
                            AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: i == _page ? 16 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: i == _page
                                  ? cs.onInverseSurface
                                  : cs.onInverseSurface.withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            ),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          '${_page + 1} / $count',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onInverseSurface),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Beyond this many pages the indicator shows only "n / N".
const _maxDots = 8;

/// A page drawn on demand: a spinner until its bytes arrive, then [builder].
class _LazyPage extends StatefulWidget {
  final Uint8List? initial;
  final Future<Uint8List?> Function() load;
  final Widget Function(Uint8List bytes) builder;
  const _LazyPage({super.key, required this.initial, required this.load, required this.builder});

  @override
  State<_LazyPage> createState() => _LazyPageState();
}

class _LazyPageState extends State<_LazyPage> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.initial;
    if (_bytes == null) {
      widget.load().then((b) {
        if (mounted) setState(() => b == null ? _failed = true : _bytes = b);
      }, onError: (_) {
        if (mounted) setState(() => _failed = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) return widget.builder(bytes);
    if (_failed) {
      return const Center(child: Icon(Icons.broken_image_rounded, size: 64, color: Colors.grey));
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// Pinch or double-tap to zoom; double-tap again returns to fit. Reports
/// whether it is zoomed so the pager can stop turning pages meanwhile.
class _ZoomablePage extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onZoomChanged;
  const _ZoomablePage({required this.child, required this.onZoomChanged});

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(() => _transform.value = _tween!.evaluate(_anim));
  Matrix4Tween? _tween;
  Offset _tapAt = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(() {
      final z = _transform.value.getMaxScaleOnAxis() > 1.01;
      if (z != _zoomed) {
        setState(() => _zoomed = z);
        widget.onZoomChanged(z);
      }
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _toggle() {
    final Matrix4 target;
    if (_zoomed) {
      target = Matrix4.identity();
    } else {
      const s = 2.5;
      target = Matrix4.identity()
        ..translateByDouble(-_tapAt.dx * (s - 1), -_tapAt.dy * (s - 1), 0, 1)
        ..scaleByDouble(s, s, 1, 1);
    }
    _tween = Matrix4Tween(begin: _transform.value, end: target);
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _tapAt = d.localPosition,
      onDoubleTap: _toggle,
      child: InteractiveViewer(
        transformationController: _transform,
        // At fit size a one-finger drag turns the page instead of panning.
        panEnabled: _zoomed,
        minScale: 1,
        maxScale: 4,
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
