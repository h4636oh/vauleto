import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/entry_editor_screen.dart';
import 'package:vauleto/widgets/joined_cards.dart';

VaultEntry _doc(
  List<String> labels, {
  List<VaultAttachment> attachments = const [],
}) => VaultEntry(
  id: 'd1',
  attachments: attachments,
  rootKey: 'Passport',
  payload: MapNode({for (final l in labels) l: ChildScalarNode('$l value')}),
  createdAt: 1,
  updatedAt: 2,
);

Future<void> _pump(
  WidgetTester tester,
  List<String> labels, {
  bool reduced = false,
  List<VaultAttachment> attachments = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultProvider.overrideWith((ref) => VaultNotifier())],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: EntryEditorScreen(
          existingEntry: _doc(labels, attachments: attachments),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(_surfaceOf(labels.last));
  await tester.pumpAndSettle();
}

Finder _surfaceOf(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(JoinedSurface));

BorderRadius _radius(WidgetTester tester, String label) =>
    tester.widget<JoinedSurface>(_surfaceOf(label)).radius;

void _expectCorners(
  WidgetTester tester,
  String label,
  Radius top,
  Radius bottom,
) {
  final r = _radius(tester, label);
  for (final (got, want) in [
    (r.topLeft, top),
    (r.topRight, top),
    (r.bottomLeft, bottom),
    (r.bottomRight, bottom),
  ]) {
    expect(got.x, moreOrLessEquals(want.x, epsilon: 0.01), reason: label);
  }
}

const _big = Radius.circular(joinedBigRadius);
const _small = Radius.circular(joinedSmallRadius);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('field cards join: big outer corners, small inner ones', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number', 'Country']);

    _expectCorners(tester, 'Name', _big, _small);
    _expectCorners(tester, 'Number', _small, _small);
    _expectCorners(tester, 'Country', _small, _big);

    // Cards sit 2 px apart.
    final a = tester.getRect(_surfaceOf('Name'));
    final b = tester.getRect(_surfaceOf('Number'));
    expect(b.top - a.bottom, moreOrLessEquals(joinedGap));
  });

  testWidgets('a lone field card is fully rounded', (tester) async {
    await _pump(tester, ['Name']);
    _expectCorners(tester, 'Name', _big, _big);
  });

  testWidgets(
    'swiping a card rounds it and parts its neighbours; cancel restores',
    (tester) async {
      await _pump(tester, ['Name', 'Number', 'Country']);

      final gesture = await tester.startGesture(
        tester.getTopRight(_surfaceOf('Number')) + const Offset(-6, 6),
      );
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      _expectCorners(tester, 'Number', _big, _big);
      _expectCorners(tester, 'Name', _big, _big);
      _expectCorners(tester, 'Country', _big, _big);

      // Back under halfway before letting go: it springs back and the
      // group rejoins.
      await gesture.moveBy(const Offset(50, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pumpAndSettle();
      _expectCorners(tester, 'Number', _small, _small);
      _expectCorners(tester, 'Name', _big, _small);
      _expectCorners(tester, 'Country', _small, _big);
    },
  );

  testWidgets('corners follow the finger frame by frame while dragging', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number', 'Country']);
    final column = tester.getRect(find.byType(JoinedCardColumn));

    final gesture = await tester.startGesture(
      tester.getTopRight(_surfaceOf('Number')) + const Offset(-6, 6),
    );
    // Past the touch slop, then small steps, one frame each.
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 16; i++) {
      await gesture.moveBy(const Offset(-4, 0));
      await tester.pump(); // a single frame: no settling
      final dx = column.left - tester.getRect(_surfaceOf('Number')).left;
      final want =
          joinedSmallRadius +
          (joinedBigRadius - joinedSmallRadius) *
              (dx.abs() / joinedLiftDistance).clamp(0.0, 1.0);
      final r = _radius(tester, 'Number');
      expect(r.topLeft.x, moreOrLessEquals(want, epsilon: 0.01));
      expect(r.bottomLeft.x, moreOrLessEquals(want, epsilon: 0.01));
      // The neighbours' touching corners move with it; the far ones stay.
      expect(
        _radius(tester, 'Name').bottomLeft.x,
        moreOrLessEquals(want, epsilon: 0.01),
      );
      expect(_radius(tester, 'Name').topLeft.x, joinedBigRadius);
      expect(
        _radius(tester, 'Country').topLeft.x,
        moreOrLessEquals(want, epsilon: 0.01),
      );
      seen.add(want);
    }
    final mid = seen.where((r) => r > joinedSmallRadius + 1 && r < 23);
    expect(mid.length, greaterThanOrEqualTo(3));
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }
    await gesture.moveBy(const Offset(100, 0));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('start and end actions have the same geometry', (tester) async {
    await _pump(tester, ['Name', 'Number', 'Country']);
    final column = tester.getRect(find.byType(JoinedCardColumn));
    Rect action(String label) => tester.getRect(
      find
          .ancestor(of: find.text(label), matching: find.byType(Material))
          .first,
    );

    // Swipe left: Delete on the right.
    await tester.dragFrom(
      tester.getTopRight(_surfaceOf('Number')) + const Offset(-6, 6),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    final card1 = tester.getRect(_surfaceOf('Number'));
    final del = action('Delete');
    final endInset = column.right - del.right;
    final endGap = del.left - card1.right;

    // Close, then swipe right: On card on the left.
    await tester.tapAt(card1.center);
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(_surfaceOf('Number')) + const Offset(6, 6),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();
    final card2 = tester.getRect(_surfaceOf('Number'));
    final pin = action('On card');
    final startInset = pin.left - column.left;
    final startGap = card2.left - pin.right;

    expect(startInset, moreOrLessEquals(endInset, epsilon: 0.01));
    expect(startGap, moreOrLessEquals(endGap, epsilon: 0.01));
    expect(startInset, moreOrLessEquals(0, epsilon: 0.01));
    expect(startGap, moreOrLessEquals(joinedActionGap, epsilon: 0.01));
    expect(pin.width, moreOrLessEquals(del.width, epsilon: 0.01));
    expect(pin.height, del.height);
    expect(pin.height, card2.height);
    expect(pin.center.dy, moreOrLessEquals(card2.center.dy, epsilon: 0.01));
    expect(del.center.dy, moreOrLessEquals(card1.center.dy, epsilon: 0.01));
  });

  testWidgets(
    'files: Add comes first; its sheet has a title and described options',
    (tester) async {
      await _pump(
        tester,
        ['Name'],
        attachments: const [
          VaultAttachment(
            id: 'a1',
            // 1x1 PNG
            dataBase64:
                'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
            createdAt: 1,
          ),
        ],
      );
      final add = find.text('Add');
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      // Add is the first tile, before the attachments.
      expect(
        tester.getRect(add).right,
        lessThan(tester.getRect(find.byKey(const ValueKey('a1'))).left),
      );
      await tester.tap(add);
      // The haptic before the sheet is a real platform call.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add a file'), findsOneWidget);
      for (final (t, sub) in [
        ('Camera', 'Scan pages with the camera'),
        ('Photo', 'Pick from your photos'),
        ('PDF', 'Choose a PDF file'),
      ]) {
        expect(find.text(t), findsOneWidget);
        expect(find.text(sub), findsOneWidget);
      }
      expect(
        tester.getTopLeft(find.text('Camera')).dy,
        lessThan(tester.getTopLeft(find.text('Photo')).dy),
      );
    },
  );

  testWidgets('editable text in cards and the title has an underline', (
    tester,
  ) async {
    await _pump(tester, ['Name']);
    final cs = Theme.of(tester.element(_surfaceOf('Name'))).colorScheme;
    final fields = find.descendant(
      of: _surfaceOf('Name'),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(2));
    final title = find.descendant(
      of: find.byType(TextFormField),
      matching: find.byType(TextField),
    );
    for (final f in [...fields.evaluate(), ...title.evaluate().take(1)]) {
      final d = (f.widget as TextField).decoration!;
      final rest = d.enabledBorder as UnderlineInputBorder;
      final focus = d.focusedBorder as UnderlineInputBorder;
      expect(rest.borderSide.width, 1);
      expect(rest.borderSide.color, cs.outlineVariant.withValues(alpha: 0.6));
      expect(focus.borderSide.width, 2);
      expect(focus.borderSide.color, cs.primary);
    }
    // Focusing switches the decorator to the focused (primary) line.
    await tester.tap(find.text('Name value'));
    await tester.pumpAndSettle();
    final deco = tester.widget<InputDecorator>(
      find.ancestor(
        of: find.text('Name value'),
        matching: find.byType(InputDecorator),
      ),
    );
    expect(deco.isFocused, isTrue);
  });

  testWidgets('swipe to delete the last card, then undo', (tester) async {
    await _pump(tester, ['Name', 'Number', 'Country']);

    await tester.dragFrom(
      tester.getTopRight(_surfaceOf('Country')) + const Offset(-6, 6),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Country'), findsNothing);
    expect(find.text('Country deleted'), findsOneWidget);
    // Number is now last: its bottom corners grew.
    _expectCorners(tester, 'Number', _small, _big);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Country'), findsOneWidget);
    expect(find.text('Country value'), findsOneWidget);
    _expectCorners(tester, 'Number', _small, _small);
    _expectCorners(tester, 'Country', _small, _big);
  });

  testWidgets('reduced motion: shapes still correct after delete', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number'], reduced: true);
    await tester.dragFrom(
      tester.getTopRight(_surfaceOf('Name')) + const Offset(-6, 6),
      const Offset(-200, 0),
    );
    await tester.pump();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    expect(find.text('Name'), findsNothing);
    _expectCorners(tester, 'Number', _big, _big);
  });
}
