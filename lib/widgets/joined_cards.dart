// Joined cards (Android 16 / Material 3 Expressive grouped lists): each item
// its own rounded surface, 2 px apart; the first has large top corners, the
// last large bottom corners, the ones between small corners, and a lone item
// is fully rounded. Items swipe sideways to reveal actions.
//
// The swipe follows Android 16's "magnetic" notification swipe (SystemUI
// MagneticNotificationRowManagerImpl): the card sits under the finger from
// the first frame of the drag; its neighbours are pulled along by a fraction
// of its offset and its and their touching corners round off with distance.
// Past a detach threshold the card snaps free: the neighbours spring home and
// the corners spring fully round. Dragging back under the (smaller) attach
// threshold re-attaches it. Removing an item slides it out, folds the gap
// shut, and the new first/last cards ease into their corners.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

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
      // The radius is already animated by the caller (a spring, or straight
      // from the drag). Material's own implicit shape animation (200 ms by
      // default) would restart on every frame and drag the corners behind.
      animationDuration: Duration.zero,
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

// Magnetic swipe, from AOSP SystemUI (Android 16)
// MagneticNotificationRowManager(Impl).kt.

/// Distance (dp) past which the card snaps free of its neighbours
/// (MAGNETIC_DETACH_THRESHOLD_DP = 72).
const joinedDetachThreshold = 72.0;

/// Distance (dp) under which a detached card re-attaches
/// (MAGNETIC_ATTACH_THRESHOLD_DP = 56).
const joinedAttachThreshold = 56.0;

/// How far the neighbours follow, as a fraction of the card's offset, first
/// neighbour then second. SystemUI's MAGNETIC_TRANSLATION_MULTIPLIERS are
/// (0.04, 0.12, 0.5, 0.12, 0.04) of the finger, the swiped row moving 0.5;
/// here the card tracks the finger 1:1, so the neighbours keep the same
/// proportion to the card: 0.12 / 0.5 and 0.04 / 0.5.
const joinedMagnetFollow = [0.24, 0.08];

/// Pre-detach corner rounding: |0.5 * offset| / detach threshold, capped
/// at MAX_PRE_DETACH_ROUNDNESS = 0.8; neighbours' touching corners get
/// ROUNDNESS_MULTIPLIERS' 0.9 of it. Detached, all of them are fully round.
const _preDetachMaxRoundness = 0.8;
const _neighbourRoundness = 0.9;

/// Neighbours spring home at detach and after release
/// (SNAP_BACK_STIFFNESS = 550, SNAP_BACK_DAMPING_RATIO = 0.6).
final joinedSnapBackSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 550,
  ratio: 0.6,
);

/// Neighbours rejoin the pull on re-attach
/// (ATTACH_STIFFNESS = 850, ATTACH_DAMPING_RATIO = 0.95).
final joinedAttachSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 850,
  ratio: 0.95,
);

/// Horizontal travel (dp) before a swipe claims the pointer: Android's
/// ViewConfiguration touch slop (8 dp), not Flutter's 18 px kTouchSlop, so
/// the swipe wins before a text field's own drag/scroll recognizers do.
const joinedSwipeSlop = 8.0;

/// A vertical group of joined, swipeable cards.
class JoinedCardColumn extends StatefulWidget {
  const JoinedCardColumn({super.key, required this.items, this.color});
  final List<JoinedCardItem> items;

  /// Card colour; defaults to surfaceContainerHigh.
  final Color? color;

  @override
  State<JoinedCardColumn> createState() => _JoinedCardColumnState();
}

/// How a change of targets reaches the cards.
enum _Move {
  /// The finger moved: values follow directly (or a running spring is
  /// re-aimed), never lagging behind the drag.
  track,

  /// The card snapped free: corners spring round, neighbours spring home.
  detach,

  /// The card came back: corners and neighbours spring onto the pull.
  attach,

  /// The card was let go short, or closed: everything springs home.
  rejoin,

  /// The group changed (an item came or went): corners ease to their place.
  layout,
}

class _JoinedCardColumnState extends State<JoinedCardColumn> {
  final Map<Key, _JoinedTileState> _tiles = {};

  /// The card being dragged or held open, if any, and whether it has
  /// snapped free of its neighbours.
  Key? _active;
  bool _detached = false;

  /// Items present at first build appear without the fold-in.
  late final Set<Key> _initial = {for (final i in widget.items) i.key};

  @override
  void didUpdateWidget(JoinedCardColumn old) {
    super.didUpdateWidget(old);
    final a = _active;
    if (a != null && !widget.items.any((i) => i.key == a)) {
      // The active card left the group (deleted); neighbours rejoin. Each
      // tile re-aims in its own didUpdateWidget.
      _active = null;
      _detached = false;
    }
  }

  int _indexOf(Key k) => widget.items.indexWhere((i) => i.key == k);

  /// A drag started on [t]: it becomes the active card. An open card that
  /// is grabbed again stays detached.
  void _claim(_JoinedTileState t) {
    if (_active != t._self) {
      _active = t._self;
      _detached = false;
    }
    _apply(_Move.track);
  }

  /// [t] is held open (or is leaving): detached.
  void _hold(_JoinedTileState t) {
    final was = _active == t._self && _detached;
    _active = t._self;
    _detached = true;
    if (!was) _apply(_Move.detach);
  }

  /// [t] moved under the finger.
  void _pulled(_JoinedTileState t) {
    if (_active != t._self) return;
    final v = t._drag.value.abs();
    final canDetach = t._sideFor(t._drag.value).isNotEmpty;
    if (!_detached && canDetach && v >= joinedDetachThreshold) {
      _detached = true;
      _apply(_Move.detach);
      HapticFeedback.selectionClick();
    } else if (_detached && v <= joinedAttachThreshold) {
      _detached = false;
      _apply(_Move.attach);
      HapticFeedback.selectionClick();
    } else {
      _apply(_Move.track);
    }
  }

  /// [t] closes (released short, tapped, or another card opened).
  void _release(_JoinedTileState t, double velocity) {
    if (_active != t._self) return;
    final from = _indexOf(t._self);
    _active = null;
    _detached = false;
    _apply(
      _Move.rejoin,
      velocityOf: (i) {
        final d = (i - from).abs();
        return d >= 1 && d <= joinedMagnetFollow.length
            ? velocity * joinedMagnetFollow[d - 1]
            : 0;
      },
    );
  }

  /// Pushes each card's corner and pull targets for the current state;
  /// [only] limits it to one card.
  void _apply(
    _Move move, {
    _JoinedTileState? only,
    double Function(int index)? velocityOf,
  }) {
    final items = widget.items;
    final n = items.length;
    final a = _active == null ? -1 : _indexOf(_active!);
    final v = a < 0 ? 0.0 : (_tiles[_active]?._drag.value ?? 0.0);
    final self = _detached
        ? 1.0
        : math.min(
            0.5 * v.abs() / joinedDetachThreshold,
            _preDetachMaxRoundness,
          );
    final near = _detached ? 1.0 : self * _neighbourRoundness;
    for (var i = 0; i < n; i++) {
      final t = _tiles[items[i].key];
      if (t == null || (only != null && t != only)) continue;
      var top = i == 0 ? joinedBigRadius : joinedSmallRadius;
      var bottom = i == n - 1 ? joinedBigRadius : joinedSmallRadius;
      var pull = 0.0;
      if (a >= 0) {
        final d = i - a;
        double round(double base, double r) =>
            base + (joinedBigRadius - base) * r;
        if (d == 0) {
          top = round(top, self);
          bottom = round(bottom, self);
        } else if (d == 1) {
          top = round(top, near);
        } else if (d == -1) {
          bottom = round(bottom, near);
        }
        if (!_detached && d != 0 && d.abs() <= joinedMagnetFollow.length) {
          pull = v * joinedMagnetFollow[d.abs() - 1];
        }
      }
      t._aim(top, bottom, pull, move, velocityOf?.call(i) ?? 0);
    }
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
            group: this,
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
    required this.group,
    required this.foldIn,
  });
  final JoinedCardItem item;
  final Color color;
  final bool first;
  final bool last;
  final _JoinedCardColumnState group;
  final bool foldIn;

  @override
  State<_JoinedTile> createState() => _JoinedTileState();
}

class _JoinedTileState extends State<_JoinedTile>
    with TickerProviderStateMixin {
  /// Only one card in the app stays open at a time.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  /// The card's own sideways offset (positive toward the end side): set
  /// straight from the finger while dragging, settled with
  /// [joinedOffsetSpring] after release.
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  );

  /// The magnetic pull from a dragged neighbour, same sign convention.
  late final AnimationController _magnet = AnimationController.unbounded(
    vsync: this,
  );

  /// Top and bottom corner radii.
  late final AnimationController _top = AnimationController.unbounded(
    vsync: this,
    value: widget.first ? joinedBigRadius : joinedSmallRadius,
  );
  late final AnimationController _bottom = AnimationController.unbounded(
    vsync: this,
    value: widget.last ? joinedBigRadius : joinedSmallRadius,
  );
  late final Listenable _shape = Listenable.merge([_top, _bottom]);
  late final Listenable _shift = Listenable.merge([_drag, _magnet]);

  late final AnimationController _fold = AnimationController(
    vsync: this,
    duration: VauletoMotion.normal,
    value: widget.foldIn ? 0 : 1,
  );
  late final CurvedAnimation _foldCurve = CurvedAnimation(
    parent: _fold,
    curve: Curves.easeInOutCubic,
  );

  /// Open far enough that a tap should close it rather than reach the card.
  final ValueNotifier<bool> _isOpen = ValueNotifier(false);

  /// Has focus inside (a field being edited): then a horizontal drag over
  /// it belongs to the text first, as in Android.
  final FocusNode _focus = FocusNode(
    debugLabel: 'joined card',
    canRequestFocus: false,
    skipTraversal: true,
  );

  double _width = 1;
  double _dirSign = 1;
  bool _leaving = false;

  /// The finger's travel since rest, before the edge resistance is applied.
  double _raw = 0;

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  Key get _self => widget.key!;
  _JoinedCardColumnState get _group => widget.group;
  bool get _active => _group._active == _self;

  @override
  void initState() {
    super.initState();
    _group._tiles[_self] = this;
    _open.addListener(_otherOpened);
    _drag.addListener(_syncOpen);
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
    if (!identical(old.group, widget.group)) {
      if (old.group._tiles[_self] == this) old.group._tiles.remove(_self);
      widget.group._tiles[_self] = this;
    }
    // A new first/last position or new neighbours: ease to the new shape.
    _group._apply(_Move.layout, only: this);
  }

  @override
  void dispose() {
    if (_group._tiles[_self] == this) _group._tiles.remove(_self);
    _open.removeListener(_otherOpened);
    if (_open.value == this) _open.value = null;
    _drag.dispose();
    _magnet.dispose();
    _top.dispose();
    _bottom.dispose();
    _foldCurve.dispose();
    _fold.dispose();
    _isOpen.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _syncOpen() {
    final open = _drag.value.abs() > 4 && !_leaving;
    if (_isOpen.value != open) _isOpen.value = open;
  }

  // Spring bookkeeping, so a running spring can be re-aimed in place.
  final Map<AnimationController, double> _targets = {};
  final Map<AnimationController, SpringDescription> _springs = {};

  /// Starts (or re-aims) [c]'s spring toward [target], from where it is.
  void _spring(
    AnimationController c,
    double target,
    SpringDescription spring, [
    double? velocity,
  ]) {
    if (_reduced) {
      c.value = target;
      return;
    }
    if (velocity == null || velocity == 0) {
      if (!c.isAnimating && c.value == target) return;
      if (c.isAnimating &&
          _targets[c] == target &&
          identical(_springs[c], spring)) {
        return;
      }
    }
    _targets[c] = target;
    _springs[c] = spring;
    c.animateWith(
      SpringSimulation(
        spring,
        c.value,
        target,
        velocity ?? c.velocity,
        snapToEnd: true,
      ),
    );
  }

  /// Follows [target] directly, unless a spring is already carrying [c],
  /// in which case that spring is re-aimed (no jump, no restart lag).
  void _follow(AnimationController c, double target) {
    if (c.isAnimating && !_reduced) {
      if (_targets[c] != target) {
        _spring(c, target, _springs[c] ?? joinedShapeSpring, c.velocity);
      }
      return;
    }
    if (c.value != target) c.value = target;
  }

  /// Called by the group with this card's corner and pull targets.
  void _aim(double top, double bottom, double pull, _Move move, double v) {
    switch (move) {
      case _Move.track:
        _follow(_top, top);
        _follow(_bottom, bottom);
        _follow(_magnet, pull);
      case _Move.detach:
        _spring(_top, top, joinedShapeSpring);
        _spring(_bottom, bottom, joinedShapeSpring);
        _spring(_magnet, pull, joinedSnapBackSpring);
      case _Move.attach:
        _spring(_top, top, joinedShapeSpring);
        _spring(_bottom, bottom, joinedShapeSpring);
        _spring(_magnet, pull, joinedAttachSpring);
      case _Move.rejoin:
      case _Move.layout:
        _spring(_top, top, joinedShapeSpring);
        _spring(_bottom, bottom, joinedShapeSpring);
        _spring(_magnet, pull, joinedSnapBackSpring, v == 0 ? null : v);
    }
  }

  void _otherOpened() {
    if (_open.value != this && !_leaving && (_drag.value != 0 || _active)) {
      _close();
    }
  }

  List<JoinedAction> _sideFor(double v) =>
      v > 0 ? widget.item.start : (v < 0 ? widget.item.end : const []);

  double _revealWidth(List<JoinedAction> side) =>
      side.length * joinedActionExtent;

  /// Finger travel to card offset: 1:1 up to the actions' width, then a
  /// little give; toward a side with no actions only a token give.
  double _offsetFor(double raw) {
    final side = _sideFor(raw);
    if (side.isEmpty) return (raw * 0.15).clamp(-12.0, 12.0);
    final w = _revealWidth(side);
    if (raw.abs() <= w) return raw;
    return raw.sign * (w + (raw.abs() - w) * 0.3);
  }

  /// The inverse of [_offsetFor], so a grab mid-settle continues smoothly.
  double _rawFor(double v) {
    final side = _sideFor(v);
    if (side.isEmpty) return v / 0.15;
    final w = _revealWidth(side);
    if (v.abs() <= w) return v;
    return v.sign * (w + (v.abs() - w) / 0.3);
  }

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

  void _start() {
    if (_leaving) return;
    _drag.stop();
    _raw = _rawFor(_drag.value);
    if (_open.value != this) _open.value = this;
    _group._claim(this);
  }

  /// The offset is written straight from the finger, in the same frame as
  /// the pointer event: nothing animates between the finger and the card.
  void _update(double delta) {
    if (_leaving) return;
    _raw += delta * _dirSign;
    _drag.value = _offsetFor(_raw);
    _group._pulled(this);
  }

  void _end(double velocity) {
    if (_leaving) return;
    velocity *= _dirSign;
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
      _group._hold(this);
      _settleTo(v.sign * _revealWidth(side), velocity);
    } else {
      _close(velocity);
    }
  }

  void _close([double velocity = 0]) {
    if (_leaving) return;
    _group._release(this, velocity);
    _settleTo(0, velocity);
  }

  Future<void> _run(JoinedAction a) async {
    if (!a.removes) {
      _close();
      a.onTap();
      return;
    }
    if (_leaving) return;
    _group._hold(this);
    setState(() => _leaving = true);
    _syncOpen();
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

  double _slop() => _focus.hasFocus ? kTouchSlop : joinedSwipeSlop;

  @override
  Widget build(BuildContext context) {
    _dirSign = Directionality.of(context) == TextDirection.rtl ? -1 : 1;

    // The content is built once per tile build; nothing below rebuilds it
    // while the card moves or its corners change.
    final surface = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _shape,
        child: Focus(focusNode: _focus, child: widget.item.child),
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

    // While open, a tap on the card closes it instead of reaching it.
    final card = ValueListenableBuilder<bool>(
      valueListenable: _isOpen,
      child: surface,
      builder: (context, open, surface) => Stack(
        children: [
          surface!,
          if (open)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _close(),
              ),
            ),
        ],
      ),
    );

    final tile = Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _drag,
              builder: (context, _) {
                final v = _drag.value;
                final side = _sideFor(v);
                if (side.isEmpty || v == 0 || _leaving) {
                  return const SizedBox.shrink();
                }
                return _actions(side, v);
              },
            ),
          ),
        ),
        // Moved at paint time only: no build, no layout per frame.
        RepaintBoundary(
          child: _ShiftX(
            listenable: _shift,
            dx: () => (_drag.value + _magnet.value) * _dirSign,
            child: card,
          ),
        ),
      ],
    );

    return SizeTransition(
      sizeFactor: _foldCurve,
      alignment: AlignmentDirectional.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: widget.first ? 0 : joinedGap),
        child: LayoutBuilder(
          builder: (context, box) {
            _width = box.maxWidth;
            return RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              // No actions on either side (e.g. while selecting): no swipe.
              gestures: widget.item.start.isEmpty && widget.item.end.isEmpty
                  ? const {}
                  : {
                      _SwipeRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            _SwipeRecognizer
                          >(
                            () => _SwipeRecognizer(debugOwner: this),
                            (r) => r
                              ..slop = _slop
                              ..dragStartBehavior = DragStartBehavior.down
                              ..onStart = ((_) => _start())
                              ..onUpdate = ((d) => _update(d.delta.dx))
                              ..onEnd = ((d) =>
                                  _end(d.velocity.pixelsPerSecond.dx)),
                          ),
                    },
              child: ValueListenableBuilder<bool>(
                valueListenable: _isOpen,
                child: tile,
                // A tap anywhere else closes an open card.
                builder: (context, open, tile) => TapRegion(
                  enabled: open,
                  onTapOutside: (_) => _close(),
                  child: tile!,
                ),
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

/// A horizontal drag that claims the pointer after [slop] of mostly
/// horizontal travel (Android's ItemTouchHelper / SystemUI SwipeHelper
/// rule: |dx| > slop and |dx| > |dy|), so it wins against the 18 px slop
/// of text fields' selection drags and horizontal scrollables, while a
/// tap (no travel) or a long press (held still) still reach the text.
class _SwipeRecognizer extends HorizontalDragGestureRecognizer {
  _SwipeRecognizer({super.debugOwner});

  double Function() slop = () => joinedSwipeSlop;
  Offset _travel = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _travel = Offset.zero;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _travel += event.localDelta;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final dx = _travel.dx.abs();
    return dx > slop() && dx > _travel.dy.abs();
  }
}

/// Paints its child shifted by [dx] (and hit-tests and reports transforms
/// to match), repainting on [listenable] without rebuilding or relayout.
class _ShiftX extends SingleChildRenderObjectWidget {
  const _ShiftX({required this.listenable, required this.dx, super.child});
  final Listenable listenable;
  final double Function() dx;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShiftX(listenable, dx);

  @override
  void updateRenderObject(BuildContext context, _RenderShiftX renderObject) {
    renderObject
      ..listenable = listenable
      ..dx = dx;
  }
}

class _RenderShiftX extends RenderProxyBox {
  _RenderShiftX(this._listenable, this._dx);

  Listenable _listenable;
  set listenable(Listenable value) {
    if (identical(value, _listenable)) return;
    if (attached) {
      _listenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _listenable = value;
    markNeedsPaint();
  }

  double Function() _dx;
  set dx(double Function() value) {
    _dx = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _listenable.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c != null) context.paintChild(c, offset + Offset(_dx(), 0));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // As Transform: the moved child is hit where it is drawn.
    return hitTestChildren(result, position: position);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintOffset(
      offset: Offset(_dx(), 0),
      position: position,
      hitTest: (result, position) =>
          super.hitTestChildren(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(Matrix4.translationValues(_dx(), 0, 0));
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
