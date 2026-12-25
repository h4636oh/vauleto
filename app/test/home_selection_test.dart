import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/vault_home_screen.dart';
import 'package:vauleto/theme/expressive_shapes.dart';

VaultEntry _doc(String name) => VaultEntry(
  id: name,
  rootKey: name,
  payload: ScalarNode('ID 0042'),
  createdAt: 1,
  updatedAt: 2,
);

/// An unlocked vault held in memory.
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

  @override
  Future<void> toggleFavorite(VaultEntry entry) async {
    state = state.copyWith(
      entries: [
        for (final e in state.entries)
          e.id == entry.id ? e.copyWith(isFavorite: !e.isFavorite) : e,
      ],
    );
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

final _bar = find.byKey(const ValueKey('home-selection-bar'));

Finder _barText(String text) =>
    find.descendant(of: _bar, matching: find.text(text));

Finder _barButton(String tooltip) =>
    find.descendant(of: _bar, matching: find.byTooltip(tooltip));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Add is a large cookie-shaped button with just a plus', (tester) async {
    await _pump(tester, ['Aadhaar']);
    final fab = find.byKey(const ValueKey('home-add-fab'));
    expect(fab, findsOneWidget);
    final button = tester.widget<FloatingActionButton>(
      find.descendant(of: fab, matching: find.byType(FloatingActionButton)),
    );
    expect(button.shape, PolarBorder.cookie12);
    expect(button.tooltip, 'Add a document');
    expect(tester.getSize(fab), const Size(96, 96));
    expect(find.text('Add'), findsNothing);
    final icon = tester.widget<Icon>(
      find.descendant(of: fab, matching: find.byType(Icon)),
    );
    expect(icon.size, 36);
  });

  testWidgets('long-press selects; taps toggle; un-picking the last ends it', (
    tester,
  ) async {
    await _pump(tester, ['Aadhaar', 'Bank card', 'Car papers']);
    expect(_bar, findsNothing);

    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    expect(_barText('1 selected'), findsOneWidget);
    // No options sheet any more, and Add steps aside.
    expect(find.text('Copy'), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.text('Bank card'));
    await tester.pumpAndSettle();
    expect(_barText('2 selected'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));

    await tester.tap(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    expect(_barText('1 selected'), findsOneWidget);

    await tester.tap(find.text('Bank card'));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('swipes are off while selecting', (tester) async {
    await _pump(tester, ['Aadhaar', 'Bank card']);
    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Bank card'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('Select all, then Delete removes them all with one Undo', (
    tester,
  ) async {
    final notifier = await _pump(tester, [
      'Aadhaar',
      'Bank card',
      'Car papers',
    ]);
    await tester.longPress(find.text('Bank card'));
    await tester.pumpAndSettle();
    await tester.tap(_barButton('Select all'));
    await tester.pumpAndSettle();
    expect(_barText('3 selected'), findsOneWidget);

    await tester.tap(_barButton('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 3 documents?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(notifier.state.entries, isEmpty);
    expect(_bar, findsNothing);
    expect(find.text('Deleted 3 documents'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(notifier.state.entries.map((e) => e.id).toSet(), {
      'Aadhaar',
      'Bank card',
      'Car papers',
    });
  });

  testWidgets('Share hands every selected document to the share service', (
    tester,
  ) async {
    final shared = <List<String>>[];
    final original = VaultHomeScreen.shareDocuments;
    VaultHomeScreen.shareDocuments = (docs) async {
      shared.add([for (final d in docs) d.id]);
      return true;
    };
    addTearDown(() => VaultHomeScreen.shareDocuments = original);

    await _pump(tester, ['Aadhaar', 'Bank card', 'Car papers']);
    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Car papers'));
    await tester.pumpAndSettle();
    await tester.tap(_barButton('Share'));
    await tester.pumpAndSettle();

    expect(shared, [
      ['Aadhaar', 'Car papers'],
    ]);
    expect(_bar, findsNothing);
  });

  testWidgets('Favorite marks every selected document', (tester) async {
    final notifier = await _pump(tester, ['Aadhaar', 'Bank card']);
    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bank card'));
    await tester.pumpAndSettle();
    await tester.tap(_barButton('Add to favorites'));
    await tester.pumpAndSettle();
    expect(notifier.state.entries.every((e) => e.isFavorite), isTrue);
  });

  testWidgets('the overflow offers single-document actions for one pick', (
    tester,
  ) async {
    await _pump(tester, ['Aadhaar', 'Bank card']);
    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    await tester.tap(_barButton('More'));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Present'), findsOneWidget);
    expect(find.text('Export as PDF'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bank card'));
    await tester.pumpAndSettle();
    expect(_barButton('More'), findsNothing);
  });

  testWidgets('back and the X end selecting', (tester) async {
    await _pump(tester, ['Aadhaar', 'Bank card']);
    await tester.longPress(find.text('Aadhaar'));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(find.text('Aadhaar'), findsOneWidget); // still on home

    await tester.longPress(find.text('Bank card'));
    await tester.pumpAndSettle();
    await tester.tap(_barButton('Done selecting'));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
  });

  testWidgets('selection keeps hidden picks but counts only what is shown', (
    tester,
  ) async {
    final notifier = await _pump(tester, [
      'Bank card',
      'Bank loan',
      'Passport',
    ]);
    await tester.longPress(find.text('Passport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bank card'));
    await tester.pumpAndSettle();
    expect(_barText('2 selected'), findsOneWidget);

    // Searching hides Passport: it stays picked but isn't counted.
    notifier.setSearchQuery('bank');
    await tester.pumpAndSettle();
    expect(_barText('1 selected'), findsOneWidget);

    notifier.setSearchQuery('');
    await tester.pumpAndSettle();
    expect(_barText('2 selected'), findsOneWidget);
  });
}
