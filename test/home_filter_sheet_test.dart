import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/widgets/filter_sheet.dart';

VaultEntry _doc(String id, {String? person, List<String> tags = const [], bool fav = false}) =>
    VaultEntry(
      id: id,
      rootKey: 'Doc $id',
      payload: ScalarNode('value $id'),
      person: person,
      tags: tags,
      isFavorite: fav,
      createdAt: 1,
      updatedAt: 2,
    );

class _TestNotifier extends VaultNotifier {
  void seed(List<VaultEntry> entries) {
    state = state.copyWith(entries: entries, isLoading: false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('filter sheet applies filters live and resets them', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final notifier = _TestNotifier();
    final expiring = ValueNotifier(false);
    final managed = <String>[];

    await tester.pumpWidget(ProviderScope(
      overrides: [vaultProvider.overrideWith((ref) => notifier)],
      child: MaterialApp(
        home: Scaffold(
          body: FilterSheet(expiringOnly: expiring, onManagePerson: managed.add),
        ),
      ),
    ));
    await tester.pumpAndSettle(); // let saved prefs load first
    notifier.seed([
      _doc('a', person: 'Aarav', tags: ['work']),
      _doc('b', fav: true),
    ]);
    await tester.pumpAndSettle();

    for (final s in ['Sort', 'Show', 'Tags', 'People', 'Everyone', 'Aarav', 'Me']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(find.text('Reset'), findsNothing);

    await tester.tap(find.text('Name A–Z'));
    await tester.pumpAndSettle();
    expect(notifier.state.sortMode, VaultSortMode.alphabetical);
    expect(find.text('Reset'), findsNothing, reason: 'sort is not a filter');

    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(notifier.state.favoritesOnly, isTrue);
    expect(find.text('Reset'), findsOneWidget);

    await tester.tap(find.text('Aarav'));
    await tester.pumpAndSettle();
    expect(notifier.state.effectivePerson, 'Aarav');

    await tester.longPress(find.text('Aarav'));
    expect(managed, ['Aarav']);

    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(notifier.state.favoritesOnly, isFalse);
    expect(notifier.state.effectivePerson, isNull);
    expect(notifier.state.sortMode, VaultSortMode.alphabetical);
    expect(find.text('Reset'), findsNothing);
  });
}
