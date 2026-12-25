import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vauleto/database/vault_database.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/security/crypto_service.dart';

VaultAttachment att(String id, String data, {String? name}) => VaultAttachment(
      id: id,
      dataBase64: 'data:image/jpeg;base64,$data',
      name: name,
      createdAt: 1000,
    );

VaultEntry entry(String id, List<VaultAttachment> attachments, {String value = 'secret'}) =>
    VaultEntry(
      id: id,
      rootKey: 'Doc $id',
      payload: ScalarNode(value),
      attachments: attachments,
      tags: const ['t'],
      createdAt: 1,
      updatedAt: 2,
    );

List<String> ids(VaultEntry e) => e.resolvedAttachments.map((a) => a.id).toList();

void main() {
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    CryptoService.debugSetKey(List<int>.generate(32, (i) => i));
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vauleto_db_test');
    await VaultDatabase.debugUseDirectory(dir.path);
  });

  tearDown(() async {
    await VaultDatabase.debugClose();
    await dir.delete(recursive: true);
  });

  test('insert and read back with attachments', () async {
    await VaultDatabase.insertEntry(entry('a', [
      att('1', 'AAA', name: 'front.jpg'),
      att('2', 'BBB'),
    ]));
    await VaultDatabase.insertEntry(entry('b', const []));

    final all = await VaultDatabase.getAllEntries();
    final a = all.firstWhere((e) => e.id == 'a');
    expect(a.attachmentsLoaded, isTrue);
    expect(ids(a), ['1', '2']);
    expect(a.resolvedAttachments.first.name, 'front.jpg');
    expect(a.resolvedAttachments.last.dataBase64, endsWith('BBB'));
    expect(a.tags, ['t']);
    expect((a.payload as ScalarNode).value, 'secret');
    expect(all.firstWhere((e) => e.id == 'b').resolvedAttachments, isEmpty);

    // Phase 1: records only.
    final light = await VaultDatabase.getAllEntries(withAttachments: false);
    expect(light.every((e) => !e.attachmentsLoaded && e.attachments.isEmpty), isTrue);

    final map = await VaultDatabase.getAllAttachments();
    expect(map.keys, ['a']);
    expect(map['a']!.map((x) => x.id), ['1', '2']);

    // Names are not stored in the clear.
    final db = await VaultDatabase.instance;
    final raw = await db.query('vault_attachments');
    expect(raw.toString(), isNot(contains('front.jpg')));
  });

  test('cells larger than 2 MB are read in slices', () async {
    final big = 'x' * (3 * 1024 * 1024);
    await VaultDatabase.insertEntry(
      entry('big', [att('p', big), att('q', 'small')], value: 'y' * (2 * 1024 * 1024 + 7)),
    );
    final db = await VaultDatabase.instance;
    final len = await db.rawQuery(
      "SELECT length(encrypted_data) AS l FROM vault_attachments WHERE id = 'p'",
    );
    expect(len.first['l'] as int, greaterThan(2 * 1024 * 1024));

    final e = (await VaultDatabase.getAllEntries()).single;
    expect((e.payload as ScalarNode).value.length, 2 * 1024 * 1024 + 7);
    expect(e.resolvedAttachments.first.dataBase64, 'data:image/jpeg;base64,$big');
    expect(ids(e), ['p', 'q']);
    expect((await VaultDatabase.getAttachments('big')).first.dataBase64.length,
        big.length + 'data:image/jpeg;base64,'.length);
  });

  test('update keeps unchanged attachments, reorders, removes deleted', () async {
    await VaultDatabase.insertEntry(entry('a', [att('1', 'ONE'), att('2', 'TWO'), att('3', 'THREE')]));
    final db = await VaultDatabase.instance;
    final before = await db.query('vault_attachments',
        where: "id = '3'", columns: ['encrypted_data']);

    // Same id => treated as unchanged (not re-encrypted, data kept).
    await VaultDatabase.updateEntry(entry('a', [att('3', 'IGNORED'), att('1', 'ONE'), att('4', 'FOUR')]));

    final e = (await VaultDatabase.getAllEntries()).single;
    expect(ids(e), ['3', '1', '4']);
    expect(e.resolvedAttachments.first.dataBase64, endsWith('THREE'));
    final after = await db.query('vault_attachments',
        where: "id = '3'", columns: ['encrypted_data']);
    expect(after.single['encrypted_data'], before.single['encrypted_data']);
    expect(await db.query('vault_attachments', where: "id = '2'"), isEmpty);
  });

  test('update with attachmentsLoaded=false leaves attachments alone', () async {
    await VaultDatabase.insertEntry(entry('a', [att('1', 'ONE'), att('2', 'TWO')]));
    final light = (await VaultDatabase.getAllEntries(withAttachments: false)).single;
    final fav = light.copyWith(isFavorite: true);
    expect(fav.attachmentsLoaded, isFalse);
    await VaultDatabase.updateEntry(fav);

    final e = (await VaultDatabase.getAllEntries()).single;
    expect(e.isFavorite, isTrue);
    expect(ids(e), ['1', '2']);

    // An explicit empty list, however, is a real removal.
    await VaultDatabase.updateEntry(fav.copyWith(attachments: const []));
    expect((await VaultDatabase.getAllEntries()).single.resolvedAttachments, isEmpty);
  });

  test('delete removes the attachments too', () async {
    await VaultDatabase.insertEntry(entry('a', [att('1', 'ONE')]));
    await VaultDatabase.deleteEntry('a');
    final db = await VaultDatabase.instance;
    expect(await db.query('vault_records'), isEmpty);
    expect(await db.query('vault_attachments'), isEmpty);
  });

  test('v1 database is renamed and migrated (attachments moved out)', () async {
    await VaultDatabase.debugClose();
    final oldPath = p.join(dir.path, VaultDatabase.legacyFileName);
    final v1 = await databaseFactoryFfi.openDatabase(oldPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute('''
            CREATE TABLE vault_records (
              id TEXT PRIMARY KEY, root_key TEXT NOT NULL,
              encrypted_payload TEXT NOT NULL, pinned_target TEXT,
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'''),
        ));
    Future<void> put(String id, Map<String, dynamic> pkg) async => v1.insert('vault_records', {
          'id': id,
          'root_key': 'Doc $id',
          'encrypted_payload': await CryptoService.encryptString(jsonEncode(pkg)),
          'created_at': 5,
          'updated_at': 6,
        });
    final payload = const ScalarNode('v').toJson();
    final bigData = 'data:image/png;base64,${'z' * (2 * 1024 * 1024)}';
    await put('multi', {
      'payload': payload,
      'attachments': [att('1', 'ONE', name: 'n').toJson(), {'id': '2', 'dataBase64': bigData, 'createdAt': 3}],
      'attachedImageBase64': 'data:image/jpeg;base64,ONE',
      'isFavorite': true,
    });
    await put('legacy', {'payload': payload, 'attachedImageBase64': 'data:image/jpeg;base64,OLD'});
    await put('plain', {'payload': payload, 'tags': ['x']});
    await v1.close();

    final all = await VaultDatabase.getAllEntries();
    expect(File(oldPath).existsSync(), isFalse);
    expect(File(p.join(dir.path, VaultDatabase.fileName)).existsSync(), isTrue);

    final multi = all.firstWhere((e) => e.id == 'multi');
    expect(ids(multi), ['1', '2']);
    expect(multi.resolvedAttachments.first.name, 'n');
    expect(multi.resolvedAttachments.last.dataBase64, bigData);
    expect(multi.isFavorite, isTrue);
    final legacy = all.firstWhere((e) => e.id == 'legacy');
    expect(ids(legacy), ['legacy-legacy']);
    expect(legacy.resolvedAttachments.single.dataBase64, endsWith('OLD'));
    final plain = all.firstWhere((e) => e.id == 'plain');
    expect(plain.resolvedAttachments, isEmpty);
    expect(plain.tags, ['x']);

    final db = await VaultDatabase.instance;
    expect(await db.getVersion(), 2);
    final records = await db.rawQuery(
      "SELECT encrypted_payload FROM vault_records WHERE id = 'multi'",
    );
    final decoded = jsonDecode(await CryptoService.decryptString(
      records.single['encrypted_payload'] as String,
    )) as Map<String, dynamic>;
    expect(decoded.containsKey('attachments'), isFalse);
    expect(decoded.containsKey('attachedImageBase64'), isFalse);
    expect(decoded['isFavorite'], isTrue);
  });

  test('legacy file name is renamed with its journal, never over a new file', () async {
    await VaultDatabase.debugClose();
    final old = File(p.join(dir.path, VaultDatabase.legacyFileName))..writeAsStringSync('db');
    File('${old.path}-journal').writeAsStringSync('j');
    await VaultDatabase.migrateLegacyFileName(dir.path);
    final renamed = p.join(dir.path, VaultDatabase.fileName);
    expect(File(renamed).readAsStringSync(), 'db');
    expect(File('$renamed-journal').readAsStringSync(), 'j');
    expect(old.existsSync(), isFalse);

    old.writeAsStringSync('stale');
    await VaultDatabase.migrateLegacyFileName(dir.path);
    expect(File(renamed).readAsStringSync(), 'db');
    expect(old.existsSync(), isTrue);
  });

  test('attachmentsLoaded is transient and kept by copyWith', () {
    final e = entry('a', [att('1', 'ONE')]).copyWith(attachmentsLoaded: false);
    expect(e.copyWith(isFavorite: true).attachmentsLoaded, isFalse);
    expect(e.copyWith(attachments: const []).attachmentsLoaded, isTrue);
    expect(e.copyWith(clearAttachments: true).attachmentsLoaded, isTrue);
    expect(e.copyWith(attachedImageBase64: 'data:x').attachmentsLoaded, isTrue);
    expect(e.toJson().containsKey('attachmentsLoaded'), isFalse);
    expect(VaultEntry.fromJson(e.toJson()).attachmentsLoaded, isTrue);
  });

  group('titles are not stored in the clear', () {
    Future<Map<String, Object?>> rawRow(String id) async =>
        (await (await VaultDatabase.instance).query('vault_records', where: 'id = ?', whereArgs: [id])).single;

    Future<Map<String, dynamic>> payloadOf(String id) async => jsonDecode(
          await CryptoService.decryptString((await rawRow(id))['encrypted_payload'] as String),
        ) as Map<String, dynamic>;

    test('new writes keep root_key empty and the title in the payload', () async {
      await VaultDatabase.insertEntry(entry('a', const []).copyWith(rootKey: 'My Passport'));
      await VaultDatabase.upsertEntries([entry('b', const []).copyWith(rootKey: 'Bank PIN')]);
      await VaultDatabase.updateRecords([entry('a', const []).copyWith(rootKey: 'Renamed')]);
      await VaultDatabase.updateEntry(entry('b', const []).copyWith(rootKey: 'Bank PIN 2'));

      final raw = await (await VaultDatabase.instance).query('vault_records');
      expect(raw.map((r) => r['root_key']), everyElement(''));
      expect(raw.toString(), isNot(contains('Renamed')));
      expect(raw.toString(), isNot(contains('Bank PIN')));
      expect((await payloadOf('a'))['title'], 'Renamed');

      final all = {for (final e in await VaultDatabase.getAllEntries()) e.id: e.rootKey};
      expect(all, {'a': 'Renamed', 'b': 'Bank PIN 2'});
    });

    test('old rows with a plaintext title are migrated on the first unlocked read', () async {
      final db = await VaultDatabase.instance;
      Future<void> putOld(String id, String title, Map<String, dynamic> pkg) async => db.insert('vault_records', {
            'id': id,
            'root_key': title,
            'encrypted_payload': await CryptoService.encryptString(jsonEncode(pkg)),
            'created_at': 1,
            'updated_at': id == 'x' ? 3 : 2,
          });
      final payload = const ScalarNode('v').toJson();
      await putOld('x', 'Old Passport', {'payload': payload, 'tags': ['t'], 'isFavorite': true});
      await putOld('y', 'Bare legacy', payload);

      // "Use while locked" reads (own key bytes) see the titles but write nothing.
      final locked = await VaultDatabase.readAllEntries(keyBytes: List<int>.generate(32, (i) => i));
      expect(locked.entries.map((e) => e.rootKey), ['Old Passport', 'Bare legacy']);
      expect((await rawRow('x'))['root_key'], 'Old Passport');

      final first = await VaultDatabase.getAllEntries();
      expect(first.map((e) => e.rootKey), ['Old Passport', 'Bare legacy']);
      expect((await rawRow('x'))['root_key'], '');
      expect((await rawRow('y'))['root_key'], '');
      final px = await payloadOf('x');
      expect(px['title'], 'Old Passport');
      expect(px['tags'], ['t']);
      expect((await payloadOf('y'))['title'], 'Bare legacy');
      final raw = await db.query('vault_records');
      expect(raw.toString(), isNot(contains('Old Passport')));

      // Read again from the migrated rows: nothing lost.
      final again = await VaultDatabase.getAllEntries();
      expect(again.map((e) => e.rootKey), ['Old Passport', 'Bare legacy']);
      expect(again.first.isFavorite, isTrue);
      expect(again.first.tags, ['t']);
      expect(again.last.payload.toJson(), payload);
    });

    test('a row saved again before the first read keeps its new title', () async {
      final db = await VaultDatabase.instance;
      await db.insert('vault_records', {
        'id': 'z',
        'root_key': 'Stale',
        'encrypted_payload': await CryptoService.encryptString(
          jsonEncode({'payload': const ScalarNode('v').toJson()}),
        ),
        'created_at': 1,
        'updated_at': 1,
      });
      await VaultDatabase.updateRecords([entry('z', const []).copyWith(rootKey: 'Fresh')]);
      await VaultDatabase.getAllEntries();
      expect((await payloadOf('z'))['title'], 'Fresh');
    });
  });
}
