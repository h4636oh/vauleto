import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/link/link_server.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/credential_detail_screen.dart';
import 'package:vauleto/security/native_bridge.dart';

const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
const _nativeChannel = MethodChannel('com.h4636oh.vauleto/native');

final _doc = VaultEntry(
  id: 'd1',
  rootKey: 'Bank card',
  payload: MapNode({
    'Name': ChildScalarNode('Ada Lovelace'),
    'Number': ChildScalarNode('4111 1111'),
    'CVV': ChildScalarNode('123'),
  }),
  createdAt: 1,
  updatedAt: 2,
);

/// What was put on the clipboard and handed to the share sheet.
final _clipboard = <String>[];
final _shared = <String>[];

Future<void> _pump(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  NativeBridge.debugSdkIntOverride = 33; // no copy toast of our own
  addTearDown(() => NativeBridge.debugSdkIntOverride = null);
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  _clipboard.clear();
  _shared.clear();
  final messenger = tester.binding.defaultBinaryMessenger;
  // Haptics and the like: answered at once.
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => null,
  );
  // The sensitive copy (auto-clearing clipboard) of the native side.
  messenger.setMockMethodCallHandler(_nativeChannel, (call) async {
    if (call.method == 'copySensitiveText') {
      _clipboard.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  messenger.setMockMethodCallHandler(_shareChannel, (call) async {
    _shared.add((call.arguments as Map)['text'] as String);
    return 'dev.fluttercommunity.plus/share/unavailable';
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_nativeChannel, null);
    messenger.setMockMethodCallHandler(_shareChannel, null);
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultProvider.overrideWith((ref) => VaultNotifier())],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    CredentialDetailScreen.open(context, entry: _doc),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// The normal top bar (its Edit button), which the selection bar replaces.
Finder get _bar => find.byTooltip('Edit');

void main() {
  testWidgets('no scan: the name sits next to the icon, not in the top bar', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('detail-title')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Bank card')), findsNothing);
  });

  testWidgets('hint says hold to select', (tester) async {
    await _pump(tester);
    expect(find.text('Tap to copy · hold to select'), findsOneWidget);
    expect(find.text('Tap to copy · hold for more'), findsNothing);
  });

  testWidgets('tap copies the value outside selection mode', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('4111 1111'));
    await tester.pump();
    expect(_clipboard, ['4111 1111']);
    expect(find.text('1 selected'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('long-press selects; taps toggle without copying; X exits', (
    tester,
  ) async {
    await _pump(tester);
    await tester.longPress(find.text('Ada Lovelace'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(_bar, findsNothing); // the contextual bar replaced the normal one
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.text('4111 1111'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(_clipboard, isEmpty);

    await tester.tap(find.text('4111 1111'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);
    expect(_bar, findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('deselecting the last row ends selection mode', (tester) async {
    await _pump(tester);
    await tester.longPress(find.text('CVV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CVV'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);
    expect(_bar, findsOneWidget);
  });

  testWidgets('Back clears the selection before leaving', (tester) async {
    await _pump(tester);
    await tester.longPress(find.text('Ada Lovelace'));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsNothing);
    expect(_bar, findsOneWidget); // still on the detail screen
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('Select all, then Copy gives "Label: value" lines', (
    tester,
  ) async {
    await _pump(tester);
    await tester.longPress(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    // The three fields and the Info card's two rows (Added, Last updated).
    expect(find.text('5 selected'), findsOneWidget);
    // Unselect the Info rows so the text is just the fields.
    await tester.tap(find.text('Added'));
    await tester.tap(find.text('Last updated'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();
    expect(_clipboard, ['Name: Ada Lovelace\nNumber: 4111 1111\nCVV: 123']);
    expect(find.text('3 selected'), findsNothing);
  });

  testWidgets('one selected: Copy copies just its value', (tester) async {
    await _pump(tester);
    await tester.longPress(find.text('123'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();
    expect(_clipboard, ['123']);
    expect(find.text('1 selected'), findsNothing);
  });

  testWidgets('Share sends the selected rows as text', (tester) async {
    await _pump(tester);
    await tester.longPress(find.text('Ada Lovelace'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('123'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Share'));
    await tester.pumpAndSettle();
    expect(_shared, ['Name: Ada Lovelace\nCVV: 123']);
    expect(find.text('2 selected'), findsNothing);
    await tester.pump(const Duration(seconds: 5)); // share-sheet grace timer
  });

  testWidgets('Send to computer: only with one row selected and a browser', (
    tester,
  ) async {
    final server = LinkServer.instance;
    server.connections.value = [
      LinkConnection(1, 'b', 'Chrome on Linux', DateTime(2026)),
    ];
    addTearDown(() => server.connections.value = const []);
    await _pump(tester);
    await tester.longPress(find.text('Number'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send to computer'), findsOneWidget);
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byTooltip('Send to computer'), findsNothing);
  });

  testWidgets('no browser connected: no Send to computer', (tester) async {
    await _pump(tester);
    await tester.longPress(find.text('Number'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send to computer'), findsNothing);
    expect(find.byTooltip('Copy'), findsOneWidget);
    expect(find.byTooltip('Share'), findsOneWidget);
  });
}
