import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/backup_screen.dart';
import 'package:vauleto/screens/guide/guide_steps.dart';
import 'package:vauleto/screens/onboarding_guide_screen.dart';
import 'package:vauleto/widgets/guide_art.dart';
import 'package:vauleto/widgets/guide_clips.dart';

/// A home page with a button that opens the guide, as the app does. Motion
/// is reduced so the looping pictures hold still and pumpAndSettle ends.
Widget _app({bool firstLaunch = true}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () =>
              OnboardingGuideScreen.show(context, isFirstLaunch: firstLaunch),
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
Finder _stepTitle(int i) => find
    .descendant(
      of: find.byKey(ValueKey('guide-step-${i + 1}')),
      matching: find.text(guideSteps[i].title),
    )
    .last;

const _welcomeTitles = [
  'Welcome to Vauleto',
  'Scan to add',
  'Find it, copy it',
  'Share only what\'s needed',
  'Locked and backed up',
  'Use it on your computer',
  'You\'re all set',
];
final _lastTitle = _welcomeTitles.last;

/// Every clip, for the tests that play them on their own.
final _clips = <String, Widget Function()>{
  'welcome': () => const GuideWelcomeClip(),
  'scan': () => const GuideScanClip(),
  'find-copy': () => const GuideFindCopyClip(),
  'swipe-right': () => const GuideSwipeClip(),
  'swipe-left': () => const GuideSwipeClip(toRight: false),
  'copy-field': () => const GuideCopyFieldClip(),
  'filter': () => const GuideFilterClip(),
  'present': () => const GuidePresentClip(),
  'mask-share': () => const GuideMaskShareClip(),
  'keep-safe': () => const GuideKeepSafeClip(),
  'unlock': () => const GuideUnlockClip(),
  'backup': () => const GuideBackupClip(),
  'link': () => const GuideLinkClip(),
  'link-pairing': () => const GuideLinkClip(pairing: true),
};

Widget _clipApp(Widget clip, {bool reduce = false, ThemeData? theme}) =>
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: Scaffold(
        body: Center(child: SizedBox(width: 320, child: clip)),
      ),
    );

Future<bool> _seen() async =>
    (await SharedPreferences.getInstance()).getBool(
      'has_seen_vaulet_onboarding_v2',
    ) ??
    false;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('first run: Skip goes to the license, which must be accepted', (
    tester,
  ) async {
    await _open(tester);

    expect(find.text('Welcome to Vauleto'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-skip')));
    await tester.pumpAndSettle();

    // Skip lands on the last page; nothing closes until the box is ticked.
    expect(find.text(_lastTitle), findsOneWidget);
    expect(find.text('I accept the license'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsNothing);
    expect(await _seen(), isFalse);

    // Back is blocked too.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_lastTitle), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsOneWidget);
    expect(await _seen(), isTrue);
  });

  testWidgets('welcome: Next and Back walk the pages, then Get started', (
    tester,
  ) async {
    await _open(tester);

    // Page 1: no Back yet, and the dots say where you are.
    expect(
      find.bySemanticsLabel('Page 1 of ${_welcomeTitles.length}'),
      findsOneWidget,
    );
    for (var i = 1; i < _welcomeTitles.length; i++) {
      await tester.tap(find.byKey(const ValueKey('welcome-next')));
      await tester.pumpAndSettle();
      expect(find.text(_welcomeTitles[i]), findsOneWidget);
      expect(
        find.bySemanticsLabel('Page ${i + 1} of ${_welcomeTitles.length}'),
        findsOneWidget,
      );
    }
    // The choices sit on a page of their own, after the optional one.
    expect(find.text('Show me around'), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-restore')), findsOneWidget);
    expect(find.text('Optional'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('welcome-back')));
    await tester.pumpAndSettle();
    expect(
      find.text(_welcomeTitles[_welcomeTitles.length - 2]),
      findsOneWidget,
    );
    expect(find.text('Optional'), findsOneWidget);
    expect(find.text('Show me around'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-get-started')));
    await tester.pumpAndSettle();
    expect(find.text('open guide'), findsOneWidget);
    expect(await _seen(), isTrue);
  });

  testWidgets('Show me around runs the whole walkthrough to Done', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('welcome-skip')));
    await tester.pumpAndSettle();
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
      expect(
        find.text('Step ${i + 1} of ${guideSteps.length}'),
        findsOneWidget,
      );
    }
    expect(find.text('Done'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('guide-next')));
    await tester.pumpAndSettle();
    expect(find.text('How to use Vauleto'), findsNothing);
    expect(find.text('open guide'), findsOneWidget);
  });

  testWidgets('from Settings: walkthrough opens on its sections and can jump', (
    tester,
  ) async {
    await _open(tester, firstLaunch: false);

    expect(find.text('How to use Vauleto'), findsOneWidget);
    expect(find.text('Start the tour'), findsOneWidget);
    expect(find.text('Welcome to Vauleto'), findsNothing);

    // Jump to a section from the list in the top bar.
    await tester.tap(find.byKey(const ValueKey('guide-sections')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Back up'),
      ),
    );
    await tester.pumpAndSettle();
    final firstBackup = guideSteps.indexWhere(
      (s) => s.section.name == 'Back up',
    );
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

  testWidgets('first launch offers restoring a backup once the license is accepted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(child: _app()));
    await tester.tap(find.text('open guide'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('welcome-skip')));
    await tester.pumpAndSettle();
    final restore = find.byKey(const ValueKey('welcome-restore'));
    expect(restore, findsOneWidget);
    // Read and accept first: the license sits above every choice.
    final acceptY = tester.getTopLeft(find.byKey(const ValueKey('welcome-accept'))).dy;
    expect(acceptY, lessThan(tester.getTopLeft(find.byKey(const ValueKey('welcome-get-started'))).dy));
    expect(tester.getTopLeft(find.text('Read the license')).dy, lessThan(acceptY));
    expect(tester.widget<TextButton>(restore).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('welcome-accept')));
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(find.byType(BackupScreen), findsOneWidget);
    expect(find.text('Restore from a backup'), findsOneWidget);
    expect(find.byType(OnboardingGuideScreen), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('has_seen_vaulet_onboarding_v2'), isTrue);
    // Let the file picker's grace timer (it opened on its own) run out.
    await tester.pump(const Duration(minutes: 4));
  });

  testWidgets('unlocking again while the welcome is open adds no second one', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(_app());
    final home = tester.element(find.text('open guide'));
    // First unlock, then the app is reopened and unlocked again.
    await OnboardingGuideScreen.showIfFirstLaunch(home);
    await tester.pumpAndSettle();
    await OnboardingGuideScreen.showIfFirstLaunch(home);
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingGuideScreen), findsOneWidget);
    // Closing it leaves the home page, not a second welcome.
    Navigator.of(tester.element(find.byType(OnboardingGuideScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingGuideScreen), findsNothing);
    expect(OnboardingGuideScreen.welcomeOpen, isFalse);
  });

  testWidgets('pictures animate without errors when motion is on', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: OnboardingGuideScreen(isFirstLaunch: true)),
    );
    for (var f = 0; f < 10; f++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Welcome to Vauleto'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    for (var f = 0; f < 5; f++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text(_welcomeTitles[1]), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every welcome page fits a small phone without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app());
    await tester.tap(find.text('open guide'));
    await tester.pumpAndSettle();
    for (var i = 1; i < _welcomeTitles.length; i++) {
      expect(tester.takeException(), isNull, reason: 'page $i');
      await tester.tap(find.byKey(const ValueKey('welcome-next')));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  group('clips', () {
    for (final MapEntry(key: name, value: make) in _clips.entries) {
      testWidgets('$name plays a whole loop, then stops when removed', (
        tester,
      ) async {
        await tester.pumpWidget(_clipApp(make()));
        expect(
          SchedulerBinding.instance.transientCallbackCount,
          greaterThan(0),
        );
        for (var f = 0; f < 50; f++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: 'frame $f');
        }
        // Gone from the tree: its controller is disposed, nothing ticks.
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        expect(SchedulerBinding.instance.transientCallbackCount, 0);
      });

      testWidgets(
        '$name holds its last frame still with reduced motion, in dark mode too',
        (tester) async {
          await tester.pumpWidget(
            _clipApp(
              make(),
              reduce: true,
              theme: ThemeData(brightness: Brightness.dark),
            ),
          );
          expect(SchedulerBinding.instance.transientCallbackCount, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('reduced motion shows each result, not a blank start', (
      tester,
    ) async {
      await tester.pumpWidget(_clipApp(const GuideScanClip(), reduce: true));
      expect(find.text('03 / 2031'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);

      await tester.pumpWidget(
        _clipApp(const GuideFindCopyClip(), reduce: true),
      );
      expect(find.text('pass'), findsOneWidget);
      expect(find.text('Copied X1234567'), findsOneWidget);

      await tester.pumpWidget(
        _clipApp(const GuideSwipeClip(toRight: false), reduce: true),
      );
      expect(find.text('Deleted · Undo'), findsOneWidget);

      await tester.pumpWidget(_clipApp(const GuidePresentClip(), reduce: true));
      expect(find.text('Hold to exit'), findsOneWidget);

      await tester.pumpWidget(
        _clipApp(const GuideLinkClip(pairing: true), reduce: true),
      );
      expect(find.text('Connected'), findsOneWidget);
    });

    testWidgets('a clip is hidden from screen readers and ignores taps', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _clipApp(const GuideCopyFieldClip(), reduce: true),
      );
      expect(find.bySemanticsLabel(RegExp('Passport')), findsNothing);
      expect(find.byType(GuideStage), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a clip on a page out of view does not tick', (tester) async {
      await tester.pumpWidget(
        _clipApp(const TickerMode(enabled: false, child: GuideScanClip())),
      );
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });
  });
}
