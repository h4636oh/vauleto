import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/screens/present_mode_screen.dart';

void main() {
  const display = MethodChannel('com.h4636oh.vauleto/display');
  final calls = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(display, (call) async {
      calls.add(call.method);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(display, null);
  });

  const entry = VaultEntry(
    id: 'p1',
    rootKey: 'Passport',
    payload: MapNode({
      'Passport number': ChildScalarNode('X1234567'),
      'Name': ChildScalarNode('Jane Doe'),
    }),
    createdAt: 1,
    updatedAt: 1,
  );

  testWidgets('shows fields large, brightens, and back without auth stays', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => PresentModeScreen.open(context, entry),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('X1234567'), findsOneWidget);
    expect(find.text('Jane Doe'), findsOneWidget);
    expect(find.text('Hold to exit'), findsOneWidget);
    expect(calls, contains('enterPresent'));

    // No fingerprint available in tests: authentication fails, so stay.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PresentModeScreen), findsOneWidget);

    // Leaving by any other route (e.g. the vault locking) restores the display.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    expect(calls.last, 'exitPresent');
  });
}
