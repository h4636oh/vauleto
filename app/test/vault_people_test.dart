import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vauleto/database/vault_database.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/security/crypto_service.dart';
import 'package:vauleto/services/person_prefs.dart';
import 'package:vauleto/widgets/person_picker.dart';

VaultEntry doc(
  String id, {
  String? person,
  List<String> tags = const [],
  List<VaultAttachment> attachments = const [],
  int updatedAt = 2,
}) =>
    VaultEntry(
      id: id,
      rootKey: 'Doc $id',
      payload: ScalarNode('value $id'),
      person: person,
      tags: tags,
      attachments: attachments,
      createdAt: 1,
      updatedAt: updatedAt,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('model', () {
    test('person survives toJson/fromJson; old data without it is unassigned', () {
      final e = doc('a', person: 'Mom');
      final back = VaultEntry.fromJson(jsonDecode(jsonEncode(e.toJson())));
      expect(back.person, 'Mom');

      final legacy = doc('b').toJson()..remove('person');
      expect(legacy.containsKey('person'), isFalse);
      expect(VaultEntry.fromJson(legacy).person, isNull);

      // Blank / odd values are normalized away.
      expect(VaultEntry.fromJson({...legacy, 'person': '   '}).person, isNull);
      expect(VaultEntry.fromJson({...legacy, 'person': 42}).person, isNull);
      expect(VaultEntry.fromJson({...legacy, 'person': '  Anna   Lee '}).person, 'Anna Lee');
    });

    test('copyWith sets, keeps and clears person', () {
      final e = doc('a', person: 'Dad');
      expect(e.copyWith(rootKey: 'x').person, 'Dad');
      expect(e.copyWith(person: ' Mom ').person, 'Mom');
      expect(e.copyWith(clearPerson: true).person, isNull);
      expect(e.belongsTo('dad'), isTrue);
      expect(e.belongsTo('Mom'), isFalse);
    });

    test('initials', () {
      expect(personInitials('anna maria lee'), 'AL');
      expect(personInitials('bob'), 'B');
      expect(personInitials(''), '?');
    });
  });

  group('state filtering', () {
    final entries = [
      doc('1', person: 'Mom', tags: const ['id']),
      doc('2', person: 'mom'),
      doc('3', person: 'Aarav', tags: const ['id']),
      doc('4'),
    ];

    test('knownPeople: distinct ignoring case, sorted', () {
      expect(VaultState(entries: entries).knownPeople, ['Aarav', 'Mom']);
      expect(VaultState(entries: [doc('x')]).knownPeople, isEmpty);
      expect(VaultState(entries: [doc('x')]).hasPeople, isFalse);
    });

    test('filters by person, unassigned, combined with tag', () {
      List<String> ids(VaultState s) => s.filteredEntries.map((e) => e.id).toList()..sort();
      final s = VaultState(entries: entries);
      expect(ids(s), ['1', '2', '3', '4']);
      expect(ids(s.copyWith(selectedPerson: 'MOM')), ['1', '2']);
      expect(ids(s.copyWith(selectedPerson: VaultState.unassignedPerson)), ['4']);
      expect(ids(s.copyWith(selectedPerson: 'Mom', selectedTag: 'id')), ['1']);
      // A stale choice is ignored rather than hiding everything.
      expect(ids(s.copyWith(selectedPerson: 'Gone')), ['1', '2', '3', '4']);
      // With nobody assigned the filter does nothing.
      final solo = VaultState(entries: [doc('9')], selectedPerson: VaultState.unassignedPerson);
      expect(solo.effectivePerson, isNull);
    });

    test('search matches person names', () {
      final s = VaultState(entries: entries, searchQuery: 'aar');
      expect(s.filteredEntries.map((e) => e.id), ['3']);
    });
  });

  group('database and provider', () {
    late Directory dir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.h4636oh.vauleto/native'),
        (call) async => null,
      );
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      CryptoService.debugSetKey(List<int>.generate(32, (i) => i));
      dir = await Directory.systemTemp.createTemp('vauleto_people_test');
      await VaultDatabase.debugUseDirectory(dir.path);
    });

    tearDown(() async {
      VaultDatabase.debugAfterUpdateRecord = null;
      await VaultDatabase.debugClose();
      await dir.delete(recursive: true);
    });

    test('person is stored encrypted and read back', () async {
      await VaultDatabase.insertEntry(doc('a', person: 'Grandma Rose'));
      await VaultDatabase.insertEntry(doc('b'));
      final all = {for (final e in await VaultDatabase.getAllEntries()) e.id: e};
      expect(all['a']!.person, 'Grandma Rose');
      expect(all['b']!.person, isNull);

      final raw = await (await VaultDatabase.instance).query('vault_records');
      expect(raw.toString(), isNot(contains('Grandma')));
    });

    test('updateRecords is all-or-nothing and leaves attachments alone', () async {
      final a1 = VaultAttachment(id: '1', dataBase64: 'data:image/jpeg;base64,AAA', createdAt: 1);
      await VaultDatabase.insertEntry(doc('a', person: 'Mom', attachments: [a1]));
      await VaultDatabase.insertEntry(doc('b', person: 'Mom'));

      // Entries as loaded in phase 1: attachments not read.
      final light = await VaultDatabase.getAllEntries(withAttachments: false);
      final renamed = [for (final e in light) e.copyWith(person: 'Mother')];

      VaultDatabase.debugAfterUpdateRecord = (id) {
        if (id == renamed.last.id) throw StateError('boom');
      };
      await expectLater(VaultDatabase.updateRecords(renamed), throwsStateError);
      expect((await VaultDatabase.getAllEntries()).map((e) => e.person).toSet(), {'Mom'});

      VaultDatabase.debugAfterUpdateRecord = null;
      expect(await VaultDatabase.updateRecords(renamed), 2);
      final all = {for (final e in await VaultDatabase.getAllEntries()) e.id: e};
      expect(all.values.map((e) => e.person).toSet(), {'Mother'});
      expect(all['a']!.resolvedAttachments.single.id, '1');
    });

    test('notifier rename, merge, remove and selection', () async {
      await VaultDatabase.insertEntry(doc('a', person: 'Mom', updatedAt: 5));
      await VaultDatabase.insertEntry(doc('b', person: 'mom', updatedAt: 4));
      await VaultDatabase.insertEntry(doc('c', person: 'Dad', updatedAt: 3));
      await VaultDatabase.insertEntry(doc('d', updatedAt: 2));

      final notifier = VaultNotifier();
      await notifier.loadVault();
      await notifier.attachmentsReady;
      await notifier.setSelectedPerson('Mom');
      expect(await PersonPrefs.getSelectedPerson(), 'Mom');

      expect(await notifier.renamePerson('MOM', 'Mother'), 2);
      expect(notifier.state.knownPeople, ['Dad', 'Mother']);
      expect(notifier.state.selectedPerson, 'Mother');
      expect(await PersonPrefs.getSelectedPerson(), 'Mother');
      // updatedAt unchanged, so the order does not jump.
      expect(notifier.state.entries.map((e) => e.updatedAt), [5, 4, 3, 2]);

      // Merge into an existing person.
      expect(await notifier.renamePerson('Dad', 'mother'), 1);
      expect(notifier.state.knownPeople, ['Mother']);

      await notifier.removePerson('Mother');
      expect(notifier.state.hasPeople, isFalse);
      expect(notifier.state.selectedPerson, isNull);
      expect(await PersonPrefs.getSelectedPerson(), isNull);

      final stored = await VaultDatabase.getAllEntries();
      expect(stored.length, 4);
      expect(stored.every((e) => e.person == null), isTrue);
      notifier.dispose();
    });
  });

  testWidgets('PersonPicker selects, adds and snaps to known spelling', (tester) async {
    String? value = 'Mom';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => PersonPicker(
            value: value,
            known: const ['Aarav', 'Mom'],
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    ));

    await tester.tap(find.widgetWithText(ChoiceChip, 'Me'));
    await tester.pump();
    expect(value, isNull);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Aarav'));
    await tester.pump();
    expect(value, 'Aarav');

    await tester.tap(find.widgetWithText(ActionChip, 'Add person…'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '  mom ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(value, 'Mom');

    await tester.tap(find.widgetWithText(ActionChip, 'Add person…'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Grandpa');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(value, 'Grandpa');
    expect(find.text('Grandpa'), findsOneWidget);
  });
}
