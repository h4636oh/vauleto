import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/widgets/loading_indicator.dart';
import 'package:vauleto/widgets/lock_screen.dart';
import 'package:vauleto/widgets/vauleto_app_icon.dart';
import 'package:vauleto/widgets/vauleto_wordmark.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required VoidCallback onUnlock,
    bool busy = false,
    String? error,
    bool reduceMotion = false,
    Brightness brightness = Brightness.light,
  }) async {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: brightness);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: VauletoLockScreen(onUnlock: onUnlock, busy: busy, error: error),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the mark, wordmark, "Locked" and a large tonal unlock button', (tester) async {
    await pump(tester, onUnlock: () {});
    expect(find.byType(VauletoAppIcon), findsOneWidget);
    expect(find.byType(VauletoWordmark), findsOneWidget);
    expect(find.bySemanticsLabel('Vauleto'), findsWidgets);
    expect(find.text('Locked'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);
    final button = find.byKey(const ValueKey('lock-unlock-button'));
    expect(button, findsOneWidget);
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(72));
    expect(size.width, lessThanOrEqualTo(96));
    expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-error')), findsNothing);
    // Theme surface, not a fixed colour.
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, Theme.of(tester.element(button)).colorScheme.surface);
  });

  testWidgets('tapping the button calls the unlock hook once', (tester) async {
    var calls = 0;
    await pump(tester, onUnlock: () => calls++);
    await tester.tap(find.byKey(const ValueKey('lock-unlock-button')));
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('busy: spinner instead of the fingerprint, taps ignored', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(home: VauletoLockScreen(onUnlock: () => calls++, busy: true)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.byIcon(Icons.fingerprint_rounded), findsNothing);
    expect(find.text('Unlocking…'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lock-unlock-button')));
    await tester.pump();
    expect(calls, 0);
  });

  testWidgets('error state uses the error container colours', (tester) async {
    await pump(tester, onUnlock: () {}, error: 'Failed to load vault records', brightness: Brightness.dark);
    final card = find.byKey(const ValueKey('lock-error'));
    expect(card, findsOneWidget);
    final cs = Theme.of(tester.element(card)).colorScheme;
    expect(tester.widget<Material>(card).color, cs.errorContainer);
    final text = tester.widget<Text>(find.text('Failed to load vault records'));
    expect(text.style?.color, cs.onErrorContainer);
  });

  testWidgets('accessible: labelled button, meets tap-target and contrast guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, onUnlock: () {});
    expect(find.bySemanticsLabel('Unlock with fingerprint or screen lock'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  testWidgets('reduced motion: no entrance animation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: VauletoLockScreen(onUnlock: () {}),
        ),
      ),
    );
    // Fully shown on the first frame.
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.byType(Opacity), findsNothing);
  });
}
