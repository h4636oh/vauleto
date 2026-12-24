import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'motion.dart';

class SwipeAction {
  final IconData icon;
  final String label;
  final Color? background;
  final Color? foreground;
  final VoidCallback onTap;

  const SwipeAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.background,
    this.foreground,
  });
}

enum _Mode { trigger, reveal, dismiss }

/// What a swipe toward one side does.
class SwipeSide {
  final _Mode _mode;
  final List<SwipeAction> actions;

  /// Swipe past the threshold and let go: runs the action, springs back.
  const SwipeSide.trigger(SwipeAction action)
      : _mode = _Mode.trigger,
        actions = const [],
        _single = action;

  /// Swipe open to show buttons; tap one to run it.
  const SwipeSide.reveal(this.actions)
      : _mode = _Mode.reveal,
        _single = null;

  /// Swipe past the threshold: the item slides out, folds away, then runs.
  const SwipeSide.dismiss(SwipeAction action)
      : _mode = _Mode.dismiss,
        actions = const [],
        _single = action;

  final SwipeAction? _single;
  List<SwipeAction> get all => _single != null ? [_single] : actions;
}

/// Rounded, springy swipe actions in the spirit of Material 3 Expressive.
/// [start] is revealed by dragging toward the end (right / down),
/// [end] by dragging toward the start (left / up).
class SwipeActions extends StatefulWidget {
  final Widget child;
  final SwipeSide? start;
  final SwipeSide? end;
  final Axis axis;
  final BorderRadius borderRadius;
  final double actionExtent;

  const SwipeActions({
    super.key,
    required this.child,
    this.start,
    this.end,
    this.axis = Axis.horizontal,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.actionExtent = 84,
  });

  /// Only one row stays open at a time.
  static final ValueNotifier<Object?> _open = ValueNotifier(null);

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<SwipeActions> with TickerProviderStateMixin {
  late final AnimationController _drag = AnimationController.unbounded(vsync: this)..addListener(_onMove);
  late final AnimationController _fold = AnimationController(vsync: this, duration: VauletoMotion.normal, value: 1);
  double _extent = 1;
  bool _armed = false;
  bool _gone = false;

  static const _spring = SpringDescription(mass: 1, stiffness: 420, damping: 24);
  static const _gap = 8.0;

  @override
  void initState() {
    super.initState();
    SwipeActions._open.addListener(_otherOpened);
  }

  @override
  void dispose() {
    SwipeActions._open.removeListener(_otherOpened);
    if (SwipeActions._open.value == this) SwipeActions._open.value = null;
    _drag.dispose();
    _fold.dispose();
    super.dispose();
  }

  void _otherOpened() {
    if (SwipeActions._open.value != this && _drag.value != 0 && !_gone) _springTo(0);
  }

  SwipeSide? _sideFor(double v) => v > 0 ? widget.start : (v < 0 ? widget.end : null);

  double _revealWidth(SwipeSide side) => side.all.length * widget.actionExtent;

  double _threshold(SwipeSide side) =>
      side._mode == _Mode.reveal ? _revealWidth(side) / 2 : (_extent * 0.38).clamp(64.0, 160.0);

  void _onMove() {
    final side = _sideFor(_drag.value);
    final armed = side != null && side._mode != _Mode.reveal && _drag.value.abs() >= _threshold(side);
    if (armed != _armed) {
      _armed = armed;
      if (armed) VauletoMotion.lightHaptic();
    }
    setState(() {});
  }

  void _springTo(double target, [double velocity = 0]) {
    _drag.animateWith(SpringSimulation(_spring, _drag.value, target, velocity));
  }

  void _update(double delta) {
    if (_gone) return;
    var next = _drag.value + delta;
    final side = _sideFor(next);
    if (side == null) {
      next = (next * 0.15).clamp(-12.0, 12.0); // a little give, then nothing
    } else if (side._mode == _Mode.reveal) {
      final w = _revealWidth(side);
      if (next.abs() > w) next = next.sign * (w + (next.abs() - w) * 0.3);
    }
    _drag.value = next;
  }

  Future<void> _end(double velocity) async {
    if (_gone) return;
    final v = _drag.value;
    final side = _sideFor(v);
    if (side == null) return _springTo(0, velocity);
    final fling = velocity.abs() > 900 && velocity.sign == v.sign && v.abs() > 24;
    final past = v.abs() >= _threshold(side) || fling;

    switch (side._mode) {
      case _Mode.reveal:
        if (past) {
          SwipeActions._open.value = this;
          _springTo(v.sign * _revealWidth(side), velocity);
        } else {
          _springTo(0, velocity);
        }
      case _Mode.trigger:
        if (past) {
          VauletoMotion.mediumHaptic();
          side.all.first.onTap();
        }
        _springTo(0, velocity);
      case _Mode.dismiss:
        if (!past) return _springTo(0, velocity);
        _gone = true;
        VauletoMotion.mediumHaptic();
        await _drag.animateTo(
          v.sign * (_extent + 24),
          duration: VauletoMotion.fast,
          curve: Curves.easeInCubic,
        );
        await _fold.animateTo(0, curve: Curves.easeInOutCubic);
        side.all.first.onTap();
    }
  }

  void _close() => _springTo(0);

  @override
  Widget build(BuildContext context) {
    final horizontal = widget.axis == Axis.horizontal;
    final v = _drag.value;
    final side = _sideFor(v);

    return SizeTransition(
      sizeFactor: _fold,
      axis: horizontal ? Axis.vertical : Axis.horizontal,
      child: LayoutBuilder(builder: (context, box) {
        _extent = horizontal ? box.maxWidth : (box.maxHeight.isFinite ? box.maxHeight : 120);
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: horizontal ? (_) => _drag.stop() : null,
          onHorizontalDragUpdate: horizontal ? (d) => _update(d.delta.dx) : null,
          onHorizontalDragEnd: horizontal ? (d) => _end(d.velocity.pixelsPerSecond.dx) : null,
          onVerticalDragStart: horizontal ? null : (_) => _drag.stop(),
          onVerticalDragUpdate: horizontal ? null : (d) => _update(d.delta.dy),
          onVerticalDragEnd: horizontal ? null : (d) => _end(d.velocity.pixelsPerSecond.dy),
          child: Stack(
            children: [
              if (side != null && v != 0)
                Positioned.fill(child: _background(context, side, v)),
              Transform.translate(
                offset: horizontal ? Offset(v, 0) : Offset(0, v),
                child: ClipRRect(borderRadius: widget.borderRadius, child: widget.child),
              ),
              // While open, a tap on the item closes it instead of opening it.
              if (side?._mode == _Mode.reveal && v.abs() > 4)
                Positioned.fill(
                  child: Transform.translate(
                    offset: horizontal ? Offset(v, 0) : Offset(0, v),
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close),
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }

  Widget _background(BuildContext context, SwipeSide side, double v) {
    final cs = Theme.of(context).colorScheme;
    final horizontal = widget.axis == Axis.horizontal;
    final fromStart = v > 0;
    final shown = v.abs();

    if (side._mode == _Mode.reveal) {
      final n = side.all.length;
      final each = ((shown - _gap) / n - _gap).clamp(0.0, widget.actionExtent * 1.6);
      final buttons = [
        for (final a in side.all)
          Padding(
            padding: EdgeInsets.only(left: horizontal ? _gap : 0, top: horizontal ? 0 : _gap),
            child: SizedBox(
              width: horizontal ? each : null,
              height: horizontal ? null : each,
              child: _ActionButton(
                action: a,
                radius: widget.borderRadius,
                visible: (each / widget.actionExtent).clamp(0.0, 1.0),
                onTap: () {
                  _close();
                  a.onTap();
                },
              ),
            ),
          ),
      ];
      return Align(
        alignment: horizontal
            ? (fromStart ? Alignment.centerLeft : Alignment.centerRight)
            : (fromStart ? Alignment.topCenter : Alignment.bottomCenter),
        child: horizontal
            ? Row(mainAxisSize: MainAxisSize.min, children: buttons)
            : Column(mainAxisSize: MainAxisSize.min, children: buttons),
      );
    }

    final a = side.all.first;
    final dismiss = side._mode == _Mode.dismiss;
    // Muted fills: a tint over the surface rather than a saturated container.
    final bg = a.background ??
        Color.alphaBlend((dismiss ? cs.error : cs.tertiary).withValues(alpha: 0.16), cs.surfaceContainerHigh);
    final fg = a.foreground ?? (dismiss ? cs.error : cs.tertiary);
    final progress = (shown / _threshold(side)).clamp(0.0, 1.0);
    final alignment = horizontal
        ? (fromStart ? Alignment.centerLeft : Alignment.centerRight)
        : (fromStart ? Alignment.topCenter : Alignment.bottomCenter);
    return AnimatedContainer(
      duration: VauletoMotion.fast,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: Color.lerp(cs.surfaceContainerHigh, bg, _armed ? 0.9 : 0.5),
        borderRadius: widget.borderRadius,
      ),
      alignment: alignment,
      padding: EdgeInsets.symmetric(horizontal: horizontal ? 24 : 0, vertical: horizontal ? 0 : 16),
      child: Opacity(
        opacity: progress,
        child: AnimatedScale(
          scale: _armed ? 1.15 : 0.75 + 0.2 * progress,
          duration: const Duration(milliseconds: 420),
          curve: Curves.elasticOut,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(a.icon, color: fg),
              if (horizontal) ...[
                const SizedBox(height: 2),
                Text(a.label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final SwipeAction action;
  final BorderRadius radius;
  final double visible;
  final VoidCallback onTap;
  const _ActionButton({required this.action, required this.radius, required this.visible, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = action.foreground ?? cs.onSecondaryContainer;
    return Material(
      color: action.background ?? cs.secondaryContainer,
      borderRadius: radius,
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
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
