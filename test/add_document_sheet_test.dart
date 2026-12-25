import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/screens/vault_home_screen.dart';

void main() {
  Future<List<String?>> openAndTap(WidgetTester tester, String? tapText) async {
    final results = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    results.add(await showAddDocumentSheet(context)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Add a document'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Manual'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(
      find.text('Scan or pick a photo or PDF; the details fill in for you'),
      findsOneWidget,
    );
    expect(find.text('Type the details yourself'), findsOneWidget);

    if (tapText != null) {
      await tester.tap(find.text(tapText));
      await tester.pumpAndSettle();
      expect(find.text('Add a document'), findsNothing);
    }
    return results;
  }

  testWidgets('tapping Auto returns auto', (tester) async {
    expect(await openAndTap(tester, 'Auto'), ['auto']);
  });

  testWidgets('tapping Manual returns manual', (tester) async {
    expect(await openAndTap(tester, 'Manual'), ['manual']);
  });
}
