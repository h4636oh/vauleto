import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/services/document_scanner_service.dart';
import 'package:vauleto/theme/app_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vauleto/widgets/image_text_picker.dart';
import 'package:vauleto/widgets/joined_cards.dart';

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
          body: TextButton(onPressed: () => ImageTextPicker.show(context, source), child: const Text('open')),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

double _sheetSize(WidgetTester tester) =>
    tester.widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet)).controller!.size;

/// Drags the fields sheet up to full height.
Future<void> _expand(WidgetTester tester) async {
  await tester.drag(find.byKey(const ValueKey('sheet-header')), const Offset(0, -700));
  await tester.pumpAndSettle();
  expect(_sheetSize(tester), closeTo(0.92, 0.01));
}

TextField _field(WidgetTester tester, String key) => tester.widget<TextField>(find.byKey(ValueKey(key)).last);

void main() {
  testWidgets('the title fits beside Skip and "Add 2" (not cut off)', (tester) async {
    // Real fonts: the test font's square glyphs are much wider than Outfit.
    final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
    for (final family in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(family['family'] as String);
      for (final font in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
    // A common phone: 1080 px wide at 3x (360 dp).
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final source = ExtractedDocumentResult(
      extractedLines: const ['Name', 'Asha Rao', 'Address', '12 Lake Road'],
      sourceName: 'doc.pdf',
      isPdf: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppTheme.scheme('vauleto', Brightness.light)),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => ImageTextPicker.show(context, source), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asha Rao'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    expect(find.text('Add 2'), findsOneWidget);
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.byType(AppBar), matching: find.text('Pick fields')),
    );
    expect(title.didExceedMaxLines, isFalse);
    expect(title.size.width, greaterThanOrEqualTo(title.getMaxIntrinsicWidth(double.infinity) - 0.5));
  });

  testWidgets('opens collapsed over the page with a header', (tester) async {
    await _open(tester);
    expect(_sheetSize(tester), closeTo(0.22, 0.01));
    expect(find.text('No fields yet'), findsOneWidget);
    expect(find.text('Tap a line to add it as a field.'), findsOneWidget);

    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    expect(find.text('1 field · drag up'), findsOneWidget);
    await _expand(tester);
    expect(find.text('1 field'), findsOneWidget);
  });

  testWidgets('header is start-aligned with the card text', (tester) async {
    await _open(tester);
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    await _expand(tester);

    final title = tester.getRect(find.text('1 field'));
    final hint = tester.getRect(find.text('Tap a line to add it as a field.'));
    final name = tester.getRect(find.byKey(const ValueKey('field-name')));
    expect(title.left, hint.left);
    expect(title.left, moreOrLessEquals(name.left, epsilon: 0.5));
    // Not centred: the header starts well left of the middle.
    expect(title.left, lessThan(100));
  });

  testWidgets('a field is one joined card: name, value, Pick name, Add lines; swipe removes', (tester) async {
    await _open(tester);
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    await _expand(tester);

    final card = find.ancestor(of: find.byKey(const ValueKey('field-value')), matching: find.byType(JoinedSurface));
    expect(card, findsOneWidget);
    expect(find.byType(JoinedCardColumn), findsOneWidget);
    for (final w in [
      find.byKey(const ValueKey('field-name')),
      find.byKey(const ValueKey('field-value')),
      find.text('Pick name'),
      find.text('Add lines'),
    ]) {
      expect(find.descendant(of: card, matching: w), findsOneWidget);
    }
    // No trash button: removing is the swipe.
    expect(find.byTooltip('Remove field'), findsNothing);
    expect(find.byIcon(LucideIcons.trash2), findsNothing);
    // One card, not separately filled boxes.
    expect(_field(tester, 'field-value').decoration!.filled, isFalse);
    expect(_field(tester, 'field-value').controller!.text, '12 Lake Road');
    expect(find.text('Add 1'), findsOneWidget);

    await tester.dragFrom(tester.getTopRight(card) + const Offset(-6, 6), const Offset(-200, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('No fields yet'), findsOneWidget);
  });

  testWidgets('Add lines collapses the sheet, locks everything else, Done restores', (tester) async {
    await _open(tester);
    await tester.tap(find.text('12 Lake Road'));
    await tester.pumpAndSettle();
    await _expand(tester);
    await tester.tap(find.text('Add lines'));
    await tester.pumpAndSettle();

    // The sheet drops to show the page, with what to do on top.
    expect(_sheetSize(tester), closeTo(0.22, 0.01));
    expect(find.byKey(const ValueKey('pick-done')), findsOneWidget);

    // Only the pick is on offer: no Skip/Add, Pick name and remove are off.
    expect(find.text('Skip'), findsNothing);
    expect(find.text('Add 1'), findsNothing);
    expect(find.byTooltip('Stop picking'), findsOneWidget);
    final pickName = tester.widget<ButtonStyleButton>(
      find.ancestor(of: find.text('Pick name'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
    );
    expect(pickName.onPressed, isNull);
    expect(find.byTooltip('Remove field'), findsNothing);

    // Read-only while picking: no underline.
    expect(_field(tester, 'field-value').decoration!.enabledBorder, InputBorder.none);
    expect(_field(tester, 'field-name').decoration!.focusedBorder, InputBorder.none);

    // Lines tapped now join the value.
    await tester.tap(find.text('Pune 411001').first);
    await tester.pumpAndSettle();
    expect(_field(tester, 'field-value').controller!.text, '12 Lake Road, Pune 411001');

    await tester.tap(find.byKey(const ValueKey('pick-done')));
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('Add 1'), findsOneWidget);
    expect(_sheetSize(tester), closeTo(0.92, 0.01));
    // Editable again: the underline is back.
    final rest = _field(tester, 'field-value').decoration!.enabledBorder;
    expect(rest, isA<UnderlineInputBorder>());
    expect((rest as UnderlineInputBorder).borderSide.width, 1);
    final focus = _field(tester, 'field-name').decoration!.focusedBorder as UnderlineInputBorder;
    expect(focus.borderSide.width, 2);
  });

  testWidgets('Pick name takes one tapped line and ends by itself; X also ends', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Asha Rao'));
    await tester.pumpAndSettle();
    await _expand(tester);

    await tester.tap(find.text('Pick name'));
    await tester.pumpAndSettle();
    expect(_sheetSize(tester), closeTo(0.22, 0.01));
    await tester.tap(find.text('Name').first);
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
    expect(_sheetSize(tester), closeTo(0.92, 0.01));
    expect(_field(tester, 'field-name').controller!.text, 'Name');

    await tester.tap(find.text('Pick name'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stop picking'));
    await tester.pumpAndSettle();
    expect(find.text('Skip'), findsOneWidget);
    expect(_sheetSize(tester), closeTo(0.92, 0.01));
  });
}
