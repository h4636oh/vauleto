// Joined cards (Android 16 / Material 3 Expressive grouped lists): each item
// its own rounded surface, 2 px apart; the first has large top corners, the
// last large bottom corners, the ones between small corners, and a lone item
// is fully rounded. Items swipe sideways to reveal actions. As in Compose's
// expressive list items, shape follows state rather than drag distance: a
// card that starts being dragged detaches, and it and its neighbours'
// touching corners spring to fully round; when it closes they spring back.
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

/// Revealed actions: each [joinedActionExtent] wide when open, including
/// the [joinedActionGap] that separates it from the card. The outermost
/// action sits flush with the group's edge on both sides, so a start action
/// and an end action have the same inset and the same gap to the card.
const joinedActionExtent = 84.0;
const joinedActionGap = 8.0;

/// Material 3 Expressive motion (androidx compose ExpressiveMotionTokens).
///
/// Shape changes use the fast spatial spring; it is a little underdamped,
/// so corners overshoot slightly before they settle.
final joinedShapeSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 800,
  ratio: 0.6,
);

/// The card's sideways settle after release: the default spatial spring.
final joinedOffsetSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 380,
  ratio: 0.8,
);

/// Release rules (as Compose's AnchoredDraggable / SwipeToDismissBox): past
/// this distance from rest the card opens, short of it it closes...
const joinedPositionalThreshold = 56.0;

/// ...unless it was flung faster than this (px/s), which decides instead.
const joinedVelocityThreshold = 125.0;

/// A vertical group of joined, swipeable cards.
///
/// Shape is driven by state, not by drag distance: when a card starts being
/// dragged it becomes the group's active (detached) card, and its corners
/// and its neighbours' touching corners spring to fully round. When it goes
/// back to rest (or another card takes over) every corner springs back to
/// its place in the group, starting the moment the close begins.
class JoinedCardColumn extends StatefulWidget {
  const JoinedCardColumn({super.key, required this.items, this.color});
  final List<JoinedCardItem> items;

  /// Card colour; defaults to surfaceContainerHigh.
  final Color? color;

  @override
  State<JoinedCardColumn> createState() => _JoinedCardColumnState();
}

class _JoinedCardColumnState extends State<JoinedCardColumn> {
  /// The detached card, if any. Every tile listens, but a tile only animates
  /// when its own target changes: the card and its two neighbours.
  final ValueNotifier<Key?> _active = ValueNotifier(null);

  /// Items present at first build appear without the fold-in.
  late final Set<Key> _initial = {for (final i in widget.items) i.key};

  @override
  void didUpdateWidget(JoinedCardColumn old) {
    super.didUpdateWidget(old);
    final a = _active.value;
    if (a != null && !widget.items.any((i) => i.key == a)) {
      // The detached card left the group (deleted); neighbours rejoin.
      _active.value = null;
    }
  }

  @override
  void dispose() {
    _active.dispose();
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
            active: _active,
            above: i > 0 ? items[i - 1].key : null,
            below: i < n - 1 ? items[i + 1].key : null,
            foldIn: !_initial.contains(items[i].key),
          ),
      ],
    );
  }
}

class _JoinedTile extends StatefulWidget {
  const _JoinedTile({
    required Key super.key,
    required this.item,
    required this.color,
    required this.first,
    required this.last,
    required this.active,
    required this.above,
    required this.below,
    required this.foldIn,
  });
  final JoinedCardItem item;
  final Color color;
  final bool first;
  final bool last;
  final ValueNotifier<Key?> active;
  final Key? above;
  final Key? below;
  final bool foldIn;

  @override
  State<_JoinedTile> createState() => _JoinedTileState();
}

class _JoinedTileState extends State<_JoinedTile>
    with TickerProviderStateMixin {
  /// Only one card in the app stays open at a time.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  /// The card's sideways offset: set straight from the finger while
  /// dragging, settled with [joinedOffsetSpring] after release.
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  );

  /// Top and bottom corner radii, each driven by [joinedShapeSpring] toward
  /// the target the current state asks for. Retargeting starts from the
  /// current value and velocity, so a reversal never jumps.
  late final AnimationController _top = AnimationController.unbounded(
    vsync: this,
    value: _baseTop,
  );
  late final AnimationController _bottom = AnimationController.unbounded(
    vsync: this,
    value: _baseBottom,
  );
  late final Listenable _shape = Listenable.merge([_top, _bottom]);

  late final AnimationController _fold = AnimationController(
    vsync: this,
    duration: VauletoMotion.normal,
    value: widget.foldIn ? 0 : 1,
  );
  late final CurvedAnimation _foldCurve = CurvedAnimation(
    parent: _fold,
    curve: Curves.easeInOutCubic,
  );

  double _width = 1;
  bool _leaving = false;

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double get _baseTop => widget.first ? joinedBigRadius : joinedSmallRadius;
  double get _baseBottom => widget.last ? joinedBigRadius : joinedSmallRadius;

  Key get _self => widget.key!;
  bool get _detached => widget.active.value == _self;

  @override
  void initState() {
    super.initState();
    _open.addListener(_otherOpened);
    widget.active.addListener(_retarget);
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
    if (!identical(old.active, widget.active)) {
      old.active.removeListener(_retarget);
      widget.active.addListener(_retarget);
    }
    // A new first/last position or new neighbours: ease to the new shape.
    _retarget();
  }

  @override
  void dispose() {
    _open.removeListener(_otherOpened);
    widget.active.removeListener(_retarget);
    if (_open.value == this) _open.value = null;
    _drag.dispose();
    _top.dispose();
    _bottom.dispose();
    _foldCurve.dispose();
    _fold.dispose();
    super.dispose();
  }

  /// Points each corner's spring at what the state asks for: fully round
  /// on the side of a detached card (this one or a neighbour), else the
  /// card's place in the group.
  void _retarget() {
    final a = widget.active.value;
    final self = a == _self;
    final up = self || (a != null && a == widget.above);
    final down = self || (a != null && a == widget.below);
    _springCorner(_top, up ? joinedBigRadius : _baseTop);
    _springCorner(_bottom, down ? joinedBigRadius : _baseBottom);
  }

  /// Corner targets, so an unchanged target doesn't restart its spring.
  final Map<AnimationController, double> _targets = {};

  void _springCorner(AnimationController c, double target) {
    if (_targets[c] == target && (c.isAnimating || c.value == target)) return;
    _targets[c] = target;
    if (_reduced) {
      c.value = target;
      return;
    }
    c.animateWith(
      SpringSimulation(
        joinedShapeSpring,
        c.value,
        target,
        c.velocity,
        snapToEnd: true,
      ),
    );
  }

  /// Detach (drag started): this card and its neighbours' touching corners
  /// round off. Detached stays until the card goes back to rest.
  void _detach() {
    if (!_detached) widget.active.value = _self;
  }

  /// Rejoin (the close has begun): the shape springs back now, alongside
  /// the offset settle, not after it.
  void _rejoin() {
    if (_detached) widget.active.value = null;
  }

  void _otherOpened() {
    if (_open.value != this && !_leaving && (_drag.value != 0 || _detached)) {
      _close();
    }
  }

  List<JoinedAction> _sideFor(double v) =>
      v > 0 ? widget.item.start : (v < 0 ? widget.item.end : const []);

  double _revealWidth(List<JoinedAction> side) =>
      side.length * joinedActionExtent;

  void _settleTo(double target, [double velocity = 0]) {
    if (_reduced) {
      _drag.value = target;
      return;
    }
    _drag.animateWith(
      SpringSimulation(
        joinedOffsetSpring,
        _drag.value,
        target,
        velocity,
        snapToEnd: true,
      ),
    );
  }

  double _dir(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  void _start() {
    if (_leaving) return;
    _drag.stop();
    if (_open.value != this) _open.value = this;
    _detach();
  }

  /// Follows the finger 1:1 between the anchors; past them (or toward a
  /// side with no actions) only a little give.
  void _update(double delta) {
    if (_leaving) return;
    var next = _drag.value + delta * _dir(context);
    final side = _sideFor(next);
    if (side.isEmpty) {
      next = (next * 0.15).clamp(-12.0, 12.0);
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
    final bool open;
    if (side.isEmpty) {
      open = false;
    } else if (velocity.abs() >= joinedVelocityThreshold) {
      // A fling decides by its direction.
      open = velocity.sign == v.sign;
    } else {
      open = v.abs() >= joinedPositionalThreshold;
    }
    if (open) {
      _open.value = this;
      _settleTo(v.sign * _revealWidth(side), velocity);
    } else {
      _close(velocity);
    }
  }

  void _close([double velocity = 0]) {
    if (_leaving) return;
    _rejoin();
    _settleTo(0, velocity);
  }

  Future<void> _run(JoinedAction a) async {
    if (!a.removes) {
      _close();
      a.onTap();
      return;
    }
    if (_leaving) return;
    _detach();
    setState(() => _leaving = true);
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

  @override
  Widget build(BuildContext context) {
    final card = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _shape,
        // Only the shape rebuilds while corners move; the content is kept.
        child: widget.item.child,
        builder: (context, child) => JoinedSurface(
          radius: BorderRadius.vertical(
            top: Radius.circular(math.max(0, _top.value)),
            bottom: Radius.circular(math.max(0, _bottom.value)),
          ),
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
              onHorizontalDragStart: (_) => _start(),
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
                  final open = v.abs() > 4 && !_leaving;
                  return TapRegion(
                    // A tap anywhere else closes an open card.
                    enabled: open,
                    onTapOutside: (_) => _close(),
                    child: Stack(
                      children: [
                        if (side.isNotEmpty && v != 0 && !_leaving)
                          Positioned.fill(child: _actions(side, v)),
                        Transform.translate(
                          offset: Offset(v * dir, 0),
                          child: card,
                        ),
                        // While open, a tap on the card closes it instead.
                        if (open)
                          Positioned.fill(
                            child: Transform.translate(
                              offset: Offset(v * dir, 0),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _close(),
                              ),
                            ),
                          ),
                      ],
                    ),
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
