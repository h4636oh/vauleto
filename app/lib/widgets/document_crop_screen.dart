import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../services/document_scanner_service.dart';
import 'app_snack.dart';
import 'motion.dart';
import 'loading_indicator.dart';

class _PageState {
  final String source;
  PreparedPage? page;
  List<Offset>? quad;
  List<Offset>? auto;
  int turns = 0;
  bool loading = true;
  Object? error;

  _PageState(this.source);

  List<Offset> get full {
    final w = page!.width.toDouble(), h = page!.height.toDouble();
    return [Offset.zero, Offset(w, 0), Offset(w, h), Offset(0, h)];
  }
}

/// Crop one or more photos: each starts auto-cropped to the document, and
/// the four corners can be dragged to fix it. Returns flattened JPEG pages.
class DocumentCropScreen extends StatefulWidget {
  final List<String> paths;
  const DocumentCropScreen({super.key, required this.paths});

  static Future<List<Uint8List>?> show(BuildContext context, List<String> paths) {
    return Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => DocumentCropScreen(paths: paths)),
    );
  }

  @override
  State<DocumentCropScreen> createState() => _DocumentCropScreenState();
}

class _DocumentCropScreenState extends State<DocumentCropScreen> {
  late final List<_PageState> _pages = [for (final p in widget.paths) _PageState(p)];
  int _index = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _prepareAll();
  }

  @override
  void dispose() {
    for (final p in _pages) {
      if (p.page != null) DocumentScannerService.deleteQuietly(p.page!.path);
      DocumentScannerService.deleteQuietly(p.source);
    }
    super.dispose();
  }

  Future<void> _prepareAll() async {
    for (final p in List.of(_pages)) {
      await _prepare(p);
    }
  }

  Future<void> _prepare(_PageState p) async {
    if (!mounted) return;
    setState(() => p.loading = true);
    try {
      final old = p.page;
      final page = await DocumentScannerService.preparePage(p.source, quarterTurns: p.turns);
      if (old != null) DocumentScannerService.deleteQuietly(old.path);
      p.page = page;
      p.auto = await DocumentScannerService.autoCropQuad(page);
      p.quad = List.of(p.auto ?? p.full);
      p.error = null;
    } catch (e) {
      p.error = e;
    }
    if (mounted) setState(() => p.loading = false);
  }

  _PageState get _current => _pages[_index];

  void _rotate() {
    VauletoMotion.selectionHaptic();
    _current.turns = (_current.turns + 1) % 4;
    _prepare(_current);
  }

  void _toggleFull() {
    VauletoMotion.selectionHaptic();
    final p = _current;
    setState(() => p.quad = _isFull(p) && p.auto != null ? List.of(p.auto!) : p.full);
  }

  bool _isFull(_PageState p) {
    final f = p.full;
    for (var i = 0; i < 4; i++) {
      if ((p.quad![i] - f[i]).distance > 2) return false;
    }
    return true;
  }

  void _removeCurrent() {
    VauletoMotion.selectionHaptic();
    setState(() {
      final p = _pages.removeAt(_index);
      if (p.page != null) DocumentScannerService.deleteQuietly(p.page!.path);
      DocumentScannerService.deleteQuietly(p.source);
      if (_index >= _pages.length) _index = _pages.length - 1;
    });
  }

  Future<void> _done() async {
    if (_pages.any((p) => p.loading)) return;
    setState(() => _saving = true);
    final out = <Uint8List>[];
    try {
      for (final p in _pages) {
        if (p.page == null) continue;
        out.add(await DocumentScannerService.cropPage(p.page!, p.quad!));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showAppSnack(context, 'Could not crop: $e', icon: Icons.error_outline_rounded);
      }
      return;
    }
    VauletoMotion.lightHaptic();
    if (mounted) Navigator.of(context).pop(out);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final busy = _saving || _pages.any((p) => p.loading);
    final p = _pages.isEmpty ? null : _current;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        title: Text(_pages.length > 1 ? 'Crop page ${_index + 1} of ${_pages.length}' : 'Crop'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: busy || _pages.isEmpty ? null : _done,
              child: _saving
                  ? const LoadingIndicator.small()
                  : const Text('Done'),
            ),
          ),
        ],
      ),
      body: p == null
          ? const SizedBox.shrink()
          : Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: p.loading || p.page == null
                        ? Center(
                            child: p.error != null && !p.loading
                                ? Text('Could not open this photo', style: TextStyle(color: cs.error))
                                : const LoadingIndicator(size: 56, contained: true),
                          )
                        : _CropCanvas(
                            key: ValueKey(p.page!.path),
                            page: p.page!,
                            quad: p.quad!,
                            onChanged: (q) => setState(() => p.quad = q),
                          ),
                  ),
                ),
                if (p.page != null && !p.loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      p.auto != null ? 'Cropped to the document. Drag the corners to adjust.' : 'Drag the corners to crop.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                if (_pages.length > 1)
                  SizedBox(
                    height: 76,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      itemCount: _pages.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final page = _pages[i].page;
                        final selected = i == _index;
                        return GestureDetector(
                          onTap: () => setState(() => _index = i),
                          child: AnimatedContainer(
                            duration: VauletoMotion.fast,
                            width: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 2.5 : 1),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: page == null
                                ? const Center(child: LoadingIndicator.small())
                                : Image.file(File(page.path), fit: BoxFit.cover, cacheWidth: 120),
                          ),
                        );
                      },
                    ),
                  ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                    child: Row(
                      children: [
                        _ToolButton(
                          icon: Icons.rotate_right_rounded,
                          label: 'Rotate',
                          onPressed: busy ? null : _rotate,
                        ),
                        _ToolButton(
                          icon: p.page != null && !p.loading && _isFull(p) ? Icons.crop_rounded : Icons.fullscreen_rounded,
                          label: p.page != null && !p.loading && _isFull(p) && p.auto != null ? 'Auto crop' : 'No crop',
                          onPressed: busy ? null : _toggleFull,
                        ),
                        if (_pages.length > 1)
                          _ToolButton(
                            icon: Icons.delete_outline_rounded,
                            label: 'Remove',
                            onPressed: busy ? null : _removeCurrent,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  const _ToolButton({required this.icon, required this.label, this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: FilledButton.tonalIcon(
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

/// The photo with a draggable four-corner frame.
class _CropCanvas extends StatefulWidget {
  final PreparedPage page;
  final List<Offset> quad;
  final ValueChanged<List<Offset>> onChanged;
  const _CropCanvas({super.key, required this.page, required this.quad, required this.onChanged});

  @override
  State<_CropCanvas> createState() => _CropCanvasState();
}

class _CropCanvasState extends State<_CropCanvas> {
  int? _drag;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final w = widget.page.width.toDouble(), h = widget.page.height.toDouble();
      final scale = (box.maxWidth / w).clamp(0.0, box.maxHeight / h);
      final size = Size(w * scale, h * scale);
      final shown = [for (final o in widget.quad) o * scale];

      int? nearest(Offset local) {
        var best = -1;
        var bestD = double.infinity;
        for (var i = 0; i < 4; i++) {
          final d = (shown[i] - local).distance;
          if (d < bestD) {
            bestD = d;
            best = i;
          }
        }
        return bestD < 56 ? best : null;
      }

      return Center(
        child: SizedBox.fromSize(
          size: size,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) => setState(() => _drag = nearest(d.localPosition)),
            onPanUpdate: (d) {
              final i = _drag;
              if (i == null) return;
              final p = Offset(
                (d.localPosition.dx / scale).clamp(0.0, w),
                (d.localPosition.dy / scale).clamp(0.0, h),
              );
              final next = List.of(widget.quad)..[i] = p;
              widget.onChanged(next);
            },
            onPanEnd: (_) => setState(() => _drag = null),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: Image.file(File(widget.page.path), fit: BoxFit.fill, gaplessPlayback: true)),
                Positioned.fill(
                  child: CustomPaint(painter: _QuadPainter(shown, cs.primary, cs.surface, cs.scrim, _drag)),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _QuadPainter extends CustomPainter {
  final List<Offset> quad;
  final Color color;
  final Color handle;
  final Color scrim;
  final int? active;
  _QuadPainter(this.quad, this.color, this.handle, this.scrim, this.active);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addPolygon(quad, true);
    final outside = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), path);
    canvas.drawPath(outside, Paint()..color = scrim.withValues(alpha: 0.5));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    for (var i = 0; i < 4; i++) {
      final r = active == i ? 14.0 : 11.0;
      canvas.drawCircle(quad[i], r, Paint()..color = handle);
      canvas.drawCircle(
        quad[i],
        r,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.quad != quad || old.active != active || old.color != color || old.handle != handle;
}
