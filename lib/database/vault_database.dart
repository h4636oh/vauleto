import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/vault_entry.dart';
import '../security/crypto_service.dart';

/// What [VaultDatabase.readAllEntries] found.
class VaultReadResult {
  /// Readable entries, newest first.
  final List<VaultEntry> entries;

  /// Ids of rows that could not be decrypted or parsed (for example written
  /// with another key, or corrupted). They are never deleted automatically.
  final List<String> unreadableIds;

  const VaultReadResult(this.entries, this.unreadableIds);
}

/// Counts from [VaultDatabase.upsertEntries].
class VaultUpsertResult {
  /// Ids that did not exist before.
  final int added;

  /// Ids that existed and were replaced (attachments included).
  final int replaced;

  const VaultUpsertResult({required this.added, required this.replaced});

  int get total => added + replaced;
}

/// Encrypted on-device storage.
///
/// Schema v2:
/// * `vault_records` — one row per document; `encrypted_payload` is the
///   AES-GCM encrypted JSON of everything except attachments.
/// * `vault_attachments` — one row per attachment, keyed by
///   (record_id, id); `encrypted_data` is the encrypted JSON of the whole
///   [VaultAttachment] (data, name and timestamp), `position` its order.
///
/// Splitting attachments out lets the list appear before every photo is
/// decrypted (see [getAllEntries] with `withAttachments: false` and
/// [getAllAttachments]).
///
/// Document titles live inside `encrypted_payload` (key `title`). The
/// `root_key` column is kept for the schema but written empty; rows from
/// before that still hold the title there in the clear until
/// [readAllEntries] moves it into the payload (the first unlock after the
/// update, see [_encryptPlaintextTitles]).
class VaultDatabase {
  static const fileName = 'vauleto.db';
  static const legacyFileName = 'keyvault_encrypted.db';
  static const _version = 2;

  static Database? _db;
  static Future<Database>? _opening;
  static String? _directoryOverride;

  static Future<Database> get instance async {
    final db = _db;
    if (db != null) return db;
    final opening = _opening ??= _initDb();
    try {
      return _db = await opening;
    } finally {
      _opening = null;
    }
  }

  /// Points the database at [directory] (closing any open one), so tests
  /// can use a temporary folder with `sqflite_common_ffi`.
  @visibleForTesting
  static Future<void> debugUseDirectory(String? directory) async {
    await debugClose();
    _directoryOverride = directory;
  }

  @visibleForTesting
  static Future<void> debugClose() async {
    final db = _db;
    _db = null;
    _opening = null;
    await db?.close();
  }

  static Future<Database> _initDb() async {
    final dir = _directoryOverride ?? await getDatabasesPath();
    await migrateLegacyFileName(dir);
    final path = p.join(dir, fileName);

    // sqflite runs onCreate/onUpgrade in one transaction together with the
    // version bump, so an interrupted upgrade is rolled back and retried.
    return await openDatabase(
      path,
      version: _version,
      onCreate: (db, version) async {
        await _createRecordsTable(db);
        await _createAttachmentsTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _migrateV1ToV2(db);
      },
    );
  }

  /// Renames the pre-Vauleto database file (and its journal files) in
  /// [directory] to [fileName], unless the new file already exists.
  @visibleForTesting
  static Future<void> migrateLegacyFileName(String directory) async {
    final newPath = p.join(directory, fileName);
    final oldPath = p.join(directory, legacyFileName);
    if (await File(newPath).exists() || !await File(oldPath).exists()) return;
    // Side files first: if we stop half way, the main file is still found
    // under its old name next time and moved then.
    for (final suffix in const ['-journal', '-wal', '-shm']) {
      final side = File('$oldPath$suffix');
      if (await side.exists()) await side.rename('$newPath$suffix');
    }
    await File(oldPath).rename(newPath);
  }

  static Future<void> _createRecordsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE vault_records (
        id TEXT PRIMARY KEY,
        root_key TEXT NOT NULL,
        encrypted_payload TEXT NOT NULL,
        pinned_target TEXT, -- unused: Quick Settings tile was removed
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createAttachmentsTable(DatabaseExecutor db) async {
    // Attachment ids are only unique within a document, so the key is the
    // pair; it also serves lookups by record_id.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vault_attachments (
        id TEXT NOT NULL,
        record_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        encrypted_data TEXT NOT NULL,
        PRIMARY KEY (record_id, id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vault_attachments_record ON vault_attachments(record_id)',
    );
  }

  /// Moves attachments out of each record's payload into vault_attachments.
  static Future<void> _migrateV1ToV2(DatabaseExecutor db) async {
    await _createAttachmentsTable(db);
    final rows = await db.rawQuery('''
      SELECT id, created_at,
             length(encrypted_payload) AS payload_length,
             CASE WHEN length(encrypted_payload) <= $_sliceChars
                  THEN encrypted_payload END AS encrypted_payload
      FROM vault_records
    ''');
    for (final row in rows) {
      final id = row['id'] as String;
      final encrypted = row['encrypted_payload'] as String? ??
          await _readLargeCell(
            db,
            table: 'vault_records',
            column: 'encrypted_payload',
            where: 'id = ?',
            whereArgs: [id],
            length: row['payload_length'] as int,
          );
      // One at a time keeps memory bounded; decryption runs off the UI isolate.
      final decoded = (await CryptoService.decryptManyJson([encrypted])).first;
      if (decoded == null || !decoded.containsKey('payload')) continue;
      if (!decoded.containsKey('attachments') &&
          !decoded.containsKey('attachedImageBase64')) {
        continue;
      }

      final attachments = _attachmentsFromJson(decoded, id, row['created_at'] as int);
      final seen = <String>{};
      var position = 0;
      for (final a in attachments) {
        if (!seen.add(a.id)) continue;
        await db.insert('vault_attachments', {
          'id': a.id,
          'record_id': id,
          'position': position++,
          'encrypted_data': await _encryptAttachment(a),
        });
      }
      decoded
        ..remove('attachments')
        ..remove('attachedImageBase64');
      await db.update(
        'vault_records',
        {'encrypted_payload': await CryptoService.encryptString(jsonEncode(decoded))},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  /// Same rules as [VaultEntry.fromJson]: `attachments`, else the legacy
  /// single `attachedImageBase64`.
  static List<VaultAttachment> _attachmentsFromJson(
    Map<String, dynamic> json,
    String recordId,
    int createdAt,
  ) {
    final list = <VaultAttachment>[];
    final raw = json['attachments'];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map<String, dynamic>) continue;
        final a = VaultAttachment.fromJson(e);
        if (a.dataBase64.isNotEmpty) list.add(a);
      }
    }
    final legacy = json['attachedImageBase64'];
    if (list.isEmpty && legacy is String && legacy.isNotEmpty) {
      list.add(VaultAttachment(id: 'legacy-$recordId', dataBase64: legacy, createdAt: createdAt));
    }
    return list;
  }

  static Map<String, dynamic> _packageMap(VaultEntry entry) {
    return {
      'title': entry.rootKey,
      'payload': entry.payload.toJson(),
      if (entry.tags.isNotEmpty) 'tags': entry.tags,
      'isFavorite': entry.isFavorite,
      if (entry.expiresAt != null) 'expiresAt': entry.expiresAt,
      if (entry.remindAt != null) 'remindAt': entry.remindAt,
      if (entry.accentColor != null) 'accentColor': entry.accentColor,
      if (entry.iconName != null) 'iconName': entry.iconName,
      'isMarkdown': entry.isMarkdown,
      if (entry.cardField != null) 'cardField': entry.cardField,
      if (entry.person != null) 'person': entry.person,
    };
  }

  /// What the `root_key` column holds now: nothing (the title is in the
  /// encrypted payload).
  static const _noPlainTitle = '';

  static Future<String> _encryptAttachment(VaultAttachment a) =>
      CryptoService.encryptString(jsonEncode(a.toJson()));

  /// Brings the record's attachment rows in line with [entry]: new ids are
  /// encrypted and inserted, missing ids deleted, moved ones re-numbered.
  /// Existing rows are never re-encrypted (an attachment's data is
  /// immutable per id). Skipped when the entry's attachments were never
  /// loaded, so a partial entry cannot wipe them.
  static Future<void> _syncAttachments(Transaction txn, VaultEntry entry) async {
    if (!entry.attachmentsLoaded) return;
    final rows = await txn.query(
      'vault_attachments',
      columns: ['id', 'position'],
      where: 'record_id = ?',
      whereArgs: [entry.id],
    );
    final existing = {for (final r in rows) r['id'] as String: r['position'] as int};
    final kept = <String>{};
    var position = 0;
    for (final a in entry.resolvedAttachments) {
      if (!kept.add(a.id)) continue; // duplicate id within one entry
      final at = position++;
      final old = existing[a.id];
      if (old == null) {
        await txn.insert(
          'vault_attachments',
          {
            'id': a.id,
            'record_id': entry.id,
            'position': at,
            'encrypted_data': await _encryptAttachment(a),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else if (old != at) {
        await txn.update(
          'vault_attachments',
          {'position': at},
          where: 'record_id = ? AND id = ?',
          whereArgs: [entry.id, a.id],
        );
      }
    }
    for (final id in existing.keys) {
      if (kept.contains(id)) continue;
      await txn.delete(
        'vault_attachments',
        where: 'record_id = ? AND id = ?',
        whereArgs: [entry.id, id],
      );
    }
  }

  /// Inserts (or replaces) a VaultEntry, encrypting its payload and any new
  /// attachments with AES-256-GCM.
  static Future<void> insertEntry(VaultEntry entry) async {
    final db = await instance;
    final encryptedPayload = await CryptoService.encryptString(jsonEncode(_packageMap(entry)));

    await db.transaction((txn) async {
      await txn.insert(
        'vault_records',
        {
          'id': entry.id,
          'root_key': _noPlainTitle,
          'encrypted_payload': encryptedPayload,
          'created_at': entry.createdAt,
          'updated_at': entry.updatedAt,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _syncAttachments(txn, entry);
    });
  }

  /// Updates an existing VaultEntry. Attachments are synced by id, or left
  /// alone when `entry.attachmentsLoaded` is false.
  static Future<void> updateEntry(VaultEntry entry) async {
    final db = await instance;
    final encryptedPayload = await CryptoService.encryptString(jsonEncode(_packageMap(entry)));

    await db.transaction((txn) async {
      final changed = await txn.update(
        'vault_records',
        {
          'root_key': _noPlainTitle,
          'encrypted_payload': encryptedPayload,
          'updated_at': entry.updatedAt,
        },
        where: 'id = ?',
        whereArgs: [entry.id],
      );
      if (changed > 0) await _syncAttachments(txn, entry);
    });
  }

  /// Largest piece of a cell read in one query (characters; the encrypted
  /// JSON is ASCII, so also bytes). Android cursors cannot carry a row over
  /// ~2 MB, so anything bigger is read back in slices.
  static const _sliceChars = 512 * 1024;

  static Future<String> _readLargeCell(
    DatabaseExecutor db, {
    required String table,
    required String column,
    required String where,
    required List<Object?> whereArgs,
    required int length,
  }) async {
    final buffer = StringBuffer();
    for (var start = 1; start <= length; start += _sliceChars) {
      final rows = await db.rawQuery(
        'SELECT substr($column, ?, ?) AS part FROM $table WHERE $where',
        [start, _sliceChars, ...whereArgs],
      );
      if (rows.isEmpty) break;
      buffer.write(rows.first['part'] as String? ?? '');
    }
    return buffer.toString();
  }

  /// Deletes a VaultEntry and its attachments.
  static Future<void> deleteEntry(String id) async {
    final db = await instance;
    await db.transaction((txn) async {
      await txn.delete('vault_attachments', where: 'record_id = ?', whereArgs: [id]);
      await txn.delete('vault_records', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Deletes several entries and their attachments in one transaction.
  static Future<void> deleteEntries(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return;
    final db = await instance;
    await db.transaction((txn) async {
      for (final id in list) {
        await txn.delete('vault_attachments', where: 'record_id = ?', whereArgs: [id]);
        await txn.delete('vault_records', where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  /// Rewrites the record rows of [entries] (name, encrypted payload and
  /// `updated_at`) in ONE transaction: all or none. Attachments are never
  /// read or touched, so entries whose attachments are not loaded yet are
  /// fine. Ids that are not stored are skipped. Returns how many rows changed.
  static Future<int> updateRecords(List<VaultEntry> entries) async {
    if (entries.isEmpty) return 0;
    final db = await instance;
    return db.transaction((txn) async {
      var changed = 0;
      for (final entry in entries) {
        changed += await txn.update(
          'vault_records',
          {
            'root_key': _noPlainTitle,
            'encrypted_payload':
                await CryptoService.encryptString(jsonEncode(_packageMap(entry))),
            'updated_at': entry.updatedAt,
          },
          where: 'id = ?',
          whereArgs: [entry.id],
        );
        debugAfterUpdateRecord?.call(entry.id);
      }
      return changed;
    });
  }

  /// Test hook: called inside [updateRecords]' transaction after each row;
  /// throwing from it aborts the whole write.
  @visibleForTesting
  static void Function(String id)? debugAfterUpdateRecord;

  /// Test hook: called inside [upsertEntries]' transaction after the entry
  /// at that index was written; throwing from it aborts the whole write.
  @visibleForTesting
  static void Function(int index)? debugAfterUpsert;

  /// Writes all [entries] in ONE transaction: either every entry is stored
  /// or, if anything throws, none is. An existing id is replaced, its old
  /// attachments removed and the entry's own written (every entry must have
  /// its attachments loaded). When an id occurs more than once, the last wins.
  ///
  /// Encryption happens inside the transaction one entry at a time, so
  /// memory stays bounded; [onProgress] is called after each entry is
  /// written (nothing is visible to other readers until the commit).
  static Future<VaultUpsertResult> upsertEntries(
    List<VaultEntry> entries, {
    void Function(int done, int total)? onProgress,
  }) async {
    for (final e in entries) {
      if (!e.attachmentsLoaded) {
        throw ArgumentError('Entry ${e.id} has no loaded attachments');
      }
    }
    final byId = <String, VaultEntry>{for (final e in entries) e.id: e};
    final unique = byId.values.toList();
    final total = unique.length;
    final db = await instance;
    return db.transaction((txn) async {
      var added = 0;
      var replaced = 0;
      for (var i = 0; i < total; i++) {
        final entry = unique[i];
        final existing = await txn.query(
          'vault_records',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [entry.id],
        );
        if (existing.isEmpty) {
          added++;
        } else {
          replaced++;
        }
        await txn.insert(
          'vault_records',
          {
            'id': entry.id,
            'root_key': _noPlainTitle,
            'encrypted_payload':
                await CryptoService.encryptString(jsonEncode(_packageMap(entry))),
            'created_at': entry.createdAt,
            'updated_at': entry.updatedAt,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        // Replace wholesale: attachment ids from another device could
        // collide with different data under the same id.
        await txn.delete('vault_attachments', where: 'record_id = ?', whereArgs: [entry.id]);
        final seen = <String>{};
        var position = 0;
        for (final a in entry.resolvedAttachments) {
          if (!seen.add(a.id)) continue;
          await txn.insert('vault_attachments', {
            'id': a.id,
            'record_id': entry.id,
            'position': position++,
            'encrypted_data': await _encryptAttachment(a),
          });
        }
        debugAfterUpsert?.call(i);
        onProgress?.call(i + 1, total);
      }
      return VaultUpsertResult(added: added, replaced: replaced);
    });
  }

  /// Fetches and decrypts all records, newest first; unreadable rows are
  /// left out (see [readAllEntries] to learn which).
  static Future<List<VaultEntry>> getAllEntries({bool withAttachments = true}) async =>
      (await readAllEntries(withAttachments: withAttachments)).entries;

  /// Fetches and decrypts all records, newest first, and reports the ids of
  /// rows that could not be decrypted or parsed.
  ///
  /// With [withAttachments] false the attachments are not read at all: the
  /// entries come back with `attachmentsLoaded == false` and empty
  /// attachment lists (fill them in from [getAllAttachments]).
  ///
  /// [keyBytes]: decrypt with this key instead of the unlocked vault's
  /// (Browser link "Use while locked", see [CryptoService.decryptManyJson]).
  static Future<VaultReadResult> readAllEntries({bool withAttachments = true, List<int>? keyBytes}) async {
    final db = await instance;
    final maps = await db.rawQuery('''
      SELECT id, root_key, created_at, updated_at,
             length(encrypted_payload) AS payload_length,
             CASE WHEN length(encrypted_payload) <= $_sliceChars
                  THEN encrypted_payload END AS encrypted_payload
      FROM vault_records ORDER BY updated_at DESC
    ''');

    final payloads = <String>[];
    for (final m in maps) {
      final inline = m['encrypted_payload'] as String?;
      payloads.add(
        inline ??
            await _readLargeCell(
              db,
              table: 'vault_records',
              column: 'encrypted_payload',
              where: 'id = ?',
              whereArgs: [m['id']],
              length: m['payload_length'] as int,
            ),
      );
    }
    final decrypted = await CryptoService.decryptManyJson(payloads, keyBytes: keyBytes);
    final attachments = withAttachments ? await getAllAttachments(keyBytes: keyBytes) : null;

    final List<VaultEntry> entries = [];
    final unreadable = <String>[];
    final legacy = <({String id, String plainTitle, Map<String, dynamic> decoded})>[];
    for (var i = 0; i < maps.length; i++) {
      final map = maps[i];
      final decoded = decrypted[i];
      if (decoded == null) {
        unreadable.add(map['id'] as String);
        continue;
      }
      try {
        final payloadMap = decoded.containsKey('payload')
            ? decoded['payload'] as Map<String, dynamic>
            : decoded;

        final title = decoded['title'];
        final entry = VaultEntry.fromJson({
          'id': map['id'],
          // Rows written before titles were encrypted keep it in root_key.
          'rootKey': title is String ? title : map['root_key'],
          'payload': payloadMap,
          if (decoded['tags'] != null) 'tags': decoded['tags'],
          'isFavorite': decoded['isFavorite'] ?? false,
          if (decoded['expiresAt'] != null) 'expiresAt': decoded['expiresAt'],
          if (decoded['remindAt'] != null) 'remindAt': decoded['remindAt'],
          if (decoded['accentColor'] != null) 'accentColor': decoded['accentColor'],
          if (decoded['iconName'] != null) 'iconName': decoded['iconName'],
          'isMarkdown': decoded['isMarkdown'] ?? false,
          if (decoded['cardField'] != null) 'cardField': decoded['cardField'],
          if (decoded['person'] != null) 'person': decoded['person'],
          'createdAt': map['created_at'],
          'updatedAt': map['updated_at'],
        });
        entries.add(
          attachments == null
              ? entry.copyWith(attachmentsLoaded: false)
              : entry.copyWith(attachments: attachments[entry.id] ?? const []),
        );
        final plain = map['root_key'] as String?;
        if (plain != null && plain.isNotEmpty) {
          legacy.add((id: entry.id, plainTitle: plain, decoded: decoded));
        }
      } catch (e) {
        // Decrypted but not a valid entry: report it, keep loading the rest.
        unreadable.add(map['id'] as String);
      }
    }
    // Only with the app's own key: "Use while locked" reads must not write.
    if (legacy.isNotEmpty && keyBytes == null && CryptoService.hasUnlockedKey) {
      try {
        await _encryptPlaintextTitles(db, legacy);
      } catch (e) {
        // Not fatal: the titles are still read from root_key, and the next
        // unlock tries again.
      }
    }
    return VaultReadResult(entries, unreadable);
  }

  /// One-time move of plaintext titles (rows written before titles were
  /// encrypted) into the encrypted payload; `root_key` is then emptied.
  /// A row changed since it was read (its root_key no longer matches) is
  /// left alone: whoever wrote it already stored the title encrypted.
  static Future<void> _encryptPlaintextTitles(
    Database db,
    List<({String id, String plainTitle, Map<String, dynamic> decoded})> rows,
  ) async {
    final updates = <(String, String, String)>[];
    for (final r in rows) {
      // Very old rows are the bare payload: wrap them like current ones.
      final pkg = r.decoded.containsKey('payload')
          ? Map<String, dynamic>.of(r.decoded)
          : <String, dynamic>{'payload': r.decoded};
      if (pkg['title'] is! String) pkg['title'] = r.plainTitle;
      updates.add((r.id, r.plainTitle, await CryptoService.encryptString(jsonEncode(pkg))));
    }
    await db.transaction((txn) async {
      for (final (id, plainTitle, encrypted) in updates) {
        await txn.update(
          'vault_records',
          {'root_key': _noPlainTitle, 'encrypted_payload': encrypted},
          where: 'id = ? AND root_key = ?',
          whereArgs: [id, plainTitle],
        );
      }
    });
  }

  /// Decrypts every attachment (on a background isolate), grouped by record
  /// id and in saved order. Records without attachments are absent.
  static Future<Map<String, List<VaultAttachment>>> getAllAttachments({List<int>? keyBytes}) =>
      _readAttachments(null, keyBytes: keyBytes);

  /// Decrypts one record's attachments, in saved order.
  static Future<List<VaultAttachment>> getAttachments(String recordId, {List<int>? keyBytes}) async =>
      (await _readAttachments(recordId, keyBytes: keyBytes))[recordId] ?? const [];

  static Future<Map<String, List<VaultAttachment>>> _readAttachments(String? recordId, {List<int>? keyBytes}) async {
    final db = await instance;
    final rows = await db.rawQuery('''
      SELECT record_id, id,
             length(encrypted_data) AS data_length,
             CASE WHEN length(encrypted_data) <= $_sliceChars
                  THEN encrypted_data END AS encrypted_data
      FROM vault_attachments
      ${recordId == null ? '' : 'WHERE record_id = ?'}
      ORDER BY record_id, position
    ''', recordId == null ? null : [recordId]);

    final blobs = <String>[];
    for (final r in rows) {
      blobs.add(
        r['encrypted_data'] as String? ??
            await _readLargeCell(
              db,
              table: 'vault_attachments',
              column: 'encrypted_data',
              where: 'record_id = ? AND id = ?',
              whereArgs: [r['record_id'], r['id']],
              length: r['data_length'] as int,
            ),
      );
    }
    final decrypted = await CryptoService.decryptManyJson(blobs, keyBytes: keyBytes);

    final out = <String, List<VaultAttachment>>{};
    for (var i = 0; i < rows.length; i++) {
      final json = decrypted[i];
      if (json == null) continue; // unreadable: skip rather than fail all
      final a = VaultAttachment.fromJson(json);
      if (a.dataBase64.isEmpty) continue;
      (out[rows[i]['record_id'] as String] ??= []).add(a);
    }
    return out;
  }
}
