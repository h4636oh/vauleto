import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/theme/expressive_shapes.dart';
import 'package:vauleto/widgets/add_button.dart';

void main() {
  const rect = Rect.fromLTWH(0, 0, 96, 96);

  test('every shape fits its box and keeps its centre filled', () {
    for (final s in [
      PolarBorder.circle,
      PolarBorder.cookie12,
      PolarBorder.cookie9,
      PolarBorder.softBurst,
      PolarBorder.sunny,
      PolarBorder.clover4,
    ]) {
      final b = s.getOuterPath(rect).getBounds();
      expect(b.left, greaterThanOrEqualTo(-0.01), reason: '$s');
      expect(b.right, lessThanOrEqualTo(96.01), reason: '$s');
      expect(s.getOuterPath(rect).contains(rect.center), isTrue);
    }
  });

  test('the cookie has 12 scallops', () {
    final path = PolarBorder.cookie12.getOuterPath(rect);
    // Walk a circle just inside the scallop tips: it leaves the shape once
    // per notch between them.
    var exits = 0;
    var wasIn = true;
    for (var k = 0; k <= 720; k++) {
      final a = k / 720 * 2 * math.pi;
      final p = rect.center + Offset(math.cos(a), math.sin(a)) * 47;
      final inside = path.contains(p);
      if (wasIn && !inside) exits++;
      wasIn = inside;
    }
    expect(exits, 12);
  });

  test('shapes morph into each other and into a plain circle', () {
    final half = ShapeBorder.lerp(PolarBorder.cookie12, PolarBorder.clover4, 0.5)! as PolarBorder;
    expect(half.terms, [(12, 0.045 / 2), (4, 0.06)]);
    expect(ShapeBorder.lerp(PolarBorder.cookie12, const CircleBorder(), 1), PolarBorder.circle);
    expect(ShapeBorder.lerp(const CircleBorder(), PolarBorder.cookie9, 1), PolarBorder.cookie9);
  });

  test('pills square off only while pressed', () {
    final shape = pressMorph();
    expect(shape.resolve({}), isA<StadiumBorder>());
    expect(shape.resolve({WidgetState.pressed}), isA<RoundedRectangleBorder>());
  });

  testWidgets('the Add button softens while held and rolls on a scallop per tap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(floatingActionButton: AddButton(onPressed: () => taps++)),
    ));
    PolarBorder shape() => tester.widget<FloatingActionButton>(find.byType(FloatingActionButton)).shape! as PolarBorder;
    expect(shape(), PolarBorder.cookie12);

    final g = await tester.startGesture(tester.getCenter(find.byType(FloatingActionButton)));
    await tester.pump();
    expect(shape().terms.single.$2, lessThan(PolarBorder.cookie12.terms.single.$2));
    await g.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(shape(), PolarBorder.cookie12.rotated(1 / 12));
    expect(find.byTooltip('Add a document'), findsOneWidget);
  });
}
