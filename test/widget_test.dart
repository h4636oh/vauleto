import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keyvault/main.dart';

void main() {
  testWidgets('Vaulet App renders lock screen on initial launch', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: KeyVaultApp(),
      ),
    );

    expect(find.text('Vauleto is locked'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);
    // Let the delayed auto-unlock prompt timer run out.
    await tester.pump(const Duration(seconds: 1));
  });
}
