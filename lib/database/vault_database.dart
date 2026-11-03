import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/vault_entry.dart';
import '../security/crypto_service.dart';

class VaultDatabase {
  static Database? _db;

  static Future<Database> get instance async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  static Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'keyvault_encrypted.db');

    return await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE vault_records (
            id TEXT PRIMARY KEY,
            root_key TEXT NOT NULL,
            encrypted_payload TEXT NOT NULL,
            pinned_target TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
      },
    );
  }

  /// Inserts a new VaultEntry by encrypting its payload and attached media using AES-256-GCM.
  static Future<void> insertEntry(VaultEntry entry) async {
    final db = await instance;
    final Map<String, dynamic> packageMap = {
      'payload': entry.payload.toJson(),
      if (entry.attachedImageBase64 != null) 'attachedImageBase64': entry.attachedImageBase64,
    };
    final jsonPayload = jsonEncode(packageMap);
    final encryptedPayload = await CryptoService.encryptString(jsonPayload);
    final pinnedJson = _encodePinnedTargets(entry);

    await db.insert(
      'vault_records',
      {
        'id': entry.id,
        'root_key': entry.rootKey,
        'encrypted_payload': encryptedPayload,
        'pinned_target': pinnedJson,
        'created_at': entry.createdAt,
        'updated_at': entry.updatedAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Updates an existing VaultEntry by encrypting the updated payload and media.
  static Future<void> updateEntry(VaultEntry entry) async {
    final db = await instance;
    final Map<String, dynamic> packageMap = {
      'payload': entry.payload.toJson(),
      if (entry.attachedImageBase64 != null) 'attachedImageBase64': entry.attachedImageBase64,
    };
    final jsonPayload = jsonEncode(packageMap);
    final encryptedPayload = await CryptoService.encryptString(jsonPayload);
    final pinnedJson = _encodePinnedTargets(entry);

    await db.update(
      'vault_records',
      {
        'root_key': entry.rootKey,
        'encrypted_payload': encryptedPayload,
        'pinned_target': pinnedJson,
        'updated_at': entry.updatedAt,
      },
      where: 'id = ?',
      whereArgs: [entry.id],
    );
  }

  static String? _encodePinnedTargets(VaultEntry entry) {
    final targets = entry.pinnedTargets;
    if (targets.isEmpty) return null;
    return jsonEncode(targets.map((t) => t.toJson()).toList());
  }

  static List<PinnedTarget> _decodePinnedTargets(dynamic raw) {
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is List) {
        return decoded
            .map((e) => PinnedTarget.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      if (decoded is Map<String, dynamic>) {
        // Legacy single-object format
        return [PinnedTarget.fromJson(decoded)];
      }
    } catch (_) {}
    return const [];
  }

  /// Deletes a VaultEntry by ID.
  static Future<void> deleteEntry(String id) async {
    final db = await instance;
    await db.delete('vault_records', where: 'id = ?', whereArgs: [id]);
  }

  /// Fetches and decrypts all VaultEntry records from database.
  static Future<List<VaultEntry>> getAllEntries() async {
    final db = await instance;
    final maps = await db.query('vault_records', orderBy: 'updated_at DESC');

    final List<VaultEntry> entries = [];
    for (final map in maps) {
      try {
        final encryptedPayload = map['encrypted_payload'] as String;
        final decryptedJson = await CryptoService.decryptString(encryptedPayload);
        final decoded = jsonDecode(decryptedJson) as Map<String, dynamic>;

        Map<String, dynamic> payloadMap;
        String? attachedImageBase64;

        if (decoded.containsKey('payload')) {
          payloadMap = decoded['payload'] as Map<String, dynamic>;
          attachedImageBase64 = decoded['attachedImageBase64'] as String?;
        } else {
          // Backward compatibility for existing records stored directly as payload JSON
          payloadMap = decoded;
        }

        final pinnedTargets = _decodePinnedTargets(map['pinned_target']);

        final entry = VaultEntry.fromJson({
          'id': map['id'],
          'rootKey': map['root_key'],
          'payload': payloadMap,
          'attachedImageBase64': attachedImageBase64,
          if (pinnedTargets.isNotEmpty)
            'pinnedTileTargets': pinnedTargets.map((t) => t.toJson()).toList(),
          'createdAt': map['created_at'],
          'updatedAt': map['updated_at'],
        });
        entries.add(entry);
      } catch (e) {
        // If decryption fails for a specific corrupted entry, continue
      }
    }
    return entries;
  }
}
