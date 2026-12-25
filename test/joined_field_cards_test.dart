import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/entry_editor_screen.dart';
import 'package:vauleto/widgets/joined_cards.dart';

VaultEntry _doc(List<String> labels) => VaultEntry(
  id: 'd1',
  rootKey: 'Passport',
  payload: MapNode({for (final l in labels) l: ChildScalarNode('$l value')}),
  createdAt: 1,
  updatedAt: 2,
);

Future<void> _pump(
  WidgetTester tester,
  List<String> labels, {
  bool reduced = false,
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
        home: EntryEditorScreen(existingEntry: _doc(labels)),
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
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      _expectCorners(tester, 'Number', _big, _big);
      _expectCorners(tester, 'Name', _big, _big);
      _expectCorners(tester, 'Country', _big, _big);

      // Not far enough to stay open: it springs back and the group rejoins.
      await gesture.up();
      await tester.pumpAndSettle();
      _expectCorners(tester, 'Number', _small, _small);
      _expectCorners(tester, 'Name', _big, _small);
      _expectCorners(tester, 'Country', _small, _big);
    },
  );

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
