import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/services/document_scanner_service.dart';
import 'package:vauleto/widgets/image_text_picker.dart';

/// The text-list version of the picker (PDFs), which needs no image.
Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final source = ExtractedDocumentResult(
    extractedLines: const ['Name', 'Asha Rao', 'Address', '12 Lake Road', 'Pune 411001'],
    sourceName: 'doc.pdf',
    isPdf: true,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => ImageTextPicker.show(context, source),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a field card has name, value, Pick name, Add lines and remove', (tester) async {
    await _open(tester);
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();

    expect(find.text('Pick name'), findsOneWidget);
    expect(find.text('Add lines'), findsOneWidget);
    expect(find.byTooltip('Remove field'), findsOneWidget);
    expect(find.text('Add 1'), findsOneWidget);
  });

  testWidgets('Add lines locks everything else and Done ends it', (tester) async {
    await _open(tester);
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add lines'));
    await tester.pumpAndSettle();

    // Only the pick is on offer: no Skip/Add, Pick name and remove are off.
    expect(find.text('Skip'), findsNothing);
    expect(find.text('Add 1'), findsNothing);
    expect(find.byTooltip('Stop picking'), findsOneWidget);
    final pickName = tester.widget<ButtonStyleButton>(
      find.ancestor(of: find.text('Pick name'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
    );
    expect(pickName.onPressed, isNull);
    final remove = tester.widget<IconButton>(
      find.ancestor(of: find.byTooltip('Remove field'), matching: find.byType(IconButton)).first,
    );
    expect(remove.onPressed, isNull);

    // Lines tapped now join the value.
    await tester.tap(find.text('Pune 411001').first);
    await tester.pumpAndSettle();
    final value = tester.widget<TextField>(find.widgetWithText(TextField, 'Value'));
    expect(value.controller!.text, '12 Lake Road, Pune 411001');

    await tester.tap(find.byKey(const ValueKey('pick-done')));
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('Add 1'), findsOneWidget);
  });

  testWidgets('Pick name takes one tapped line and ends by itself; X also ends', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Asha Rao'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pick name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name').first);
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
    final name = tester.widget<TextField>(find.widgetWithText(TextField, 'Name').last);
    expect(name.controller!.text, 'Name');

    await tester.tap(find.text('Pick name'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stop picking'));
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
  });
}
