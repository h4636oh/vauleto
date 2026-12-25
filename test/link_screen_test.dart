import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/link_screen.dart';

Future<void> _open(WidgetTester tester, Map<String, String> secure) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues(secure);
  await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LinkScreen())));
  // Storage mocks complete on real async; let them run outside the fake clock.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
}

ButtonStyleButton _button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()));

const _paired = {
  'vauleto_link_pairings_v1':
      '[{"id":"abc","secret":"def","name":"Chrome on laptop","created":1700000000000}]',
};

void main() {
  testWidgets('Off: steps shown, pair button disabled, switch disabled while locked', (tester) async {
    await _open(tester, {});
    expect(find.text('Browser link'), findsWidgets);
    expect(find.textContaining('Copy fields and scans'), findsNothing); // locked hint instead
    expect(find.text('Unlock Vauleto to change this'), findsOneWidget);
    expect(find.text('How it works'), findsOneWidget);
    expect(find.text('Turn on Browser link.'), findsOneWidget);
    expect(find.textContaining('choose "Pair with phone"'), findsOneWidget);
    expect(find.textContaining('scan the code. That\'s it'), findsOneWidget);
    expect(find.textContaining('address'), findsNothing); // nothing to type
    expect(find.textContaining('Only browsers you paired can connect, and you see when one does'), findsOneWidget);
    expect(find.text('Pair a browser'), findsOneWidget);
    expect(_button(tester, 'Pair a browser').onPressed, isNull);
    final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(sw.value, isFalse);
    expect(sw.onChanged, isNull); // vault is locked in a fresh provider
  });

  testWidgets('On, nothing paired: pairing steps and enabled pair button', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1'});
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    expect(find.text('Pair your browser'), findsOneWidget);
    expect(find.textContaining('choose "Pair with phone"'), findsOneWidget);
    expect(find.text('How it works'), findsNothing);
    expect(_button(tester, 'Pair a browser').onPressed, isNotNull);
    // No address in the main flow; it sits under "Having trouble?".
    expect(find.textContaining('type'), findsNothing);
    expect(find.textContaining('Can\'t find your phone?'), findsNothing);
    await tester.tap(find.text('Having trouble?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Can\'t find your phone?'), findsOneWidget);
  });

  testWidgets('On and paired: list, smaller pair action, collapsed how to use', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    expect(find.text('Paired browsers'), findsOneWidget);
    expect(find.text('Chrome on laptop'), findsOneWidget);
    expect(find.byTooltip('Remove'), findsOneWidget);
    expect(find.text('Pair a browser'), findsNothing);
    expect(_button(tester, 'Pair another browser').onPressed, isNotNull);
    expect(find.text('How to use'), findsOneWidget);
    expect(find.text('Having trouble?'), findsOneWidget);
    expect(find.text('Turn on Browser link.'), findsNothing);
    await tester.tap(find.text('How to use'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on Browser link.'), findsOneWidget);
  });

  testWidgets('"Ask before connecting" per browser: off by default, stored when switched on', (tester) async {
    await _open(tester, {'vauleto_link_enabled_v1': '1', ..._paired});
    final tile = find.widgetWithText(SwitchListTile, 'Ask before connecting');
    expect(tile, findsOneWidget);
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(find.text('Connects by itself; you see a notice'), findsOneWidget);
    await tester.tap(tile);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    expect(find.text('You tap Allow each time'), findsOneWidget);
    final stored = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'vauleto_link_pairings_v1'));
    expect(stored, contains('"ask":true'));
  });
}
