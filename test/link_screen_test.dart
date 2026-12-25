import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/link/link_controller.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/link/link_locked_ui.dart';
import 'package:vauleto/link/link_qr_scan.dart';
import 'package:vauleto/screens/link_browser_screen.dart';
import 'package:vauleto/screens/link_screen.dart';
import 'package:vauleto/widgets/settings_tiles.dart';

Future<void> _settle(WidgetTester tester) async {
  // Storage mocks complete on real async; let them run outside the fake clock.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, Map<String, String> secure) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues(secure);
  await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LinkScreen())));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
}

SettingsMainSwitch _main(WidgetTester tester) => tester.widget<SettingsMainSwitch>(find.byType(SettingsMainSwitch));
SettingsTile _tile(WidgetTester tester, String title) =>
    tester.widget<SettingsTile>(find.widgetWithText(SettingsTile, title));
SettingsSwitchTile _switch(WidgetTester tester, String title) =>
    tester.widget<SettingsSwitchTile>(find.widgetWithText(SettingsSwitchTile, title));

Future<void> _tapRow(WidgetTester tester, String title) async {
  await tester.ensureVisible(find.text(title));
  await tester.tap(find.text(title));
  await _settle(tester);
}

const _paired = {
  'vauleto_link_pairings_v1': '[{"id":"abc","secret":"def","name":"Chrome on laptop","created":1700000000000,"v":2}]',
};

// LinkEscrow.instance is shared by all tests and serialises work per browser
// id, so the test that changes "Use while locked" uses a browser of its own.
const _pairedLocked = {
  'vauleto_link_pairings_v1': '[{"id":"xyz","secret":"def","name":"Chrome on laptop","created":1700000000000,"v":2}]',
};

void main() {
  setUp(() {
    // The escrow's Keystore channel: nothing stored.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannelLinkEscrowPlatform.channel,
      (call) async => call.method == 'all' ? <String, String?>{} : null,
    );
  });
  tearDown(() => LinkController.escrow.browsers.value = const {});

  testWidgets('Off: description first, main switch off and locked, pairing disabled', (tester) async {
    await _open(tester, {});
    expect(find.text('Browser link'), findsOneWidget); // app bar
    expect(find.text('Copy fields and scans from this phone into Chrome or Firefox on your computer.'), findsOneWidget);
    expect(_main(tester).value, isFalse);
    expect(_main(tester).onChanged, isNull); // vault is locked in a fresh provider
    expect(find.text('Unlock Vauleto to change this'), findsOneWidget);
    expect(find.text('Pair a new browser'), findsOneWidget);
    expect(_tile(tester, 'Pair a new browser').onTap, isNull);
    expect(find.text('Turn on Browser link first'), findsOneWidget);
    for (final h in ['Paired browsers', 'Security', 'Help']) {
      expect(find.text(h), findsOneWidget);
    }
    expect(find.text('Connected now'), findsNothing);
    expect(find.text('Use while locked'), findsNothing); // nothing paired
    expect(find.textContaining('address'), findsOneWidget); // only the "Having trouble?" row
  });

  testWidgets('On, nothing paired: pairing enabled; help pages open', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1'});
    expect(_main(tester).value, isTrue);
    expect(_tile(tester, 'Pair a new browser').onTap, isNotNull);
    expect(find.text('Scan the code shown in the extension'), findsOneWidget);

    await _tapRow(tester, 'How to set up');
    expect(find.text('Turn on Browser link'), findsOneWidget);
    expect(find.text('Open the extension on your computer'), findsOneWidget);
    expect(find.text('Tap "Pair a new browser" and scan the code'), findsOneWidget);
    await tester.pageBack();
    await _settle(tester);

    await _tapRow(tester, 'Having trouble?');
    expect(find.textContaining('Can\'t find your phone?'), findsOneWidget);
    expect(find.text('Use the same Wi-Fi on both'), findsOneWidget);
    await tester.pageBack();
    await _settle(tester);

    await _tapRow(tester, 'How it keeps your data safe');
    expect(find.text('Stays on your Wi-Fi'), findsOneWidget);
    expect(find.text('Only browsers you pair'), findsOneWidget);
  });

  testWidgets('Paired: one row per browser that opens its details', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    expect(find.text('Chrome on laptop'), findsOneWidget);
    expect(find.text('Not used yet'), findsOneWidget);
    // Settings live on the details page, not in the list.
    expect(find.text('Ask before connecting'), findsNothing);
    await _tapRow(tester, 'Chrome on laptop');
    expect(find.byType(LinkBrowserScreen), findsOneWidget);
    for (final t in ['Ask before connecting', 'Use while locked', 'Recent activity', 'Remove browser']) {
      expect(find.text(t), findsOneWidget);
    }
    expect(find.text('Nothing yet'), findsOneWidget);
  });

  testWidgets('Details: "Ask before connecting" off by default, stored when switched on', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    await _tapRow(tester, 'Chrome on laptop');
    expect(_switch(tester, 'Ask before connecting').value, isFalse);
    expect(find.text('Connects by itself and shows a notice'), findsOneWidget);
    await tester.tap(find.text('Ask before connecting'));
    await _settle(tester);
    expect(_switch(tester, 'Ask before connecting').value, isTrue);
    expect(find.text('You tap Allow each time'), findsOneWidget);
    final stored = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'vauleto_link_pairings_v1'));
    expect(stored, contains('"ask":true'));
  });

  testWidgets('Details: "Use while locked" off by default; turning on needs an unlocked vault', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    await _tapRow(tester, 'Chrome on laptop');
    expect(_switch(tester, 'Use while locked').value, isFalse);
    expect(find.text('Off. Copy only while Vauleto is unlocked'), findsOneWidget);
    expect(find.text('Change PIN or expiry'), findsNothing);
    await tester.tap(find.text('Use while locked'));
    await _settle(tester);
    expect(find.text('Unlock Vauleto first'), findsOneWidget);
    expect(find.text('Before you turn it on'), findsNothing);
  });

  testWidgets('Security "Use while locked": off opens the only browser to turn it on', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    expect(_switch(tester, 'Use while locked').value, isFalse);
    expect(find.text('Off for every browser'), findsOneWidget);
    await _tapRow(tester, 'Use while locked');
    expect(find.byType(LinkBrowserScreen), findsOneWidget);
  });

  testWidgets('Security "Use while locked": several browsers ask to pick one', (tester) async {
    await _open(tester, {
      'vauleto_link_enabled_v1': '1',
      'vauleto_link_pairings_v1':
          '[{"id":"abc","secret":"def","name":"Chrome on laptop","created":1700000000000,"v":2},'
          '{"id":"ghi","secret":"def","name":"Firefox on desktop","created":1700000000001,"v":2}]',
    });
    await _tapRow(tester, 'Use while locked');
    expect(find.byType(LinkBrowserScreen), findsNothing);
    expect(find.text('Open a browser below to turn it on with a PIN'), findsOneWidget);
  });

  testWidgets('Security "Use while locked": switching off asks, then stops it for all', (tester) async {
    final escrowCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannelLinkEscrowPlatform.channel,
      (call) async {
        escrowCalls.add(call.method);
        return call.method == 'all' ? <String, String?>{} : null;
      },
    );
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._pairedLocked});
    LinkController.escrow.browsers.value = {
      'xyz': LinkEscrowInfo(browserId: 'xyz', created: 0, expiresAt: null, failures: 0, remembered: 1),
    };
    await tester.pump();
    expect(_switch(tester, 'Use while locked').value, isTrue);
    await _tapRow(tester, 'Use while locked');
    expect(find.text('Stop all access while locked?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(escrowCalls, isNot(contains('deleteAll')));
    expect(_switch(tester, 'Use while locked').value, isTrue);
    await _tapRow(tester, 'Use while locked');
    await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
    await _settle(tester);
    expect(escrowCalls, contains('deleteAll'));
    // The escrow then publishes "none" (after writing its access log, which
    // the shared log's chained future does not always finish under the
    // test clock); the row follows it.
    LinkController.escrow.browsers.value = const {};
    await tester.pump();
    expect(_switch(tester, 'Use while locked').value, isFalse);
    expect(find.text('Off for every browser'), findsOneWidget);
  });

  testWidgets('Details: "Use while locked" on shows its rows and turns off', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._pairedLocked});
    LinkController.escrow.browsers.value = {
      'xyz': LinkEscrowInfo(
        browserId: 'xyz',
        created: 0,
        expiresAt: DateTime(2030, 1, 3, 14).millisecondsSinceEpoch,
        failures: 0,
        remembered: 1,
      ),
    };
    await tester.pump();
    expect(find.text('Not used yet · Use while locked until Jan 3'), findsOneWidget); // the list row
    expect(_switch(tester, 'Use while locked').value, isTrue); // Security section
    expect(find.text('On for Chrome on laptop'), findsOneWidget);
    await _tapRow(tester, 'Chrome on laptop');
    expect(_switch(tester, 'Use while locked').value, isTrue);
    expect(find.text('On until Jan 3 14:00'), findsOneWidget);
    expect(find.text('Change PIN or expiry'), findsOneWidget);
    expect(find.text('Forget PIN on the browser'), findsOneWidget);
    await tester.tap(find.text('Use while locked'));
    await _settle(tester);
    expect(_switch(tester, 'Use while locked').value, isFalse);
    expect(find.text('Change PIN or expiry'), findsNothing);
    expect(LinkController.escrow.browsers.value, isEmpty);
  });

  testWidgets('Details: Remove browser asks, then removes it and goes back', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    await _tapRow(tester, 'Chrome on laptop');
    await _tapRow(tester, 'Remove browser');
    expect(find.text('Remove Chrome on laptop?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(find.byType(LinkBrowserScreen), findsOneWidget);

    await _tapRow(tester, 'Remove browser');
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await _settle(tester);
    expect(find.byType(LinkBrowserScreen), findsNothing);
    expect(find.text('Chrome on laptop'), findsNothing);
    final stored = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'vauleto_link_pairings_v1'));
    expect(stored, isNot(contains('abc')));
  });

  testWidgets('"Use while locked" setup: three steps, PIN rules, confirmation, expiry', (tester) async {
    LockedSetupChoice? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => got = await showUseWhileLockedSetup(ctx, browserName: 'Chrome on laptop'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 3'), findsOneWidget);
    expect(find.text('Chrome on laptop can copy while Vauleto is locked'), findsOneWidget);
    expect(find.text('5 wrong PINs turn this off'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 3'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('locked-pin')), '0123456789');
    await tester.pump();
    expect(find.text('Too easy to guess'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('locked-pin')), 'Kiwi-4938');
    await tester.enterText(find.byKey(const Key('locked-pin-confirm')), 'Kiwi-4939');
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('The two PINs differ'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('locked-pin-confirm')), 'Kiwi-4938');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    expect(find.text('Step 3 of 3'), findsOneWidget);
    for (final l in ['1 day', '7 days', '30 days', 'Never']) {
      expect(find.text(l), findsOneWidget);
    }
    await tester.tap(find.text('Never'));
    await tester.pump();
    expect(find.text('Stays on until you turn it off here.'), findsOneWidget);
    // Back keeps what was typed.
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 3'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(got?.pin, 'Kiwi-4938');
    expect(got?.lifetime, isNull);
  });

  group('Pair a browser sheet', () {
    final pub = b64uEncode(Uint8List.fromList(List.generate(32, (i) => i + 1)));
    final sec = b64uEncode(Uint8List.fromList(List.generate(32, (i) => i + 2)));
    final code = 'vauleto-pair:2:$pub:$sec:Firefox%20on%20Linux';
    late List<String> calls;
    late List<bool> photos;

    void scanner({bool ready = true, bool prepares = true, Object? Function()? scan}) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        LiveQrScanner.channel,
        (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'isReady' => ready,
            'prepare' => prepares,
            'scan' => scan!(),
            _ => null,
          };
        },
      );
    }

    setUp(() {
      calls = [];
      photos = [];
      debugPhotoScan = ({required bool camera}) async {
        photos.add(camera);
        return const PairingScanCancelled();
      };
    });
    tearDown(() {
      debugPhotoScan = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        LiveQrScanner.channel,
        null,
      );
    });

    Future<void> openSheet(WidgetTester tester) async {
      await _open(tester, {'vauleto_link_enabled_v1': '1'});
      await _tapRow(tester, 'Pair a new browser');
    }

    Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
      await tester.tap(f);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 2)); // the picker grace's tail
    }

    final scanButton = find.byKey(const ValueKey('pair-scan'));

    testWidgets('shows title, how-to, Scan code, Choose a photo and help', (tester) async {
      await openSheet(tester);
      expect(find.byType(PairBrowserSheet), findsOneWidget);
      expect(find.text('Pair a browser'), findsOneWidget);
      expect(find.textContaining('Open Vauleto Link in your browser'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Scan code'), findsOneWidget);
      expect(find.text('Choose a photo'), findsOneWidget);
      expect(find.text('How to set up'), findsWidgets); // sheet link + the Help row behind it
      await tester.tap(find.widgetWithText(TextButton, 'How to set up'));
      await _settle(tester);
      expect(find.byType(PairBrowserSheet), findsNothing);
      expect(find.text('Open the extension on your computer'), findsOneWidget);
    });

    testWidgets('live scan finds a code: sheet closes and the browser is paired', (tester) async {
      scanner(scan: () => code);
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(calls, ['isReady', 'scan']);
      expect(photos, isEmpty);
      expect(find.byType(PairBrowserSheet), findsNothing);
      expect(find.text('Paired with Firefox on Linux. It connects in a moment.'), findsOneWidget);
      expect(find.text('Firefox on Linux'), findsOneWidget); // the new row
      final stored = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'vauleto_link_pairings_v1'));
      expect(stored, contains(pub));
    });

    testWidgets('cancelled scan keeps the sheet open, with no message', (tester) async {
      scanner(scan: () => null);
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(find.byType(PairBrowserSheet), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Scan code')).onPressed, isNotNull);
      expect(find.textContaining('pairing code'), findsNothing);
    });

    testWidgets('a QR that is not a pairing code, or an outdated one, shows in the sheet', (tester) async {
      var text = 'https://example.com';
      scanner(scan: () => text);
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(find.byType(PairBrowserSheet), findsOneWidget);
      expect(find.textContaining('That isn\'t a Vauleto pairing code'), findsOneWidget);
      text = 'vauleto-pair:1:$pub:$sec:x';
      await tapAndSettle(tester, scanButton);
      expect(find.textContaining('This browser extension is out of date'), findsOneWidget);
      expect(find.textContaining('That isn\'t a Vauleto pairing code'), findsNothing);
    });

    testWidgets('scanner not downloaded yet: gets it ready, then scans', (tester) async {
      scanner(ready: false, scan: () => code);
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(calls, ['isReady', 'prepare', 'scan']);
      expect(find.text('Paired with Firefox on Linux. It connects in a moment.'), findsOneWidget);
    });

    testWidgets('scanner unavailable: falls back to taking a photo', (tester) async {
      scanner(scan: () => throw PlatformException(code: 'UNAVAILABLE'));
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(photos, [true]);
      expect(find.byType(PairBrowserSheet), findsOneWidget);
    });

    testWidgets('scanner download fails: falls back to taking a photo', (tester) async {
      scanner(ready: false, prepares: false);
      await openSheet(tester);
      await tapAndSettle(tester, scanButton);
      expect(calls, ['isReady', 'prepare']);
      expect(photos, [true]);
    });

    testWidgets('Choose a photo reads the gallery; a found code pairs', (tester) async {
      debugPhotoScan = ({required bool camera}) async {
        photos.add(camera);
        return PairingScanFound(LinkPairingCode.tryParse(code)!);
      };
      await openSheet(tester);
      await tapAndSettle(tester, find.text('Choose a photo'));
      expect(photos, [false]);
      expect(find.text('Paired with Firefox on Linux. It connects in a moment.'), findsOneWidget);
    });
  });

  test('linkAgo: short relative times', () {
    final now = DateTime(2026, 6, 10, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(linkAgo(ago(const Duration(seconds: 20)), now: now), 'just now');
    expect(linkAgo(ago(const Duration(minutes: 5)), now: now), '5 min ago');
    expect(linkAgo(ago(const Duration(hours: 2)), now: now), '2 h ago');
    expect(linkAgo(ago(const Duration(hours: 30)), now: now), 'yesterday');
    expect(linkAgo(ago(const Duration(days: 9)), now: now), 'Jun 1');
  });
}
