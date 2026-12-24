import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/guide/guide_steps.dart';
import 'package:vauleto/screens/onboarding_guide_screen.dart';

/// A home page with a button that opens the guide, as the app does. Motion
/// is reduced so the looping pictures hold still and pumpAndSettle ends.
Widget _app({bool firstLaunch = true}) => MaterialApp(
  builder: (context, child) =>
      MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => OnboardingGuideScreen.show(context, isFirstLaunch: firstLaunch),
          child: const Text('open guide'),
        ),
      ),
    ),
  ),
);

Future<void> _open(WidgetTester tester, {bool firstLaunch = true}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(firstLaunch: firstLaunch));
  await tester.tap(find.text('open guide'));
  await tester.pumpAndSettle();
}

/// The title of step [i] (0-based) on its own page, not inside a picture.
Finder _stepTitle(int i) =>
    find.descendant(of: find.byKey(ValueKey('guide-step-${i + 1}')), matching: find.text(guideSteps[i].title)).last;

Future<bool> _seen() async => (await SharedPreferences.getInstance()).getBool('has_seen_vaulet_onboarding_v2') ?? false;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('first run: Skip goes to the license, which must be accepted', (tester) async {
    await _open(tester);

    expect(find.text('Welcome to Vauleto'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-skip')));
    await tester.pumpAndSettle();

    // Skip lands on the last page; nothing closes until the box is ticked.
    expect(find.text('Add your first document'), findsOneWidget);
    expect(find.text('I accept the license'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsNothing);
    expect(await _seen(), isFalse);

    // Back is blocked too.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Add your first document'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsOneWidget);
    expect(await _seen(), isTrue);
  });

  testWidgets('welcome pages lead to Get started', (tester) async {
    await _open(tester);

    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();
    expect(find.text('Only on this phone'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();
    expect(find.text('Add your first document'), findsOneWidget);
    expect(find.text('Show me around'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsOneWidget);
    expect(await _seen(), isTrue);
  });

  testWidgets('Show me around runs the whole walkthrough to Done', (tester) async {
    await _open(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('welcome-next')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-show-around')));
    await tester.pumpAndSettle();

    expect(find.text('How to use Vauleto'), findsOneWidget);
    expect(_stepTitle(0), findsOneWidget);
    expect(find.text('Step 1 of ${guideSteps.length}'), findsOneWidget);

    for (var i = 1; i < guideSteps.length; i++) {
      await tester.tap(find.byKey(const ValueKey('guide-next')));
      await tester.pumpAndSettle();
      expect(_stepTitle(i), findsOneWidget);
      expect(find.text('Step ${i + 1} of ${guideSteps.length}'), findsOneWidget);
    }
    expect(find.text('Done'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('guide-next')));
    await tester.pumpAndSettle();
    expect(find.text('How to use Vauleto'), findsNothing);
    expect(find.text('open guide'), findsOneWidget);
  });

  testWidgets('from Settings: walkthrough opens on its sections and can jump', (tester) async {
    await _open(tester, firstLaunch: false);

    expect(find.text('How to use Vauleto'), findsOneWidget);
    expect(find.text('Start the tour'), findsOneWidget);
    expect(find.text('Welcome to Vauleto'), findsNothing);

    // Jump to a section from the list in the top bar.
    await tester.tap(find.byKey(const ValueKey('guide-sections')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Back up')));
    await tester.pumpAndSettle();
    final firstBackup = guideSteps.indexWhere((s) => s.section.name == 'Back up');
    expect(_stepTitle(firstBackup), findsOneWidget);

    // Back goes one step back.
    await tester.tap(find.byKey(const ValueKey('guide-back')));
    await tester.pumpAndSettle();
    expect(_stepTitle(firstBackup - 1), findsOneWidget);
  });

  testWidgets('every step fits a small phone without overflow', (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(firstLaunch: false));
    await tester.tap(find.text('open guide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guide-start')));
    await tester.pumpAndSettle();
    for (var i = 1; i < guideSteps.length; i++) {
      expect(tester.takeException(), isNull, reason: 'step $i');
      await tester.tap(find.byKey(const ValueKey('guide-next')));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('pictures animate without errors when motion is on', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: OnboardingGuideScreen(isFirstLaunch: true)));
    for (var f = 0; f < 10; f++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Welcome to Vauleto'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    for (var f = 0; f < 5; f++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Only on this phone'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
