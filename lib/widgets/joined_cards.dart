// Joined cards (Android 16 / Material 3 Expressive grouped lists): each item
// its own rounded surface, 2 px apart; the first has large top corners, the
// last large bottom corners, the ones between small corners, and a lone item
// is fully rounded. Items swipe sideways to reveal actions. A card being
// swiped rounds as it moves, in step with the finger, and its neighbours
// round the corners that touch it, so the group visibly separates; letting
// go springs them back.
// Removing an item slides it out, folds the gap shut, and the new first/last
// cards ease into their corners.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'motion.dart';

const joinedBigRadius = 24.0;
const joinedSmallRadius = 4.0;
const joinedGap = 2.0;

/// The resting corners of an item at [index] in a group of [count].
BorderRadius joinedRadius(int index, int count) => BorderRadius.vertical(
  top: Radius.circular(index == 0 ? joinedBigRadius : joinedSmallRadius),
  bottom: Radius.circular(
    index == count - 1 ? joinedBigRadius : joinedSmallRadius,
  ),
);

/// A borderless text field inside a card, with a quiet underline that says
/// it can be edited: 1 px outlineVariant at rest, 2 px primary while
/// focused (InputDecorator animates between them). [editable] false (a
/// read-only field) shows no line at all.
InputDecoration joinedFieldDecoration(
  ColorScheme cs, {
  bool editable = true,
  String? hintText,
  EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(vertical: 4),
  bool? isDense = true,
}) {
  InputBorder line(Color c, double w) => editable
      ? UnderlineInputBorder(
          borderSide: BorderSide(color: c, width: w),
        )
      : InputBorder.none;
  final rest = line(cs.outlineVariant.withValues(alpha: 0.6), 1);
  return InputDecoration(
    filled: false,
    isDense: isDense,
    hintText: hintText,
    contentPadding: contentPadding,
    border: rest,
    enabledBorder: rest,
    disabledBorder: InputBorder.none,
    focusedBorder: line(cs.primary, 2),
    errorBorder: line(cs.error, 1),
    focusedErrorBorder: line(cs.error, 2),
  );
}

/// A button revealed behind a swiped card.
class JoinedAction {
  const JoinedAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.background,
    this.foreground,
    this.removes = false,
  });
  final IconData icon;
  final String label;
  final Color? background;
  final Color? foreground;
  final VoidCallback onTap;

  /// The card slides out and folds away before [onTap] runs (which should
  /// then drop the item from the list).
  final bool removes;
}

/// One item of a [JoinedCardColumn].
class JoinedCardItem {
  const JoinedCardItem({
    required this.key,
    required this.child,
    this.start = const [],
    this.end = const [],
  });

  /// Identifies the item across rebuilds (e.g. an ObjectKey of the model).
  final Key key;
  final Widget child;

  /// Revealed by swiping toward the end (right in LTR).
  final List<JoinedAction> start;

  /// Revealed by swiping toward the start (left in LTR).
  final List<JoinedAction> end;
}

/// The card's surface; its [radius] is what the group's shape logic set.
class JoinedSurface extends StatelessWidget {
  const JoinedSurface({
    super.key,
    required this.radius,
    required this.color,
    required this.child,
  });
  final BorderRadius radius;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: radius),
      child: child,
    );
  }
}

/// A vertical group of joined, swipeable cards.
class JoinedCardColumn extends StatefulWidget {
  const JoinedCardColumn({super.key, required this.items, this.color});
  final List<JoinedCardItem> items;

  /// Card colour; defaults to surfaceContainerHigh.
  final Color? color;

  @override
  State<JoinedCardColumn> createState() => _JoinedCardColumnState();
}

class _JoinedCardColumnState extends State<JoinedCardColumn> {
  /// How far each card is lifted (0 resting, 1 swiped / leaving). Only the
  /// card and its two neighbours listen to it.
  final Map<Key, ValueNotifier<double>> _lifts = {};

  /// Items present at first build appear without the fold-in.
  late final Set<Key> _initial = {for (final i in widget.items) i.key};

  ValueNotifier<double> _lift(Key k) =>
      _lifts.putIfAbsent(k, () => ValueNotifier(0));

  @override
  void didUpdateWidget(JoinedCardColumn old) {
    super.didUpdateWidget(old);
    final live = {for (final i in widget.items) i.key};
    final gone = _lifts.keys.where((k) => !live.contains(k)).toList();
    for (final k in gone) {
      final n = _lifts.remove(k)!;
      // The leaving card may still be listened to during this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => n.dispose());
    }
  }

  @override
  void dispose() {
    for (final n in _lifts.values) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final n = items.length;
    final color =
        widget.color ?? Theme.of(context).colorScheme.surfaceContainerHigh;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < n; i++)
          _JoinedTile(
            key: items[i].key,
            item: items[i],
            color: color,
            first: i == 0,
            last: i == n - 1,
            lift: _lift(items[i].key),
            above: i > 0 ? _lift(items[i - 1].key) : null,
            below: i < n - 1 ? _lift(items[i + 1].key) : null,
            foldIn: !_initial.contains(items[i].key),
          ),
      ],
    );
  }
}

class _JoinedTile extends StatefulWidget {
  const _JoinedTile({
    super.key,
    required this.item,
    required this.color,
    required this.first,
    required this.last,
    required this.lift,
    required this.above,
    required this.below,
    required this.foldIn,
  });
  final JoinedCardItem item;
  final Color color;
  final bool first;
  final bool last;
  final ValueNotifier<double> lift;
  final ValueNotifier<double>? above;
  final ValueNotifier<double>? below;
  final bool foldIn;

  @override
  State<_JoinedTile> createState() => _JoinedTileState();
}

/// Revealed actions: each [joinedActionExtent] wide when open, including
/// the [joinedActionGap] that separates it from the card. The outermost
/// action sits flush with the group's edge on both sides, so a start action
/// and an end action have the same inset and the same gap to the card.
const joinedActionExtent = 84.0;
const joinedActionGap = 8.0;

/// Sideways travel at which a card (and its neighbours' touching corners)
/// is fully rounded. Corners follow the finger linearly up to here.
const joinedLiftDistance = 48.0;

class _JoinedTileState extends State<_JoinedTile>
    with TickerProviderStateMixin {
  /// Only one card in the app stays open at a time.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 24,
  );

  /// The card's sideways offset. Set straight from the finger while
  /// dragging; springs only after release. Everything that moves with the
  /// swipe (offset, the revealed action, this card's and its neighbours'
  /// corners) is driven from it without rebuilding the list.
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  )..addListener(_onMove);
  late final AnimationController _fold = AnimationController(
    vsync: this,
    duration: VauletoMotion.normal,
    value: widget.foldIn ? 0 : 1,
  );
  late final CurvedAnimation _foldCurve = CurvedAnimation(
    parent: _fold,
    curve: Curves.easeInOutCubic,
  );

  /// Eases the corners when the group changes shape (a card added or
  /// removed, so this one becomes first/last or gets a new neighbour).
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  BorderRadius? _settleFrom;
  BorderRadius? _shown;

  double _width = 1;
  bool _leaving = false;

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _open.addListener(_otherOpened);
    if (widget.foldIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_reduced) {
          _fold.value = 1;
        } else {
          _fold.forward();
        }
      });
    }
  }

  @override
  void didUpdateWidget(_JoinedTile old) {
    super.didUpdateWidget(old);
    final reshaped =
        old.first != widget.first ||
        old.last != widget.last ||
        !identical(old.above, widget.above) ||
        !identical(old.below, widget.below);
    if (reshaped && _shown != null && !_reduced) {
      _settleFrom = _shown;
      _settle.forward(from: 0);
    }
    if (!identical(old.lift, widget.lift)) _onMove();
  }

  @override
  void dispose() {
    _open.removeListener(_otherOpened);
    if (_open.value == this) _open.value = null;
    _drag.dispose();
    _foldCurve.dispose();
    _fold.dispose();
    _settle.dispose();
    super.dispose();
  }

  void _otherOpened() {
    if (_open.value != this && _drag.value != 0 && !_leaving) _springTo(0);
  }

  List<JoinedAction> _sideFor(double v) =>
      v > 0 ? widget.item.start : (v < 0 ? widget.item.end : const []);

  double _revealWidth(List<JoinedAction> side) =>
      side.length * joinedActionExtent;

  void _onMove() {
    // Neighbours listen to this; the notifier only fires when it changes.
    if (!_leaving) {
      widget.lift.value = (_drag.value.abs() / joinedLiftDistance).clamp(
        0.0,
        1.0,
      );
    }
  }

  void _springTo(double target, [double velocity = 0]) {
    if (_reduced) {
      _drag.value = target;
      return;
    }
    _drag.animateWith(SpringSimulation(_spring, _drag.value, target, velocity));
  }

  double _dir(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  void _update(double delta) {
    if (_leaving) return;
    var next = _drag.value + delta * _dir(context);
    final side = _sideFor(next);
    if (side.isEmpty) {
      next = (next * 0.15).clamp(-12.0, 12.0); // a little give, then nothing
    } else {
      final w = _revealWidth(side);
      if (next.abs() > w) next = next.sign * (w + (next.abs() - w) * 0.3);
    }
    _drag.value = next;
  }

  void _end(double velocity) {
    if (_leaving) return;
    velocity *= _dir(context);
    final v = _drag.value;
    final side = _sideFor(v);
    if (side.isEmpty) return _springTo(0, velocity);
    final fling =
        velocity.abs() > 900 && velocity.sign == v.sign && v.abs() > 24;
    if (v.abs() >= _revealWidth(side) / 2 || fling) {
      _open.value = this;
      _springTo(v.sign * _revealWidth(side), velocity);
    } else {
      _springTo(0, velocity);
    }
  }

  void _close() => _springTo(0);

  Future<void> _run(JoinedAction a) async {
    if (!a.removes) {
      _close();
      a.onTap();
      return;
    }
    if (_leaving) return;
    setState(() => _leaving = true);
    widget.lift.value = 1;
    VauletoMotion.mediumHaptic();
    if (!_reduced) {
      final sign = _drag.value == 0 ? -1.0 : _drag.value.sign;
      await _drag.animateTo(
        sign * (_width + 24),
        duration: VauletoMotion.fast,
        curve: Curves.easeInCubic,
      );
      if (!mounted) return;
      await _fold.animateTo(0, curve: Curves.easeInOutCubic);
      if (!mounted) return;
    }
    a.onTap();
  }

  /// Corners for the current lifts: resting shape, pulled toward fully
  /// round in proportion to how far this card or the neighbour on that side
  /// is lifted. No easing here, so the corners track the finger exactly.
  BorderRadius _target() {
    final self = widget.lift.value;
    final up = math.max(self, widget.above?.value ?? 0);
    final down = math.max(self, widget.below?.value ?? 0);
    final top = widget.first ? joinedBigRadius : joinedSmallRadius;
    final bottom = widget.last ? joinedBigRadius : joinedSmallRadius;
    return BorderRadius.vertical(
      top: Radius.circular(top + (joinedBigRadius - top) * up),
      bottom: Radius.circular(bottom + (joinedBigRadius - bottom) * down),
    );
  }

  BorderRadius _radius() {
    final target = _target();
    final from = _settleFrom;
    final t = _settle.value;
    final r = from == null || t >= 1
        ? target
        : BorderRadius.lerp(from, target, Curves.easeOutCubic.transform(t))!;
    return _shown = r;
  }

  @override
  Widget build(BuildContext context) {
    final card = RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          widget.lift,
          widget.above,
          widget.below,
          _settle,
        ]),
        // Only the shape rebuilds while a card moves; the content is kept.
        child: widget.item.child,
        builder: (context, child) => JoinedSurface(
          radius: _radius(),
          color: widget.color,
          child: child!,
        ),
      ),
    );

    return SizeTransition(
      sizeFactor: _foldCurve,
      alignment: AlignmentDirectional.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: widget.first ? 0 : joinedGap),
        child: LayoutBuilder(
          builder: (context, box) {
            _width = box.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (_) {
                _drag.stop();
                if (_open.value != this) _open.value = this;
              },
              onHorizontalDragUpdate: (d) => _update(d.delta.dx),
              onHorizontalDragEnd: (d) => _end(d.velocity.pixelsPerSecond.dx),
              // Rebuilt every drag frame: just this tile's stack, not the
              // card content (kept as [card]).
              child: AnimatedBuilder(
                animation: _drag,
                child: card,
                builder: (context, card) {
                  final v = _drag.value;
                  final side = _sideFor(v);
                  final dir = _dir(context);
                  return Stack(
                    children: [
                      if (side.isNotEmpty && v != 0 && !_leaving)
                        Positioned.fill(child: _actions(side, v)),
                      Transform.translate(
                        offset: Offset(v * dir, 0),
                        child: card,
                      ),
                      // While open, a tap on the card closes it instead.
                      if (v.abs() > 4 && !_leaving)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(v * dir, 0),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _close,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }

  /// The actions in the space the card left behind: the outermost flush
  /// with the group's edge, [joinedActionGap] between actions and between
  /// the last action and the card. Identical geometry on both sides.
  Widget _actions(List<JoinedAction> side, double v) {
    final n = side.length;
    final each = ((v.abs() - n * joinedActionGap) / n).clamp(
      0.0,
      joinedActionExtent * 1.6,
    );
    final visible = (each / (joinedActionExtent - joinedActionGap)).clamp(
      0.0,
      1.0,
    );
    final fromStart = v > 0;
    final gap = const SizedBox(width: joinedActionGap);
    return Align(
      alignment: fromStart
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in side) ...[
            if (!fromStart) gap,
            SizedBox(
              width: each,
              child: _ActionButton(
                action: a,
                visible: visible,
                onTap: () => _run(a),
              ),
            ),
            if (fromStart) gap,
          ],
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.action,
    required this.visible,
    required this.onTap,
  });
  final JoinedAction action;
  final double visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = action.foreground ?? cs.onSecondaryContainer;
    return Material(
      color: action.background ?? cs.secondaryContainer,
      borderRadius: BorderRadius.circular(joinedBigRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Opacity(
          opacity: visible,
          child: Transform.scale(
            scale: 0.6 + 0.4 * visible,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(action.icon, color: fg),
                const SizedBox(height: 2),
                Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
