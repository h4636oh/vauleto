import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import '../widgets/app_snack.dart';

/// A masked copy made by [MaskEditorScreen]: the JPEG to share and the
/// boxes it was made from (normalised 0..1 to the upright image), so the
/// editor can reopen with them.
class MaskResult {
  final Uint8List bytes;
  final List<Rect> boxes;
  const MaskResult(this.bytes, this.boxes);
}

/// Where an image of [image] size sits inside [box] when drawn with
/// BoxFit.contain, centred.
Rect containRect(Size box, Size image) {
  if (image.isEmpty || box.isEmpty) return Offset.zero & Size.zero;
  final scale = math.min(box.width / image.width, box.height / image.height);
  final w = image.width * scale;
  final h = image.height * scale;
  return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
}

/// A rectangle drawn over the shown image ([shown], in the same widget
/// coordinates as [r]) as a fraction (0..1) of the image, clipped to it.
Rect widgetToNormalized(Rect r, Rect shown) {
  if (shown.isEmpty) return Rect.zero;
  final n = Rect.fromLTRB(
    (r.left - shown.left) / shown.width,
    (r.top - shown.top) / shown.height,
    (r.right - shown.left) / shown.width,
    (r.bottom - shown.top) / shown.height,
  );
  return n.intersect(const Rect.fromLTRB(0, 0, 1, 1));
}

/// A normalised rectangle back in widget coordinates over [shown].
Rect normalizedToWidget(Rect n, Rect shown) => Rect.fromLTRB(
      shown.left + n.left * shown.width,
      shown.top + n.top * shown.height,
      shown.left + n.right * shown.width,
      shown.top + n.bottom * shown.height,
    );

/// Pixel bounds (inclusive start, exclusive end) a normalised box covers in
/// an image [width] x [height]: rounded outwards so nothing at its edge is
/// left showing.
({int x1, int y1, int x2, int y2}) normalizedToPixels(Rect n, int width, int height) => (
      x1: (n.left * width).floor().clamp(0, width),
      y1: (n.top * height).floor().clamp(0, height),
      x2: (n.right * width).ceil().clamp(0, width),
      y2: (n.bottom * height).ceil().clamp(0, height),
    );

/// Decodes [bytes], turns it upright (EXIF), paints every box in [boxes]
/// (normalised to the upright image) solid black at full resolution, and
/// returns a JPEG with no metadata. Null if the image can't be decoded.
Uint8List? renderMaskedJpeg(Uint8List bytes, List<Rect> boxes, {int quality = 92}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final image = img.bakeOrientation(decoded);
  final black = img.ColorRgb8(0, 0, 0);
  for (final b in boxes) {
    final p = normalizedToPixels(b, image.width, image.height);
    if (p.x2 <= p.x1 || p.y2 <= p.y1) continue;
    img.fillRect(image, x1: p.x1, y1: p.y1, x2: p.x2 - 1, y2: p.y2 - 1, color: black);
  }
  image.exif.clear();
  return img.encodeJpg(image, quality: quality);
}

Uint8List? _renderJob((Uint8List, List<List<double>>) job) => renderMaskedJpeg(
      job.$1,
      [for (final b in job.$2) Rect.fromLTRB(b[0], b[1], b[2], b[3])],
    );

/// The upright image as raw pixels for display, so what is shown matches
/// pixel for pixel what [renderMaskedJpeg] paints on.
({int width, int height, Uint8List rgba})? _decodeForDisplay(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  const maxSide = 2048;
  if (math.max(image.width, image.height) > maxSide) {
    image = image.width >= image.height ? img.copyResize(image, width: maxSide) : img.copyResize(image, height: maxSide);
  }
  final rgba = image.convert(numChannels: 4, format: img.Format.uint8);
  return (width: rgba.width, height: rgba.height, rgba: rgba.toUint8List());
}

/// Black out parts of a photo before sharing it: drag on the photo to draw
/// a box, drag a box to move it, drag its corner handle to resize, tap it
/// to select and remove. The original is never changed; Done returns a
/// masked copy.
class MaskEditorScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final List<Rect> initialBoxes;
  const MaskEditorScreen._(this.imageBytes, this.initialBoxes);

  /// Null when cancelled. A result with no boxes means "no mask".
  static Future<MaskResult?> open(
    BuildContext context,
    Uint8List imageBytes, {
    List<Rect> initialBoxes = const [],
  }) {
    return Navigator.of(context).push<MaskResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MaskEditorScreen._(imageBytes, initialBoxes),
      ),
    );
  }

  @override
  State<MaskEditorScreen> createState() => _MaskEditorScreenState();
}

enum _Drag { none, create, move, resize }

class _MaskEditorScreenState extends State<MaskEditorScreen> {
  ui.Image? _image;
  bool _failed = false;
  bool _saving = false;

  late List<Rect> _boxes = List.of(widget.initialBoxes);
  final _history = <List<Rect>>[];
  int? _selected;

  _Drag _drag = _Drag.none;
  Offset _dragStart = Offset.zero;
  Rect _dragOrigin = Rect.zero;

  static const _handle = 28.0;
  static const _minBox = 0.01;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final px = await compute(_decodeForDisplay, widget.imageBytes);
      if (px == null) throw StateError('undecodable');
      final buffer = await ui.ImmutableBuffer.fromUint8List(px.rgba);
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: px.width,
        height: px.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _remember() {
    _history.add(List.of(_boxes));
    if (_history.length > 50) _history.removeAt(0);
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      _boxes = _history.removeLast();
      _selected = null;
    });
  }

  void _clear() {
    if (_boxes.isEmpty) return;
    _remember();
    setState(() {
      _boxes = [];
      _selected = null;
    });
  }

  void _deleteSelected() {
    final s = _selected;
    if (s == null) return;
    _remember();
    setState(() {
      _boxes = List.of(_boxes)..removeAt(s);
      _selected = null;
    });
  }

  /// Topmost box under [p] (normalised), or null.
  int? _hit(Offset p) {
    for (var i = _boxes.length - 1; i >= 0; i--) {
      if (_boxes[i].contains(p)) return i;
    }
    return null;
  }

  void _onTapUp(TapUpDetails d, Rect shown) {
    final p = _toNorm(d.localPosition, shown);
    setState(() => _selected = _hit(p));
  }

  Offset _toNorm(Offset p, Rect shown) =>
      Offset((p.dx - shown.left) / shown.width, (p.dy - shown.top) / shown.height);

  void _onPanStart(DragStartDetails d, Rect shown) {
    final local = d.localPosition;
    final p = _toNorm(local, shown);
    // The corner handle of the selected box first: it may sit just outside.
    final s = _selected;
    if (s != null) {
      final corner = normalizedToWidget(_boxes[s], shown).bottomRight;
      if ((corner - local).distance <= _handle) {
        _remember();
        _drag = _Drag.resize;
        _dragStart = p;
        _dragOrigin = _boxes[s];
        return;
      }
    }
    final hit = _hit(p);
    _remember();
    if (hit != null) {
      setState(() => _selected = hit);
      _drag = _Drag.move;
      _dragStart = p;
      _dragOrigin = _boxes[hit];
      return;
    }
    final start = Offset(p.dx.clamp(0, 1), p.dy.clamp(0, 1));
    setState(() {
      _boxes = [..._boxes, Rect.fromPoints(start, start)];
      _selected = _boxes.length - 1;
    });
    _drag = _Drag.create;
    _dragStart = start;
  }

  void _onPanUpdate(DragUpdateDetails d, Rect shown) {
    final s = _selected;
    if (s == null || _drag == _Drag.none) return;
    final p = _toNorm(d.localPosition, shown);
    final clamped = Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));
    Rect next;
    switch (_drag) {
      case _Drag.create:
        next = Rect.fromPoints(_dragStart, clamped);
      case _Drag.move:
        final o = _dragOrigin;
        final dx = (p.dx - _dragStart.dx).clamp(-o.left, 1 - o.right);
        final dy = (p.dy - _dragStart.dy).clamp(-o.top, 1 - o.bottom);
        next = o.shift(Offset(dx, dy));
      case _Drag.resize:
        final o = _dragOrigin;
        next = Rect.fromLTRB(
          o.left,
          o.top,
          math.max(o.left + _minBox, clamped.dx),
          math.max(o.top + _minBox, clamped.dy),
        );
      case _Drag.none:
        return;
    }
    setState(() => _boxes = List.of(_boxes)..[s] = next);
  }

  void _onPanEnd() {
    final s = _selected;
    if (_drag == _Drag.create && s != null) {
      final b = _boxes[s];
      if (b.width < _minBox || b.height < _minBox) {
        // Too small to mean anything: a slip, not a box.
        setState(() {
          _boxes = List.of(_boxes)..removeAt(s);
          _selected = null;
          if (_history.isNotEmpty) _history.removeLast();
        });
      }
    }
    _drag = _Drag.none;
  }

  Future<void> _done() async {
    if (_saving) return;
    if (_boxes.isEmpty) {
      Navigator.pop(context, MaskResult(Uint8List(0), const []));
      return;
    }
    setState(() => _saving = true);
    final boxes = List.of(_boxes);
    final bytes = await compute(_renderJob, (
      widget.imageBytes,
      [for (final b in boxes) [b.left, b.top, b.right, b.bottom]],
    ));
    if (!mounted) return;
    if (bytes == null) {
      setState(() => _saving = false);
      showAppSnack(context, 'Couldn\'t mask this photo', icon: Icons.error_outline_rounded);
      return;
    }
    Navigator.pop(context, MaskResult(bytes, boxes));
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Mask'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            onPressed: _history.isEmpty || _saving ? null : _undo,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            tooltip: 'Clear all',
            onPressed: _boxes.isEmpty || _saving ? null : _clear,
            icon: const Icon(Icons.layers_clear_rounded),
          ),
          TextButton(
            onPressed: image == null || _saving ? null : _done,
            child: _saving
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Done'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: image == null
                  ? Center(
                      child: _failed
                          ? const Text('This photo can\'t be opened', style: TextStyle(color: Colors.white70))
                          : const CircularProgressIndicator(color: Colors.white70),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: LayoutBuilder(builder: (context, c) {
                        final shown = containRect(
                          c.biggest,
                          Size(image.width.toDouble(), image.height.toDouble()),
                        );
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => _onTapUp(d, shown),
                          onPanStart: (d) => _onPanStart(d, shown),
                          onPanUpdate: (d) => _onPanUpdate(d, shown),
                          onPanEnd: (_) => _onPanEnd(),
                          onPanCancel: _onPanEnd,
                          child: CustomPaint(
                            size: c.biggest,
                            painter: _MaskPainter(
                              image: image,
                              shown: shown,
                              boxes: _boxes,
                              selected: _selected,
                              handle: _handle,
                              accent: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        );
                      }),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: SizedBox(
                height: 48,
                child: _selected != null
                    ? SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonalIcon(
                          onPressed: _deleteSelected,
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('Remove box'),
                        ),
                      )
                    : const Center(
                        child: Text(
                          'Drag to black out an area. Shared copy only; the original stays as is.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70),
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

class _MaskPainter extends CustomPainter {
  final ui.Image image;
  final Rect shown;
  final List<Rect> boxes;
  final int? selected;
  final double handle;
  final Color accent;

  _MaskPainter({
    required this.image,
    required this.shown,
    required this.boxes,
    required this.selected,
    required this.handle,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintImage(canvas: canvas, rect: shown, image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
    final fill = Paint()..color = Colors.black;
    for (final b in boxes) {
      canvas.drawRect(normalizedToWidget(b, shown), fill);
    }
    final s = selected;
    if (s != null && s < boxes.length) {
      final r = normalizedToWidget(boxes[s], shown);
      canvas.drawRect(
        r,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      canvas.drawCircle(r.bottomRight, handle / 2.5, Paint()..color = accent);
      canvas.drawCircle(
        r.bottomRight,
        handle / 2.5,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_MaskPainter old) =>
      old.image != image || old.shown != shown || old.boxes != boxes || old.selected != selected || old.accent != accent;
}
