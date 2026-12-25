// Joined cards (Android 16 / Material 3 Expressive grouped lists): each item
// its own rounded surface, 2 px apart; the first has large top corners, the
// last large bottom corners, the ones between small corners, and a lone item
// is fully rounded. Items swipe sideways to reveal actions. A card being
// swiped rounds fully as it lifts and its neighbours round the corners that
// touch it, so the group visibly separates; letting go settles them back.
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

class _JoinedTileState extends State<_JoinedTile>
    with TickerProviderStateMixin {
  /// Only one card in the app stays open at a time.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 24,
  );
  static const _actionExtent = 84.0;
  static const _actionGap = 8.0;

  /// Sideways travel at which the card is fully lifted (fully rounded).
  static const _liftDistance = 32.0;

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
  void dispose() {
    _open.removeListener(_otherOpened);
    if (_open.value == this) _open.value = null;
    _drag.dispose();
    _foldCurve.dispose();
    _fold.dispose();
    super.dispose();
  }

  void _otherOpened() {
    if (_open.value != this && _drag.value != 0 && !_leaving) _springTo(0);
  }

  List<JoinedAction> _sideFor(double v) =>
      v > 0 ? widget.item.start : (v < 0 ? widget.item.end : const []);

  double _revealWidth(List<JoinedAction> side) => side.length * _actionExtent;

  void _onMove() {
    // Neighbours follow this; the notifier only fires when it changes.
    if (!_leaving) {
      widget.lift.value = (_drag.value.abs() / _liftDistance).clamp(0.0, 1.0);
    }
    setState(() {});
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
    _leaving = true;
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

  /// Target corners: resting shape, pulled toward fully round where this
  /// card or the neighbour on that side is lifted.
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

  @override
  Widget build(BuildContext context) {
    final v = _drag.value;
    final side = _sideFor(v);
    final dir = _dir(context);
    final card = RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.lift, widget.above, widget.below]),
        // Only the shape rebuilds while a neighbour moves; the content is kept.
        child: widget.item.child,
        builder: (context, child) => TweenAnimationBuilder<BorderRadius?>(
          tween: BorderRadiusTween(end: _target()),
          duration: _reduced
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: child,
          builder: (context, r, child) => JoinedSurface(
            radius: r ?? BorderRadius.zero,
            color: widget.color,
            child: child!,
          ),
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
              child: Stack(
                children: [
                  if (side.isNotEmpty && v != 0 && !_leaving)
                    Positioned.fill(child: _actions(context, side, v, dir)),
                  Transform.translate(offset: Offset(v * dir, 0), child: card),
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
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _actions(
    BuildContext context,
    List<JoinedAction> side,
    double v,
    double dir,
  ) {
    final n = side.length;
    final each = ((v.abs() - _actionGap) / n - _actionGap).clamp(
      0.0,
      _actionExtent * 1.6,
    );
    final fromStart = v > 0;
    return Align(
      alignment: fromStart
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final a in side)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: _actionGap),
              child: SizedBox(
                width: each,
                child: _ActionButton(
                  action: a,
                  visible: (each / _actionExtent).clamp(0.0, 1.0),
                  onTap: () => _run(a),
                ),
              ),
            ),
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
