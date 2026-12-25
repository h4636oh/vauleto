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

  Future<TestGesture> grab(WidgetTester tester, String label) =>
      tester.startGesture(
        tester.getTopRight(_surfaceOf(label)) + const Offset(-6, 6),
      );

  double left(WidgetTester tester, String label) =>
      tester.getRect(_surfaceOf(label)).left -
      tester.getRect(find.byType(JoinedCardColumn)).left;

  testWidgets(
    'the card is under the finger on the same frame, from over the text',
    (tester) async {
      await _pump(tester, ['Name', 'Number', 'Country']);
      // Grab the value text itself (a TextField), not the card padding.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Number value')),
      );
      // Under the 8 dp slop nothing moves (a tap or long press may follow).
      await gesture.moveBy(const Offset(-3, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-3, 0));
      await tester.pump();
      expect(left(tester, 'Number'), 0);
      // Past it: the swipe wins against the field's own drag, and the card
      // jumps to the finger's full travel, not travel minus the slop.
      var finger = -9.0;
      await gesture.moveBy(const Offset(-3, 0));
      await tester.pump();
      expect(left(tester, 'Number'), moreOrLessEquals(finger, epsilon: 0.01));
      // Every move shows on the very next frame, exactly, both ways.
      for (final dx in [-1.0, -5.0, -13.0, -2.0, 7.0, 11.0, -20.0, 3.0]) {
        await gesture.moveBy(Offset(dx, 0));
        finger += dx;
        await tester.pump();
        expect(
          left(tester, 'Number'),
          moreOrLessEquals(finger, epsilon: 0.01),
          reason: 'finger at $finger',
        );
        // Still attached (< 72): the neighbours follow in the same frame.
        expect(
          left(tester, 'Name'),
          moreOrLessEquals(finger * joinedMagnetFollow[0], epsilon: 0.01),
        );
      }
      // The field did not take the drag: no focus, no selection.
      final field = tester.widget<EditableText>(
        find
            .descendant(
              of: _surfaceOf('Number'),
              matching: find.byType(EditableText),
            )
            .last,
      );
      expect(field.focusNode.hasFocus, isFalse);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(left(tester, 'Number'), 0);
    },
  );

  testWidgets('magnetic: neighbours follow, detach past 72, rejoin under 56', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number', 'Country', 'Notes']);
    final gesture = await grab(tester, 'Number');
    await gesture.moveBy(const Offset(-10, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    // Attached at 40: first neighbours follow 0.24, the second 0.08; corners
    // round with distance (SystemUI: 0.5 * offset / 72, neighbours 0.9 of it).
    expect(left(tester, 'Number'), moreOrLessEquals(-40, epsilon: 0.01));
    expect(left(tester, 'Name'), moreOrLessEquals(-40 * 0.24, epsilon: 0.01));
    expect(
      left(tester, 'Country'),
      moreOrLessEquals(-40 * 0.24, epsilon: 0.01),
    );
    expect(left(tester, 'Notes'), moreOrLessEquals(-40 * 0.08, epsilon: 0.01));
    final r = 0.5 * 40 / joinedDetachThreshold;
    double lerp(double base, double t) => base + (joinedBigRadius - base) * t;
    expect(
      _radius(tester, 'Number').topLeft.x,
      moreOrLessEquals(lerp(joinedSmallRadius, r), epsilon: 0.01),
    );
    expect(
      _radius(tester, 'Name').bottomLeft.x,
      moreOrLessEquals(lerp(joinedSmallRadius, r * 0.9), epsilon: 0.01),
    );
    expect(
      _radius(tester, 'Country').topLeft.x,
      moreOrLessEquals(lerp(joinedSmallRadius, r * 0.9), epsilon: 0.01),
    );
    // Corners not touching the card keep their place.
    expect(_radius(tester, 'Name').topLeft.x, joinedBigRadius);
    expect(_radius(tester, 'Country').bottomLeft.x, joinedSmallRadius);

    // Past 72: it snaps free. The card stays on the finger; the neighbours
    // spring home (not jump) and the corners spring fully round.
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(left(tester, 'Number'), moreOrLessEquals(-80, epsilon: 0.01));
    final name0 = left(tester, 'Name');
    await tester.pump(const Duration(milliseconds: 16));
    final name1 = left(tester, 'Name');
    expect(name1, greaterThan(name0));
    expect(name1, lessThan(0));
    await tester.pumpAndSettle();
    expect(left(tester, 'Name'), moreOrLessEquals(0, epsilon: 0.01));
    expect(left(tester, 'Country'), moreOrLessEquals(0, epsilon: 0.01));
    expect(left(tester, 'Notes'), moreOrLessEquals(0, epsilon: 0.01));
    _expectCorners(tester, 'Number', _big, _big);
    _expectCorners(tester, 'Name', _big, _big);
    _expectCorners(tester, 'Country', _big, _small);
    // Detached, the neighbours no longer follow.
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    expect(left(tester, 'Number'), moreOrLessEquals(-70, epsilon: 0.01));
    expect(left(tester, 'Name'), 0);

    // Back under 56: it re-attaches; neighbours spring back onto the pull
    // and then follow the finger again.
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(left(tester, 'Number'), moreOrLessEquals(-50, epsilon: 0.01));
    await tester.pump(const Duration(milliseconds: 16));
    expect(left(tester, 'Name'), inExclusiveRange(-50 * 0.24, 0));
    await tester.pumpAndSettle();
    expect(left(tester, 'Name'), moreOrLessEquals(-50 * 0.24, epsilon: 0.01));
    final r2 = 0.5 * 50 / joinedDetachThreshold;
    expect(
      _radius(tester, 'Number').topLeft.x,
      moreOrLessEquals(lerp(joinedSmallRadius, r2), epsilon: 0.01),
    );
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    expect(left(tester, 'Name'), moreOrLessEquals(-40 * 0.24, epsilon: 0.01));

    // Let go short: everything springs home.
    await gesture.up();
    await tester.pumpAndSettle();
    for (final l in ['Name', 'Number', 'Country', 'Notes']) {
      expect(left(tester, l), moreOrLessEquals(0, epsilon: 0.01));
    }
    _expectCorners(tester, 'Name', _big, _small);
    _expectCorners(tester, 'Number', _small, _small);
    _expectCorners(tester, 'Country', _small, _small);
    _expectCorners(tester, 'Notes', _small, _big);
  });

  testWidgets('closing: the shape springs back while the card slides home', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number', 'Country']);
    final column = tester.getRect(find.byType(JoinedCardColumn));
    await tester.dragFrom(
      tester.getTopRight(_surfaceOf('Number')) + const Offset(-6, 6),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    _expectCorners(tester, 'Number', _big, _big);
    final open = tester.getRect(_surfaceOf('Number'));
    expect(open.left, lessThan(column.left - 50));

    await tester.tapAt(open.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    // Corners are already well on their way while the card still moves.
    final left = tester.getRect(_surfaceOf('Number')).left;
    expect(left, lessThan(column.left - 10));
    expect(_radius(tester, 'Number').topLeft.x, lessThan(joinedBigRadius - 4));
    expect(_radius(tester, 'Name').bottomLeft.x, lessThan(joinedBigRadius - 4));
    await tester.pumpAndSettle();
    expect(tester.getRect(_surfaceOf('Number')).left, column.left);
    _expectCorners(tester, 'Number', _small, _small);
    _expectCorners(tester, 'Name', _big, _small);
    _expectCorners(tester, 'Country', _small, _big);
  });

  testWidgets('offset follows the finger 1:1 while dragging', (tester) async {
    await _pump(tester, ['Name', 'Number', 'Country']);
    final gesture = await grab(tester, 'Number');
    await gesture.moveBy(const Offset(-24, 0));
    await tester.pump();
    final x0 = tester.getRect(_surfaceOf('Number')).left;
    for (var i = 1; i <= 6; i++) {
      await gesture.moveBy(const Offset(-7, 0));
      await tester.pump();
      expect(
        tester.getRect(_surfaceOf('Number')).left,
        moreOrLessEquals(x0 - 7 * i, epsilon: 0.01),
      );
    }
    for (var i = 5; i >= 0; i--) {
      await gesture.moveBy(const Offset(7, 0));
      await tester.pump();
      expect(
        tester.getRect(_surfaceOf('Number')).left,
        moreOrLessEquals(x0 - 7 * i, epsilon: 0.01),
      );
    }
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('release: short and slow closes, far opens, a fast fling opens', (
    tester,
  ) async {
    await _pump(tester, ['Name', 'Number', 'Country']);
    final column = tester.getRect(find.byType(JoinedCardColumn));
    Offset from() =>
        tester.getTopRight(_surfaceOf('Number')) + const Offset(-6, 6);
    double offset() => tester.getRect(_surfaceOf('Number')).left - column.left;

    // Slow (45 px/s) and short of 56 px: back to rest.
    await tester.timedDragFrom(
      from(),
      const Offset(-45, 0),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(offset(), 0);
    _expectCorners(tester, 'Number', _small, _small);

    // Slow but past 56 px: opens on the action.
    await tester.timedDragFrom(
      from(),
      const Offset(-100, 0),
      const Duration(seconds: 2),
    );
    await tester.pumpAndSettle();
    expect(offset(), moreOrLessEquals(-joinedActionExtent, epsilon: 0.01));
    _expectCorners(tester, 'Number', _big, _big);
    await tester.tapAt(tester.getCenter(_surfaceOf('Number')));
    await tester.pumpAndSettle();
    expect(offset(), 0);

    // Short of 56 px but fast: the fling decides, and opens it.
    await tester.flingFrom(from(), const Offset(-60, 0), 1500);
    await tester.pumpAndSettle();
    expect(offset(), moreOrLessEquals(-joinedActionExtent, epsilon: 0.01));
    _expectCorners(tester, 'Number', _big, _big);
    _expectCorners(tester, 'Name', _big, _big);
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

  group('standalone column', () {
    late int builds;
    late TextEditingController text;

    Future<void> pumpColumn(WidgetTester tester) async {
      builds = 0;
      text = TextEditingController(text: 'alpha beta gamma');
      addTearDown(text.dispose);
      Widget card(String k, {bool field = false}) => Padding(
        padding: const EdgeInsets.all(16),
        child: field
            ? Builder(
                builder: (context) {
                  builds++;
                  return TextField(key: const ValueKey('field'), controller: text);
                },
              )
            : Text(k),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                JoinedCardColumn(
                  items: [
                    for (final k in ['a', 'b', 'c'])
                      JoinedCardItem(
                        key: ValueKey(k),
                        end: [
                          JoinedAction(
                            icon: Icons.delete,
                            label: 'Delete',
                            onTap: () {},
                          ),
                        ],
                        child: card(k, field: k == 'b'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('dragging never rebuilds the card content', (tester) async {
      await pumpColumn(tester);
      final before = builds;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('field'))),
      );
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(-6, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(builds, before);
    });

    testWidgets('a tap still focuses the field; a long press selects', (
      tester,
    ) async {
      await pumpColumn(tester);
      final field = find.byKey(const ValueKey('field'));
      await tester.tap(field);
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);

      await tester.longPressAt(tester.getTopLeft(field) + const Offset(24, 24));
      await tester.pumpAndSettle();
      expect(text.selection.isCollapsed, isFalse);
    });
  });
}
