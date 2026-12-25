import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vauleto/database/vault_database.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/security/crypto_service.dart';

final keyA = List<int>.generate(32, (i) => i);
final keyB = List<int>.generate(32, (i) => 255 - i);

VaultAttachment att(String id, String data) => VaultAttachment(
      id: id,
      dataBase64: 'data:image/jpeg;base64,$data',
      createdAt: 1000,
    );

VaultEntry entry(String id, List<VaultAttachment> attachments, {String value = 'v', int updatedAt = 2}) =>
    VaultEntry(
      id: id,
      rootKey: 'Doc $id',
      payload: ScalarNode(value),
      attachments: attachments,
      createdAt: 1,
      updatedAt: updatedAt,
    );

Future<Map<String, int>> rowCounts() async {
  final db = await VaultDatabase.instance;
  final r = await db.rawQuery('SELECT count(*) AS n FROM vault_records');
  final a = await db.rawQuery('SELECT count(*) AS n FROM vault_attachments');
  return {'records': r.first['n'] as int, 'attachments': a.first['n'] as int};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // loadVault syncs reminders over the native channel; answer it.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.h4636oh.vauleto/native'),
      (call) async => null,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CryptoService.debugSetKey(keyA);
    dir = await Directory.systemTemp.createTemp('vauleto_import_test');
    await VaultDatabase.debugUseDirectory(dir.path);
  });

  tearDown(() async {
    VaultDatabase.debugAfterUpsert = null;
    await VaultDatabase.debugClose();
    await dir.delete(recursive: true);
  });

  group('upsertEntries', () {
    test('replaces by id including attachments, counts new vs replaced', () async {
      await VaultDatabase.insertEntry(entry('a', [att('1', 'OLD1'), att('2', 'OLD2')], value: 'old'));
      await VaultDatabase.insertEntry(entry('keep', [att('k', 'K')]));

      final progress = <int>[];
      final result = await VaultDatabase.upsertEntries(
        [
          entry('a', [att('2', 'NEW2'), att('3', 'NEW3')], value: 'new'),
          entry('b', const []),
        ],
        onProgress: (done, total) {
          expect(total, 2);
          progress.add(done);
        },
      );
      expect(result.added, 1);
      expect(result.replaced, 1);
      expect(result.total, 2);
      expect(progress, [1, 2]);

      final all = {for (final e in await VaultDatabase.getAllEntries()) e.id: e};
      expect(all.keys.toSet(), {'a', 'b', 'keep'});
      final a = all['a']!;
      expect((a.payload as ScalarNode).value, 'new');
      expect(a.resolvedAttachments.map((x) => x.id), ['2', '3']);
      // Same attachment id, new data: replaced, not kept from before.
      expect(a.resolvedAttachments.first.dataBase64, endsWith('NEW2'));
      expect(all['keep']!.resolvedAttachments.map((x) => x.id), ['k']);
      expect(all['b']!.resolvedAttachments, isEmpty);
    });

    test('all-or-nothing when a write fails mid-way', () async {
      await VaultDatabase.insertEntry(entry('a', [att('1', 'OLD')], value: 'old'));
      final before = await rowCounts();

      VaultDatabase.debugAfterUpsert = (i) {
        if (i == 1) throw StateError('disk full');
      };
      await expectLater(
        VaultDatabase.upsertEntries([
          entry('a', [att('9', 'NEW')], value: 'new'),
          entry('b', [att('1', 'B')]),
          entry('c', const []),
        ]),
        throwsStateError,
      );

      expect(await rowCounts(), before);
      final all = await VaultDatabase.getAllEntries();
      expect(all.map((e) => e.id), ['a']);
      expect((all.single.payload as ScalarNode).value, 'old');
      expect(all.single.resolvedAttachments.single.dataBase64, endsWith('OLD'));
    });

    test('duplicate ids in one import: last wins', () async {
      final r = await VaultDatabase.upsertEntries([
        entry('a', const [], value: 'first'),
        entry('a', const [], value: 'second'),
      ]);
      expect(r.total, 1);
      final all = await VaultDatabase.getAllEntries();
      expect((all.single.payload as ScalarNode).value, 'second');
    });
  });

  group('backup parsing', () {
    test('a bad item fails the whole list with its position', () {
      final good = entry('a', [att('1', 'X')]).toJson();
      expect(VaultEntry.listFromBackupJson([good]).single.id, 'a');
      expect(
        () => VaultEntry.listFromBackupJson([good, {'id': 'b'}]),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Document 2 of 2'))),
      );
      expect(() => VaultEntry.listFromBackupJson({'not': 'a list'}), throwsFormatException);
      expect(() => VaultEntry.listFromBackupJson([42]), throwsFormatException);
    });
  });

  group('provider', () {
    test('importEntries writes all, reloads once, caches attachments', () async {
      final notifier = VaultNotifier();
      await notifier.loadVault();
      await VaultDatabase.insertEntry(entry('a', [att('1', 'OLD')]));

      final backup = jsonEncode([
        entry('a', [att('2', 'NEW')], value: 'new').toJson(),
        entry('b', const []).toJson(),
      ]);
      final parsed = VaultEntry.listFromBackupJson(jsonDecode(backup));
      final calls = <String>[];
      final n = await notifier.importEntries(parsed, onProgress: (d, t) => calls.add('$d/$t'));
      expect(n, 2);
      expect(calls, ['1/2', '2/2']);

      await notifier.attachmentsReady;
      final byId = {for (final e in notifier.state.entries) e.id: e};
      expect(byId.keys.toSet(), {'a', 'b'});
      expect(byId['a']!.attachmentsLoaded, isTrue);
      expect(byId['a']!.resolvedAttachments.single.dataBase64, endsWith('NEW'));
      notifier.dispose();
    });

    test('failed import leaves vault and state unchanged', () async {
      await VaultDatabase.insertEntry(entry('a', const [], value: 'old'));
      final notifier = VaultNotifier();
      await notifier.loadVault();

      VaultDatabase.debugAfterUpsert = (i) => throw StateError('boom');
      await expectLater(notifier.importEntries([entry('b', const [])]), throwsStateError);
      expect((await VaultDatabase.getAllEntries()).map((e) => e.id), ['a']);
      expect(notifier.state.entries.map((e) => e.id), ['a']);
      notifier.dispose();
    });

    test('unreadable rows are reported, kept, and deletable on request', () async {
      await VaultDatabase.insertEntry(entry('good', [att('1', 'G')]));
      CryptoService.debugSetKey(keyB); // written with another key
      await VaultDatabase.insertEntry(entry('bad', [att('1', 'B')]));
      CryptoService.debugSetKey(keyA);

      final read = await VaultDatabase.readAllEntries();
      expect(read.entries.map((e) => e.id), ['good']);
      expect(read.unreadableIds, ['bad']);

      final notifier = VaultNotifier();
      await notifier.loadVault();
      await notifier.attachmentsReady;
      expect(notifier.state.unreadableIds, ['bad']);
      expect(notifier.state.entries.map((e) => e.id), ['good']);

      // Loading again never deletes anything by itself.
      await notifier.loadVault();
      expect((await rowCounts())['records'], 2);

      await notifier.deleteUnreadable();
      expect(notifier.state.unreadableIds, isEmpty);
      expect(await rowCounts(), {'records': 1, 'attachments': 1});
      expect((await VaultDatabase.readAllEntries()).unreadableIds, isEmpty);
      expect(notifier.state.entries.map((e) => e.id), ['good']);

      notifier.dispose();
    });

    test('rows that decrypt but do not parse are reported too', () async {
      final db = await VaultDatabase.instance;
      await db.insert('vault_records', {
        'id': 'junk',
        'root_key': 'Junk',
        'encrypted_payload': await CryptoService.encryptString(jsonEncode({'payload': 'nope'})),
        'created_at': 1,
        'updated_at': 1,
      });
      final read = await VaultDatabase.readAllEntries(withAttachments: false);
      expect(read.entries, isEmpty);
      expect(read.unreadableIds, ['junk']);
    });

    test('unreadableIds reset on lock', () async {
      CryptoService.debugSetKey(keyB);
      await VaultDatabase.insertEntry(entry('bad', const []));
      CryptoService.debugSetKey(keyA);
      final notifier = VaultNotifier();
      await notifier.loadVault();
      expect(notifier.state.unreadableIds, ['bad']);
      await notifier.lockVault();
      expect(notifier.state.unreadableIds, isEmpty);
      expect((await rowCounts())['records'], 1);
      notifier.dispose();
    });
  });
}
