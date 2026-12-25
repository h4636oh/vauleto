import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../services/document_scanner_service.dart';
import '../services/field_detector.dart';
import '../theme/app_theme.dart';
import 'motion.dart';
import 'loading_indicator.dart';
import 'joined_cards.dart';

/// One picked field. Lines are referenced by index: into `ocrLines` on
/// photo pages, into `extractedLines` for PDFs.
class _Pick {
  /// Lines making up the value, in the order they were added.
  final List<int> lines;

  /// The text each line contributed to the value.
  final Map<int, String> parts;

  /// A line chosen as this field's name.
  int? labelLine;

  /// Set when this came from automatic detection, to keep its kind.
  final DetectedField? origin;
  final TextEditingController label;
  final TextEditingController value;

  _Pick({int? line, this.origin, required String label, required String value})
    : lines = [?line],
      parts = {?line: value},
      label = TextEditingController(text: label),
      value = TextEditingController(text: value);

  /// The value as built from its lines, before any manual edits.
  String get joined => _join(lines.map((l) => parts[l] ?? ''));

  void dispose() {
    label.dispose();
    value.dispose();
  }
}

/// Address lines read best comma-separated; a line already ending in
/// punctuation just gets a space.
String _join(Iterable<String> parts) {
  final out = StringBuffer();
  for (final raw in parts) {
    final p = raw.trim();
    if (p.isEmpty) continue;
    final s = out.toString().trimRight();
    if (s.isNotEmpty) {
      out
        ..clear()
        ..write(s)
        ..write(RegExp(r'[,;:/\-]$').hasMatch(s) ? ' ' : ', ');
    }
    out.write(p);
  }
  return out.toString();
}

enum _Aim { label, value }

/// Tap the text you want on the scanned page; each tap becomes a field with
/// a guessed name. A field's tag button takes the next tapped line as its
/// name; its plus button appends further tapped lines to its value.
/// Opens with what was detected automatically already selected. PDFs (no
/// page image) get a tappable list of lines instead.
/// Returns the chosen fields; empty or null means keep only the file.
class ImageTextPicker extends StatefulWidget {
  final ExtractedDocumentResult source;
  final List<DetectedField> detected;
  const ImageTextPicker({
    super.key,
    required this.source,
    this.detected = const [],
  });

  static Future<List<DetectedField>?> show(
    BuildContext context,
    ExtractedDocumentResult source, {
    List<DetectedField> detected = const [],
  }) {
    return Navigator.of(context).push<List<DetectedField>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ImageTextPicker(source: source, detected: detected),
      ),
    );
  }

  @override
  State<ImageTextPicker> createState() => _ImageTextPickerState();
}

class _ImageTextPickerState extends State<ImageTextPicker> {
  final List<_Pick> _picks = [];
  final Map<int, Uint8List> _bytes = {};
  final Map<int, Size> _sizes = {};
  int _page = 0;
  late final PageController _pager;
  bool _zoomed = false;

  /// The field the next tapped line goes to, and as what.
  _Pick? _target;
  _Aim _aim = _Aim.value;

  bool get _imageMode =>
      !widget.source.isPdf && widget.source.ocrLines.isNotEmpty;
  int get _pageCount => _imageMode ? widget.source.images.length : 1;

  String _text(int k) => _imageMode
      ? widget.source.ocrLines[k].text
      : widget.source.extractedLines[k];

  @override
  void initState() {
    super.initState();
    if (_imageMode) {
      for (var i = 0; i < widget.source.images.length; i++) {
        final uri = widget.source.images[i];
        _bytes[i] = base64Decode(uri.contains(',') ? uri.split(',').last : uri);
        _decodeSize(i);
      }
    }
    String norm(String t) => t.replaceAll(RegExp(r'[\s\-]'), '').toLowerCase();
    final count = _imageMode
        ? widget.source.ocrLines.length
        : widget.source.extractedLines.length;
    for (final f in widget.detected) {
      final v = norm(f.value);
      int? line;
      for (var k = 0; k < count; k++) {
        if (norm(_text(k)).contains(v) && _ownerOf(k) == null) {
          line = k;
          break;
        }
      }
      _picks.add(_Pick(line: line, origin: f, label: f.label, value: f.value));
    }
    if (_imageMode) {
      final first = _picks
          .expand((p) => p.lines)
          .map((k) => widget.source.ocrLines[k].page)
          .firstOrNull;
      if (first != null) _page = first;
    }
    _pager = PageController(initialPage: _page);
  }

  Future<void> _decodeSize(int page) async {
    try {
      final image = await decodeImageFromList(_bytes[page]!);
      final size = Size(image.width.toDouble(), image.height.toDouble());
      image.dispose();
      if (mounted) setState(() => _sizes[page] = size);
    } catch (_) {}
  }

  @override
  void dispose() {
    _pager.dispose();
    _sheet.dispose();
    for (final p in _picks) {
      p.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------ guesses

  static final _labelWords = RegExp(
    r'\b(name|no|number|num|date|dob|birth|address|valid|validity|expiry|expires|issue|issued|id|father|mother|'
    r'husband|gender|sex|blood|account|a/c|ifsc|policy|holder|mobile|phone|email|nationality|place|code|'
    r'class|type|amount|total|reg|regn|registration|chassis|engine|model|owner|premium|insured|member|plan)\b',
    caseSensitive: false,
  );

  static String _latin(String s) => s
      .replaceAll(RegExp(r'[^\x00-\x7F]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s/|:.\-]+|[\s/|:.\-]+$'), '')
      .trim();

  static bool _labelLike(String raw) {
    final t = _latin(raw);
    if (t.isEmpty || t.length > 32 || RegExp(r'\d{3,}').hasMatch(t)) {
      return false;
    }
    if (t.split(' ').length > 5) return false;
    return raw.trimRight().endsWith(':') || _labelWords.hasMatch(t);
  }

  static String _tidyLabel(String raw) {
    final t = _latin(raw);
    return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
  }

  /// A line the user chose as a name: keeps any script, drops a trailing
  /// colon, and takes only the part before it on "Name: value" lines.
  static String _chosenLabel(String raw) {
    final kv = RegExp(r'^([^:：]{1,40})[:：]').firstMatch(raw.trim());
    final t = _stripColon((kv?[1] ?? raw).replaceAll(RegExp(r'\s+'), ' '));
    return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
  }

  static String _stripColon(String s) =>
      s.trim().replaceAll(RegExp(r'[\s:：]+$'), '').trim();

  /// "Label: value" on the line itself, else a label just left of it or
  /// just above it on the page.
  (String, String) _guess(int k) {
    final text = _text(k);
    final kv = RegExp(r'^([^:：]{1,32})[:：]\s*(.+)$').firstMatch(text);
    if (kv != null && _latin(kv[1]!).isNotEmpty) {
      return (_tidyLabel(kv[1]!), kv[2]!.trim());
    }

    if (_imageMode) {
      final line = widget.source.ocrLines[k];
      final h = line.box.height;
      OcrLine? best;
      var bestD = double.infinity;
      for (final o in widget.source.ocrLines) {
        if (o.page != line.page || identical(o, line) || !_labelLike(o.text)) {
          continue;
        }
        final overlapY =
            (line.box.bottom < o.box.bottom ? line.box.bottom : o.box.bottom) -
            (line.box.top > o.box.top ? line.box.top : o.box.top);
        final overlapX =
            (line.box.right < o.box.right ? line.box.right : o.box.right) -
            (line.box.left > o.box.left ? line.box.left : o.box.left);
        double? d;
        if (overlapY > h * 0.4 && o.box.right <= line.box.left + 6) {
          final gap = line.box.left - o.box.right;
          if (gap < h * 6) d = gap;
        } else if (overlapX > 0 && o.box.bottom <= line.box.top + 6) {
          final gap = line.box.top - o.box.bottom;
          if (gap < h * 1.6) d = gap + h; // prefer same-row labels
        }
        if (d != null && d < bestD) {
          bestD = d;
          best = o;
        }
      }
      if (best != null) return (_tidyLabel(best.text), text.trim());
    } else if (k > 0) {
      final prev = widget.source.extractedLines[k - 1];
      if (_labelLike(prev)) return (_tidyLabel(prev), text.trim());
    }
    return ('', text.trim());
  }

  // ---------------------------------------------------------- selection

  /// The field using line [k], and whether it's used as that field's name.
  (_Pick, bool)? _ownerOf(int k) {
    for (final p in _picks) {
      if (p.labelLine == k) return (p, true);
      if (p.lines.contains(k)) return (p, false);
    }
    return null;
  }

  void _discard(_Pick p) {
    _picks.remove(p);
    if (identical(_target, p)) _target = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => p.dispose());
  }

  /// Takes line [k] out of [p]'s value, rebuilding the value unless it
  /// was edited by hand.
  void _detach(_Pick p, int k) {
    final untouched = p.value.text.trim() == p.joined;
    p.lines.remove(k);
    p.parts.remove(k);
    if (untouched) p.value.text = p.joined;
  }

  void _append(_Pick p, int k) {
    final untouched = p.value.text.trim() == p.joined;
    final part = _text(k).trim();
    p.lines.add(k);
    p.parts[k] = part;
    p.value.text = untouched ? p.joined : _join([p.value.text, part]);
  }

  /// Frees line [k] from whichever field holds it, dropping a field that
  /// is left with no lines (unless it's [keep]).
  void _release(int k, {_Pick? keep}) {
    final owner = _ownerOf(k);
    if (owner == null) return;
    final (p, asLabel) = owner;
    if (asLabel) {
      p.labelLine = null;
      if (p.label.text.trim() == _chosenLabel(_text(k))) p.label.clear();
      return;
    }
    _detach(p, k);
    if (p.lines.isEmpty && !identical(p, keep)) _discard(p);
  }

  void _tapLine(int k) {
    VauletoMotion.selectionHaptic();
    setState(() {
      final target = _target;
      if (target != null) {
        if (_aim == _Aim.label) {
          if (target.labelLine == k) {
            _release(k);
          } else {
            _release(k, keep: target);
            target.labelLine = k;
            target.label.text = _chosenLabel(_text(k));
          }
          _target = null;
        } else if (target.lines.contains(k)) {
          _detach(target, k);
        } else {
          _release(k, keep: target);
          _append(target, k);
        }
        return;
      }

      final owner = _ownerOf(k);
      if (owner != null) {
        final (p, asLabel) = owner;
        if (asLabel || p.lines.length > 1) {
          _release(k);
        } else {
          _discard(p);
        }
        return;
      }
      final (label, value) = _guess(k);
      _picks.add(_Pick(line: k, label: label, value: value));
    });
  }

  void _arm(_Pick p, _Aim aim) {
    VauletoMotion.selectionHaptic();
    FocusScope.of(context).unfocus();
    setState(() {
      if (identical(_target, p) && _aim == aim) {
        _target = null;
      } else {
        _target = p;
        _aim = aim;
      }
    });
  }

  void _stopAiming() {
    VauletoMotion.selectionHaptic();
    setState(() => _target = null);
  }

  void _remove(_Pick p) {
    VauletoMotion.selectionHaptic();
    setState(() => _discard(p));
  }

  void _done() {
    VauletoMotion.lightHaptic();
    Navigator.of(context).pop([
      for (final p in _picks)
        if (p.value.text.trim().isNotEmpty)
          DetectedField(
            p.origin?.kind ?? FieldKind.labeled,
            _stripColon(p.label.text),
            p.value.text.trim(),
            date: p.value.text.trim() == p.origin?.value
                ? p.origin?.date
                : null,
          ),
    ]);
  }

  // ----------------------------------------------------------------- UI

  _Role _roleOf(int k) {
    final owner = _ownerOf(k);
    if (owner == null) return _Role.none;
    return owner.$2 ? _Role.label : _Role.value;
  }

  // The fields sheet's resting heights, as shares of the body.
  static const _collapsed = 0.22;
  static const _half = 0.55;
  static const _full = 0.92;

  final _sheet = DraggableScrollableController();

  /// Opens low when there is nothing to edit yet, so the page shows.
  late final double _initialSize = _picks.isEmpty ? _collapsed : _half;

  /// The sheet height to go back to when a pick ends.
  double? _restore;
  bool _wasAiming = false;
  bool _keyboard = false;

  Future<void> _sizeSheet(double to) async {
    if (!mounted || !_sheet.isAttached) return;
    await _sheet.animateTo(
      to,
      duration: VauletoMotion.normal,
      curve: Curves.easeOutCubic,
    );
  }

  /// Picking needs the page: the sheet drops to its smallest while a pick
  /// runs and goes back to where it was afterwards.
  void _onAimingChanged(bool aiming) {
    if (!mounted || !_sheet.isAttached) return;
    if (aiming) {
      _restore ??= _sheet.size;
      _sizeSheet(_collapsed);
    } else {
      final to = _restore;
      _restore = null;
      if (to != null) _sizeSheet(to);
    }
  }

  /// Typing needs the room: the sheet opens fully and brings the focused
  /// field into view.
  Future<void> _onKeyboardUp() async {
    await _sizeSheet(_full);
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null && ctx.mounted) {
      await Scrollable.ensureVisible(
        ctx,
        alignment: 0.3,
        duration: VauletoMotion.fast,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final n = _picks.where((p) => p.value.text.trim().isNotEmpty).length;
    final aiming = _target != null;

    if (aiming != _wasAiming) {
      _wasAiming = aiming;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _onAimingChanged(aiming),
      );
    }
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (keyboard != _keyboard) {
      _keyboard = keyboard;
      if (keyboard) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _onKeyboardUp());
      }
    }

    return PopScope(
      canPop: !aiming,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopAiming();
      },
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        appBar: AppBar(
          // While picking, the only way out is ending the pick: the X on
          // the left, Done in the sheet, back, or the same button again.
          leading: aiming
              ? IconButton(
                  tooltip: 'Stop picking',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _stopAiming,
                )
              : null,
          title: Text(
            !aiming
                // Short, so it fits beside Skip and "Add 4" on a phone.
                ? 'Pick fields'
                : _aim == _Aim.label
                ? 'Pick the name'
                : 'Add lines',
          ),
          actions: aiming
              ? null
              : [
                  TextButton(
                    onPressed: () =>
                        Navigator.of(context).pop(const <DetectedField>[]),
                    child: const Text('Skip'),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilledButton(
                      onPressed: n == 0 ? null : _done,
                      child: Text(n == 0 ? 'Add' : 'Add $n'),
                    ),
                  ),
                ],
        ),
        // The page fills the screen; the fields sit over it in a sheet that
        // is dragged up for editing and down for looking at the page.
        body: LayoutBuilder(
          builder: (context, box) {
            final under = box.maxHeight * _collapsed;
            return Stack(
              children: [
                Positioned.fill(
                  child: _imageMode
                      ? _pages(theme, cs, under)
                      : _lineList(cs, under),
                ),
                _fieldsSheet(theme, cs),
              ],
            );
          },
        ),
      ),
    );
  }

  /// [under] is the height the collapsed sheet covers at the bottom.
  Widget _pages(ThemeData theme, ColorScheme cs, double under) {
    final snack = AppTheme.snackColors(cs);
    final count = _pageCount;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: under),
          child: PageView.builder(
            controller: _pager,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
            itemCount: count,
            onPageChanged: (i) => setState(() {
              _page = i;
              _zoomed = false;
            }),
            itemBuilder: (_, i) => _ZoomPage(
              onZoomChanged: (z) {
                if (z != _zoomed) setState(() => _zoomed = z);
              },
              child: _imageView(i),
            ),
          ),
        ),
        if (count > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: under + 12,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    // Near-opaque so the count reads over any photo.
                    color: snack.background.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < count; i++)
                        AnimatedContainer(
                          duration: VauletoMotion.fast,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _page ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: i == _page
                                ? snack.text
                                : snack.text.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Text(
                        '${_page + 1} / $count',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: snack.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _imageView(int page) {
    final size = _sizes[page];
    final bytes = _bytes[page];
    if (size == null || bytes == null) {
      return const Center(child: LoadingIndicator());
    }
    final all = widget.source.ocrLines;
    final lines = [
      for (var k = 0; k < all.length; k++)
        if (all[k].page == page) k,
    ];
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: AspectRatio(
          aspectRatio: size.width / size.height,
          child: LayoutBuilder(
            builder: (context, box) {
              final s = box.maxWidth / size.width;
              return Stack(
                children: [
                  Positioned.fill(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.fill,
                      gaplessPlayback: true,
                    ),
                  ),
                  for (final k in lines)
                    Positioned.fromRect(
                      rect: Rect.fromLTRB(
                        all[k].box.left * s,
                        all[k].box.top * s,
                        all[k].box.right * s,
                        all[k].box.bottom * s,
                      ).inflate(2),
                      child: _Box(role: _roleOf(k), onTap: () => _tapLine(k)),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// [under] is the height the collapsed sheet covers at the bottom.
  Widget _lineList(ColorScheme cs, double under) {
    final lines = widget.source.extractedLines;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, under + 8),
      itemCount: lines.length,
      itemBuilder: (_, i) {
        final role = _roleOf(i);
        final (bg, fg, accent) = switch (role) {
          _Role.none => (cs.surfaceContainerHigh, cs.onSurface, cs.primary),
          _Role.value => (
            cs.primaryContainer,
            cs.onPrimaryContainer,
            cs.primary,
          ),
          _Role.label => (
            cs.tertiaryContainer,
            cs.onTertiaryContainer,
            cs.tertiary,
          ),
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _tapLine(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(lines[i], style: TextStyle(color: fg)),
                    ),
                    if (role == _Role.value)
                      Icon(Icons.check_circle_rounded, color: accent, size: 20),
                    if (role == _Role.label)
                      Icon(LucideIcons.tag, color: accent, size: 18),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The picked fields, in a sheet over the page: a handle and a header,
  /// then the fields as connected cards. While picking it shows what to
  /// tap and only the field being filled; everything else is out of reach.
  Widget _fieldsSheet(ThemeData theme, ColorScheme cs) {
    final target = _target;
    final sheetColor = cs.surfaceContainerLow;
    final bottom = MediaQuery.paddingOf(context).bottom + 16;
    return DraggableScrollableSheet(
      key: const ValueKey('fields-sheet'),
      controller: _sheet,
      initialChildSize: _initialSize,
      minChildSize: _collapsed,
      maxChildSize: _full,
      snap: true,
      snapSizes: const [_half],
      builder: (context, scroll) => Material(
        color: sheetColor,
        elevation: 2,
        shadowColor: cs.shadow,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: CustomScrollView(
          controller: scroll,
          slivers: [
            PinnedHeaderSliver(
              child: ColoredBox(
                color: sheetColor,
                child: _sheetHeader(theme, cs),
              ),
            ),
            if (target != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, bottom),
                sliver: SliverToBoxAdapter(
                  child: JoinedSurface(
                    radius: joinedRadius(0, 1),
                    color: _cardColor(theme, cs),
                    child: _fieldCard(theme, cs, target, picking: true),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, bottom),
                // The editor's joined cards: same swipe, same corners.
                sliver: SliverToBoxAdapter(
                  child: JoinedCardColumn(
                    color: _cardColor(theme, cs),
                    items: [
                      for (final p in _picks)
                        JoinedCardItem(
                          key: ObjectKey(p),
                          end: [
                            JoinedAction(
                              icon: Icons.delete_outline_rounded,
                              label: 'Remove',
                              background: Color.alphaBlend(
                                cs.error.withValues(alpha: 0.16),
                                _cardColor(theme, cs),
                              ),
                              foreground: cs.error,
                              removes: true,
                              onTap: () => _remove(p),
                            ),
                          ],
                          child: _fieldCard(theme, cs, p),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Drag handle, then either the pick's instructions or the field count.
  Widget _sheetHeader(ThemeData theme, ColorScheme cs) {
    final count = _picks.length;
    return Column(
      key: const ValueKey('sheet-header'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 12, bottom: 10),
            width: 32,
            height: 4,
            decoration: BoxDecoration(
              color: cs.onSurfaceVariant.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: VauletoMotion.fast,
          // Full width and start-aligned (the default centres a shrunk child).
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.topStart,
            children: [...previous, ?current],
          ),
          child: _target != null
              ? Padding(
                  key: ValueKey('pick-${_aim.name}'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _modeBar(theme, cs),
                )
              : Padding(
                  key: const ValueKey('list'),
                  // Lines up with the text inside the cards below.
                  padding: const EdgeInsets.fromLTRB(32, 0, 16, 12),
                  child: ListenableBuilder(
                    listenable: _sheet,
                    builder: (context, _) {
                      final size = _sheet.isAttached
                          ? _sheet.size
                          : _initialSize;
                      final low = size < _half - 0.02;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            count == 0
                                ? 'No fields yet'
                                : '$count ${count == 1 ? 'field' : 'fields'}'
                                      '${low ? ' · drag up' : ''}',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _imageMode
                                ? 'Tap text on the page to add it as a field.'
                                : 'Tap a line to add it as a field.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  /// What to tap now, and a Done that ends the pick.
  Widget _modeBar(ThemeData theme, ColorScheme cs) {
    final label = _aim == _Aim.label;
    return Container(
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Row(
        children: [
          Icon(
            label ? LucideIcons.tag : LucideIcons.listPlus,
            color: cs.onPrimaryContainer,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label
                  ? 'Tap the text to use as this field’s name'
                  : 'Tap more lines to add them. Tap again to take one out.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('pick-done'),
            onPressed: _stopAiming,
            child: Text(label ? 'Cancel' : 'Done'),
          ),
        ],
      ),
    );
  }

  Color _cardColor(ThemeData theme, ColorScheme cs) =>
      theme.brightness == Brightness.dark
      ? cs.surfaceContainerHighest
      : cs.surfaceContainerHigh;

  /// One field's content, like the editor's cards: the name small on top,
  /// the value under it, then the two ways to fill them from the page.
  /// It sits in a [JoinedCardColumn] (swipe left to remove). [picking]
  /// shows it read-only while a pick is under way.
  Widget _fieldCard(
    ThemeData theme,
    ColorScheme cs,
    _Pick p, {
    bool picking = false,
  }) {
    // An underline only where it can be typed in.
    InputDecoration deco(String hint) =>
        joinedFieldDecoration(cs, editable: !picking, hintText: hint);

    Widget action(_Aim aim, IconData icon, String text) {
      final on = picking && _aim == aim;
      return Expanded(
        child: on
            ? FilledButton.icon(
                onPressed: _stopAiming,
                icon: Icon(icon, size: 16),
                label: Text(text, overflow: TextOverflow.ellipsis),
              )
            : FilledButton.tonalIcon(
                onPressed: picking ? null : () => _arm(p, aim),
                icon: Icon(icon, size: 16),
                label: Text(text, overflow: TextOverflow.ellipsis),
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('field-name'),
            controller: p.label,
            readOnly: picking,
            textCapitalization: TextCapitalization.sentences,
            style: theme.textTheme.labelLarge?.copyWith(color: cs.primary),
            decoration: deco('Name'),
          ),
          TextField(
            key: const ValueKey('field-value'),
            controller: p.value,
            readOnly: picking,
            minLines: 1,
            maxLines: 4,
            style: theme.textTheme.bodyLarge,
            decoration: deco('Value'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              action(_Aim.label, LucideIcons.tag, 'Pick name'),
              const SizedBox(width: 8),
              action(_Aim.value, LucideIcons.listPlus, 'Add lines'),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Role { none, value, label }

/// Pinch to zoom a page. Reports whether it is zoomed so the pager stops
/// turning pages meanwhile; at fit size a one-finger drag turns the page.
class _ZoomPage extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onZoomChanged;
  const _ZoomPage({required this.child, required this.onZoomChanged});

  @override
  State<_ZoomPage> createState() => _ZoomPageState();
}

class _ZoomPageState extends State<_ZoomPage> {
  final _transform = TransformationController();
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
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _transform,
      panEnabled: _zoomed,
      minScale: 1,
      maxScale: 6,
      child: SizedBox.expand(child: widget.child),
    );
  }
}

class _Box extends StatelessWidget {
  final _Role role;
  final VoidCallback onTap;
  const _Box({required this.role, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = role != _Role.none;
    final c = role == _Role.label ? cs.tertiary : cs.primary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: VauletoMotion.fast,
        decoration: BoxDecoration(
          color: c.withValues(alpha: on ? 0.35 : 0.08),
          border: Border.all(
            color: c.withValues(alpha: on ? 1 : 0.45),
            width: on ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }
}
