import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/widgets/page_indicator.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget w) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: w))));

  testWidgets('nothing for a single page', (tester) async {
    await pump(tester, const PageIndicator(count: 1, current: 0));
    expect(find.byType(AnimatedContainer), findsNothing);
    expect(find.textContaining('/'), findsNothing);
  });

  testWidgets('dots up to the limit, no text', (tester) async {
    await pump(tester, const PageIndicator(count: PageIndicator.maxDots, current: 2));
    expect(find.byType(AnimatedContainer), findsNWidgets(PageIndicator.maxDots));
    expect(find.textContaining('/'), findsNothing);
  });

  testWidgets('"n / N" beyond the limit, also on dark', (tester) async {
    await pump(tester, const PageIndicator(count: 12, current: 2, onDark: true));
    expect(find.byType(AnimatedContainer), findsNothing);
    expect(find.text('3 / 12'), findsOneWidget);
    expect(tester.widget<Text>(find.text('3 / 12')).style?.color, Colors.white);
  });
}
