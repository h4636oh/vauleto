import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// Material 3 Expressive shapes (cookie, soft burst, clover, …) as a
/// [ShapeBorder], so they work anywhere a shape does: buttons, Material,
/// ShapeDecoration, ink splashes.
///
/// Each shape is a circle with waves along its edge: a sum of cosine terms
/// (lobes, depth). Because every shape has the same form, any two lerp into
/// each other smoothly, and so does a plain [CircleBorder] (no terms). That
/// is what lets Material animate one shape into another when a widget's
/// shape changes, as Material 3 Expressive does on press.
class PolarBorder extends OutlinedBorder {
  const PolarBorder({this.terms = const [], this.rotation = 0, super.side});

  /// The waves: how many lobes, and how deep (a fraction of the radius).
  final List<(int, double)> terms;

  /// Turns, clockwise (0.5 = half a turn).
  final double rotation;

  /// A plain circle, in this family (so it morphs into the others).
  static const circle = PolarBorder();

  /// The 12-sided cookie: the add button.
  static const cookie12 = PolarBorder(terms: [(12, 0.045)]);

  /// The 9-sided cookie: deeper scallops, for a single big action.
  static const cookie9 = PolarBorder(terms: [(9, 0.055)]);

  /// The soft burst: many shallow points, for highlights.
  static const softBurst = PolarBorder(terms: [(10, 0.09)]);

  /// The sunny: a gentle eight-point sun.
  static const sunny = PolarBorder(terms: [(8, 0.05)]);

  /// The four-leaf clover.
  static const clover4 = PolarBorder(terms: [(4, 0.12)]);

  PolarBorder rotated(double turns) => PolarBorder(terms: terms, rotation: rotation + turns, side: side);

  /// Fewer, shallower waves: a calmer form of the same shape.
  PolarBorder softened(double factor) => PolarBorder(
        terms: [for (final (n, d) in terms) (n, d * factor)],
        rotation: rotation,
        side: side,
      );

  double _radius(double theta) {
    var r = 1.0, max = 1.0;
    for (final (n, d) in terms) {
      r += d * math.cos(n * theta);
      max += d.abs();
    }
    return r / max; // never outside the rect
  }

  static const _points = 144;

  Path _path(Rect rect) {
    final c = rect.center;
    final rx = rect.width / 2, ry = rect.height / 2;
    if (terms.isEmpty) return Path()..addOval(rect);
    final spin = rotation * 2 * math.pi;
    final path = Path();
    for (var k = 0; k < _points; k++) {
      final theta = k / _points * 2 * math.pi;
      final r = _radius(theta);
      final p = c + Offset(math.cos(theta + spin) * rx * r, math.sin(theta + spin) * ry * r);
      k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect.deflate(side.strokeInset));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    // The stroke's centre line, wherever strokeAlign puts it.
    canvas.drawPath(_path(rect.deflate(side.strokeInset - side.width / 2)), side.toPaint());
  }

  @override
  PolarBorder copyWith({BorderSide? side, List<(int, double)>? terms, double? rotation}) =>
      PolarBorder(terms: terms ?? this.terms, rotation: rotation ?? this.rotation, side: side ?? this.side);

  @override
  ShapeBorder scale(double t) => PolarBorder(terms: terms, rotation: rotation, side: side.scale(t));

  /// Blends two shapes: each wave fades out as the other's fades in, and
  /// waves with the same lobe count blend into one.
  static PolarBorder lerpPolar(PolarBorder a, PolarBorder b, double t) {
    final merged = <int, double>{};
    for (final (n, d) in a.terms) {
      merged[n] = (merged[n] ?? 0) + d * (1 - t);
    }
    for (final (n, d) in b.terms) {
      merged[n] = (merged[n] ?? 0) + d * t;
    }
    return PolarBorder(
      terms: [for (final e in merged.entries) if (e.value.abs() > 1e-4) (e.key, e.value)],
      rotation: lerpDouble(a.rotation, b.rotation, t)!,
      side: BorderSide.lerp(a.side, b.side, t),
    );
  }

  static PolarBorder? _asPolar(ShapeBorder? s) => switch (s) {
        PolarBorder p => p,
        CircleBorder(side: final side) => PolarBorder(side: side),
        null => circle,
        _ => null,
      };

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    final from = _asPolar(a);
    return from == null ? super.lerpFrom(a, t) : lerpPolar(from, this, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    final to = _asPolar(b);
    return to == null ? super.lerpTo(b, t) : lerpPolar(this, to, t);
  }

  @override
  bool operator ==(Object other) =>
      other is PolarBorder &&
      other.rotation == rotation &&
      other.side == side &&
      other.terms.length == terms.length &&
      Iterable.generate(terms.length).every((i) => other.terms[i] == terms[i]);

  @override
  int get hashCode => Object.hash(rotation, side, Object.hashAll(terms));

  @override
  String toString() => 'PolarBorder($terms, rotation: $rotation)';
}

/// Material 3 Expressive press feedback for pill buttons: they square off a
/// little while held, then spring back. Material animates the change.
WidgetStateProperty<OutlinedBorder> pressMorph({double pressedRadius = 12}) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(pressedRadius))
          : const StadiumBorder(),
    );
