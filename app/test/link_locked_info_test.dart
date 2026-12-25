// "Use while locked" explanation page (lib/screens/link_locked_info_screen.dart)
// and the setup flow's PIN kind (lib/link/link_locked_ui.dart).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/link/link_locked_ui.dart';
import 'package:vauleto/screens/link_locked_info_screen.dart';
import 'package:vauleto/widgets/settings_tiles.dart';

LinkEscrowInfo _info({int failures = 0, int remembered = 0, int? expiresAt, bool? weakPin = false}) => LinkEscrowInfo(
  browserId: 'b1',
  created: 0,
  expiresAt: expiresAt,
  failures: failures,
  remembered: remembered,
  level: 'strongbox',
  hardwareLimit: true,
  weakPin: weakPin,
);

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('General page: every section and the key facts, no status', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: UseWhileLockedInfoScreen()));
    await tester.pumpAndSettle(); // the illustration animates once, then settles
    expect(
      find.text('Use Vauleto from your browser while your phone is locked, with a PIN you type in the browser.'),
      findsOneWidget,
    );
    expect(find.text('Turn on'), findsNothing);
    for (final t in [
      'How it works',
      'Vauleto is locked',
      'Type your PIN in the browser',
      'Copy what you need',
      'What the browser can do while locked',
      'See your list of documents',
      'Copy a value',
      'Download scans',
      'What it can\'t do',
      'Change anything',
      'Unlock Vauleto on this phone',
      'Connect from elsewhere',
      'How it\'s protected',
      '5 wrong PINs in a row turn it off',
      'Deleted when your screen lock is removed',
      'You see every use',
      'Remembered for 7 days at most',
      'When to turn it off',
      'Others use that computer',
      'The computer may be compromised',
    ]) {
      await _scrollTo(tester, find.text(t));
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });

  testWidgets('Reduced motion: settles at once', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(home: UseWhileLockedInfoScreen()),
      ),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('Browser page, off: status and Turn on calls back', (tester) async {
    final browsers = ValueNotifier<Map<String, LinkEscrowInfo>>({});
    var on = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: UseWhileLockedInfoScreen(
          browserName: 'Chrome on laptop',
          browserId: 'b1',
          browsers: browsers,
          onTurnOn: () async {
            on++;
            browsers.value = {'b1': _info(expiresAt: DateTime(2030, 1, 3, 14).millisecondsSinceEpoch)};
          },
          onTurnOff: () async {},
          onChangePin: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chrome on laptop'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await tester.tap(find.byKey(const Key('locked-info-turn-on')));
    await tester.pumpAndSettle();
    expect(on, 1);
    // The status follows the escrow.
    expect(find.text('On until Jan 3 14:00'), findsOneWidget);
    expect(find.text('Turn off'), findsOneWidget);
    expect(find.text('Turn on'), findsNothing);
    await _scrollTo(tester, find.text('What Chrome on laptop can do while locked'));
    expect(find.text('What Chrome on laptop can do while locked'), findsOneWidget);
  });

  testWidgets('Browser page, on: tries, hardware, warnings and actions call back', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: UseWhileLockedInfoScreen(
          browserName: 'Chrome on laptop',
          browserId: 'b1',
          browsers: ValueNotifier({'b1': _info(failures: 2, remembered: 1, weakPin: true)}),
          onTurnOn: () async => calls.add('on'),
          onTurnOff: () async => calls.add('off'),
          onChangePin: () async => calls.add('change'),
          onForget: () async => calls.add('forget'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('On · Never expires'), findsOneWidget);
    expect(find.text('3 of 5 PIN tries left'), findsOneWidget);
    expect(find.text('Protected by StrongBox'), findsOneWidget);
    expect(find.text('Never expires'), findsOneWidget);
    expect(find.text('Weak PIN — set a new one'), findsOneWidget);

    await _scrollTo(tester, find.text('Forget PIN on the browser'));
    await tester.tap(find.text('Forget PIN on the browser'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('locked-info-change')));
    await tester.tap(find.byKey(const Key('locked-info-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('locked-info-turn-off')));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Weak PIN — set a new one'));
    await tester.tap(find.text('Weak PIN — set a new one'));
    await tester.pumpAndSettle();
    expect(calls, ['forget', 'change', 'off', 'change']);
  });

  group('Setup PIN step', () {
    Future<void> openPinStep(WidgetTester tester, void Function(LockedSetupChoice?) got) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async => got(await showUseWhileLockedSetup(ctx, browserName: 'Chrome on laptop')),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }

    TextField field(WidgetTester tester) => tester.widget<TextField>(find.byKey(const Key('locked-pin')));

    testWidgets('letters and numbers by default, obscured, no suggestions', (tester) async {
      await openPinStep(tester, (_) {});
      final f = field(tester);
      expect(f.keyboardType, TextInputType.visiblePassword);
      expect(f.obscureText, isTrue);
      expect(f.autocorrect, isFalse);
      expect(f.enableSuggestions, isFalse);
      final seg = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('locked-pin-kind')));
      expect(seg.selected, {true});
      expect(find.text('Letters & numbers'), findsOneWidget);
      expect(find.text('Numbers only'), findsOneWidget);
      expect(find.text(lockedPinRuleLetters), findsOneWidget);
      // Show / hide.
      await tester.tap(find.byTooltip('Show'));
      await tester.pump();
      expect(field(tester).obscureText, isFalse);
    });

    testWidgets('Numbers only: number keyboard, digits rule, clears a PIN with letters', (tester) async {
      LockedSetupChoice? got;
      await openPinStep(tester, (c) => got = c);
      await tester.enterText(find.byKey(const Key('locked-pin')), 'Kiwi-4938');
      await tester.tap(find.text('Numbers only'));
      await tester.pump();
      expect(field(tester).keyboardType, TextInputType.number);
      expect(field(tester).controller!.text, isEmpty);
      expect(find.text(lockedPinRuleDigits), findsOneWidget);
      await tester.enterText(find.byKey(const Key('locked-pin')), '12ab34');
      expect(field(tester).controller!.text, '1234');
      await tester.enterText(find.byKey(const Key('locked-pin')), '4938271605');
      await tester.enterText(find.byKey(const Key('locked-pin-confirm')), '4938271605');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(got?.pin, '4938271605');
      expect(got?.lifetime, const Duration(days: 7));
    });

    testWidgets('back to letters keeps a digits PIN', (tester) async {
      await openPinStep(tester, (_) {});
      await tester.tap(find.text('Numbers only'));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('locked-pin')), '4938271605');
      await tester.tap(find.text('Letters & numbers'));
      await tester.pump();
      expect(field(tester).controller!.text, '4938271605');
      expect(field(tester).keyboardType, TextInputType.visiblePassword);
    });
  });

  group('Setup steps 1 and 3 in connected cards', () {
    Future<void> open(WidgetTester tester, void Function(LockedSetupChoice?) got) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async => got(await showUseWhileLockedSetup(ctx, browserName: 'Chrome on laptop')),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> toStep3(WidgetTester tester) async {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('locked-pin')), 'Kiwi-4938');
      await tester.enterText(find.byKey(const Key('locked-pin-confirm')), 'Kiwi-4938');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }

    testWidgets('step 1: every fact is a row in one SettingsGroup', (tester) async {
      await open(tester, (_) {});
      expect(find.byType(SettingsGroup), findsOneWidget);
      final rows = find.descendant(of: find.byType(SettingsGroup), matching: find.byType(SettingsTile));
      expect(rows, findsNWidgets(6));
      for (final t in [
        'Chrome on laptop can copy while Vauleto is locked',
        'Only after typing a PIN',
        'Anyone with that computer and the PIN can too',
        'Your phone shows a notification each time',
        '5 wrong PINs turn this off',
        'Closing Vauleto from Recents stops it',
      ]) {
        expect(find.descendant(of: find.byType(SettingsGroup), matching: find.text(t)), findsOneWidget);
      }
      expect(tester.widget<SettingsTile>(rows.first).icon, isNotNull);
    });

    testWidgets('step 3: radio rows in a SettingsGroup, 7 days by default, same result', (tester) async {
      LockedSetupChoice? got;
      await open(tester, (c) => got = c);
      await toStep3(tester);
      expect(find.text('Step 3 of 3'), findsOneWidget);
      final radios = find.descendant(of: find.byType(SettingsGroup), matching: find.byType(SettingsRadioTile));
      expect(radios, findsNWidgets(lockedLifetimes.length));
      final selected = [
        for (final r in tester.widgetList<SettingsRadioTile>(radios))
          if (r.selected) r.title,
      ];
      expect(selected, ['7 days']);
      // Never: the warning appears as its own card.
      await tester.tap(find.text('Never'));
      await tester.pump();
      expect(find.byType(SettingsGroup), findsNWidgets(2));
      expect(find.descendant(of: find.byType(SettingsGroup).last, matching: find.text(lockedNeverWarning)), findsOneWidget);
      // Back to 30 days and turn on.
      await tester.tap(find.text('30 days'));
      await tester.pump();
      expect(find.byType(SettingsGroup), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(got?.pin, 'Kiwi-4938');
      expect(got?.lifetime, const Duration(days: 30));
    });
  });

  test('level labels', () {
    expect(lockedLevelLabel('strongbox'), 'StrongBox');
    expect(lockedLevelLabel('tee'), 'secure hardware');
    expect(lockedLevelLabel('software'), 'software only');
  });
}
