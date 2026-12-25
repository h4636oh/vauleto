import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/vault_home_screen.dart';
import 'package:vauleto/widgets/joined_cards.dart';

VaultEntry _doc(String name) => VaultEntry(
  id: name,
  rootKey: name,
  payload: ScalarNode('ID 0042'),
  createdAt: 1,
  updatedAt: 2,
);

/// An unlocked vault held in memory: delete / undo without the database.
class _TestNotifier extends VaultNotifier {
  void seed(List<VaultEntry> entries) {
    state = state.copyWith(
      entries: entries,
      isLoading: false,
      isAppUnlocked: true,
    );
  }

  @override
  Future<VaultEntry?> deleteEntry(String id) async {
    final gone = state.entries.where((e) => e.id == id).firstOrNull;
    state = state.copyWith(
      entries: [...state.entries.where((e) => e.id != id)],
    );
    return gone;
  }

  @override
  Future<void> undoDelete(VaultEntry entry) async {
    state = state.copyWith(entries: [...state.entries, entry]);
  }
}

const _native = MethodChannel('com.h4636oh.vauleto/native');

Future<_TestNotifier> _pump(WidgetTester tester, List<String> names) async {
  SharedPreferences.setMockInitialValues({});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_native, (_) async => null);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, null),
  );
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);

  // Unlocked from the start: the lock screen's pulse never settles.
  final notifier = _TestNotifier()..seed([for (final n in names) _doc(n)]);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultProvider.overrideWith((ref) => notifier)],
      child: const MaterialApp(home: VaultHomeScreen()),
    ),
  );
  await tester.pump(const Duration(seconds: 1)); // saved sort prefs load
  notifier.seed([for (final n in names) _doc(n)]);
  await tester.pumpAndSettle();
  return notifier;
}

Finder _surfaceOf(String name) => find.ancestor(
  of: find.text(name).first,
  matching: find.byType(JoinedSurface),
);

void _expectCorners(
  WidgetTester tester,
  String name,
  double top,
  double bottom,
) {
  final r = tester.widget<JoinedSurface>(_surfaceOf(name)).radius;
  for (final (got, want) in [
    (r.topLeft.x, top),
    (r.topRight.x, top),
    (r.bottomLeft.x, bottom),
    (r.bottomRight.x, bottom),
  ]) {
    expect(got, moreOrLessEquals(want, epsilon: 0.01), reason: name);
  }
}

const _big = joinedBigRadius;
const _small = joinedSmallRadius;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('documents form one joined group: outer corners big, inner '
      'small, 2 px apart', (tester) async {
    await _pump(tester, ['Aadhaar', 'Bank card', 'Car papers']);

    expect(find.byType(JoinedCardColumn), findsOneWidget);
    _expectCorners(tester, 'Aadhaar', _big, _small);
    _expectCorners(tester, 'Bank card', _small, _small);
    _expectCorners(tester, 'Car papers', _small, _big);

    final a = tester.getRect(_surfaceOf('Aadhaar'));
    final b = tester.getRect(_surfaceOf('Bank card'));
    expect(b.top - a.bottom, moreOrLessEquals(joinedGap, epsilon: 0.01));
  });

  testWidgets('a lone document is fully round', (tester) async {
    await _pump(tester, ['Passport']);
    _expectCorners(tester, 'Passport', _big, _big);
  });

  testWidgets('swiping a card detaches it; Delete removes it with Undo', (
    tester,
  ) async {
    final notifier = await _pump(tester, [
      'Aadhaar',
      'Bank card',
      'Car papers',
    ]);

    // Swipe the middle card left: Edit / Delete show, and it and its
    // neighbours' touching corners round off.
    await tester.drag(_surfaceOf('Bank card'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    _expectCorners(tester, 'Bank card', _big, _big);
    _expectCorners(tester, 'Aadhaar', _big, _big);
    _expectCorners(tester, 'Car papers', _big, _big);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(notifier.state.entries.map((e) => e.id), ['Aadhaar', 'Car papers']);
    expect(find.text('Bank card'), findsNothing);
    expect(find.text('Deleted “Bank card”'), findsOneWidget);
    _expectCorners(tester, 'Aadhaar', _big, _small);
    _expectCorners(tester, 'Car papers', _small, _big);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notifier.state.entries.map((e) => e.id), contains('Bank card'));
    expect(find.text('Bank card'), findsOneWidget);
  });

  testWidgets('swiping right reveals Copy and Share; closing rejoins', (
    tester,
  ) async {
    await _pump(tester, ['Aadhaar', 'Bank card']);

    await tester.drag(_surfaceOf('Aadhaar'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    _expectCorners(tester, 'Bank card', _big, _big);

    // A tap on the open card closes it instead of opening the document.
    await tester.tap(_surfaceOf('Aadhaar'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
    _expectCorners(tester, 'Aadhaar', _big, _small);
    _expectCorners(tester, 'Bank card', _small, _big);
  });

  testWidgets('the ⋮ button opens the document actions', (tester) async {
    await _pump(tester, ['Aadhaar']);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('search results: matching documents are their own joined group', (
    tester,
  ) async {
    final notifier = await _pump(tester, [
      'Bank card',
      'Bank loan',
      'Passport',
    ]);
    notifier.setSearchQuery('bank');
    await tester.pumpAndSettle();

    expect(find.text('Passport'), findsNothing);
    _expectCorners(tester, 'Bank card', _big, _small);
    _expectCorners(tester, 'Bank loan', _small, _big);
  });
}
