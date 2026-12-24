import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/link_screen.dart';

void main() {
  testWidgets('Browser link screen renders while locked (switch disabled)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LinkScreen())));
    // Storage mocks complete on real async; let them run outside the fake clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.text('Browser link'), findsOneWidget);
    expect(find.text('Allow browser connections'), findsOneWidget);
    expect(find.text('Pair a browser'), findsOneWidget);
    expect(find.textContaining('None yet'), findsOneWidget);
    final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(sw.onChanged, isNull); // vault is locked in a fresh provider
  });
}
