import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class CryptoService {
  static const String _keyAlias = 'keyvault_master_db_key_v1';
  static final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
    ),
  );

  static SecretKey? _cachedKey;

  /// The one key lookup in flight. Concurrent first uses must share it:
  /// otherwise each would create its own key, only one would be stored, and
  /// whatever the others encrypted could never be decrypted again.
  static Future<SecretKey>? _keyLoad;

  /// Unit tests have no secure storage: hand the key in directly.
  @visibleForTesting
  static void debugSetKey(List<int> keyBytes) => _cachedKey = SecretKey(keyBytes);

  /// Initializes or retrieves the hardware-backed database master encryption key.
  static Future<SecretKey> _getDatabaseMasterKey() {
    final cached = _cachedKey;
    if (cached != null) return Future.value(cached);
    final load = _keyLoad ??= _loadOrCreateKey();
    // A failed lookup must not stick: let the next call try again.
    load.catchError((Object _) {
      if (identical(_keyLoad, load)) _keyLoad = null;
      return SecretKey(const []);
    });
    return load;
  }

  static Future<SecretKey> _loadOrCreateKey() async {
    String? base64Key = await _storage.read(key: _keyAlias);
    if (base64Key == null) {
      final algorithm = AesGcm.with256bits();
      final newKey = await algorithm.newSecretKey();
      final bytes = await newKey.extractBytes();
      base64Key = base64.encode(bytes);
      await _storage.write(key: _keyAlias, value: base64Key);
      _cachedKey = newKey;
      return newKey;
    } else {
      final bytes = base64.decode(base64Key);
      _cachedKey = SecretKey(bytes);
      return _cachedKey!;
    }
  }

  /// Encrypts a plaintext string using AES-256-GCM.
  /// Returns a JSON string containing the base64 ciphertext, nonce/IV, and mac tag.
  static Future<String> encryptString(String plaintext) async {
    final key = await _getDatabaseMasterKey();
    final algorithm = AesGcm.with256bits();
    final nonce = algorithm.newNonce();
    final secretBox = await algorithm.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      nonce: nonce,
    );

    final payload = {
      'ciphertext': base64.encode(secretBox.cipherText),
      'nonce': base64.encode(secretBox.nonce),
      'mac': base64.encode(secretBox.mac.bytes),
    };
    return jsonEncode(payload);
  }

  /// Decrypts an encrypted JSON payload string using AES-256-GCM.
  static Future<String> decryptString(String encryptedJson) async {
    final key = await _getDatabaseMasterKey();
    final algorithm = AesGcm.with256bits();
    final Map<String, dynamic> payload = jsonDecode(encryptedJson);

    final cipherText = base64.decode(payload['ciphertext'] as String);
    final nonce = base64.decode(payload['nonce'] as String);
    final macBytes = base64.decode(payload['mac'] as String);

    final secretBox = SecretBox(
      cipherText,
      nonce: nonce,
      mac: Mac(macBytes),
    );

    final clearBytes = await algorithm.decrypt(secretBox, secretKey: key);
    return utf8.decode(clearBytes);
  }

  /// Decrypts many payloads on a background isolate so the UI keeps
  /// animating while large attachments are opened. A failed item is null.
  /// Each result is also JSON-decoded there, which is the other slow part.
  static Future<List<Map<String, dynamic>?>> decryptManyJson(List<String> encryptedJsons) async {
    if (encryptedJsons.isEmpty) return const [];
    final key = await _getDatabaseMasterKey();
    final keyBytes = await key.extractBytes();
    return Isolate.run(() async {
      final algorithm = AesGcm.with256bits();
      final k = SecretKey(keyBytes);
      final out = <Map<String, dynamic>?>[];
      for (final json in encryptedJsons) {
        try {
          final Map<String, dynamic> payload = jsonDecode(json);
          final box = SecretBox(
            base64.decode(payload['ciphertext'] as String),
            nonce: base64.decode(payload['nonce'] as String),
            mac: Mac(base64.decode(payload['mac'] as String)),
          );
          final clear = utf8.decode(await algorithm.decrypt(box, secretKey: k));
          out.add(jsonDecode(clear) as Map<String, dynamic>);
        } catch (_) {
          out.add(null);
        }
      }
      return out;
    });
  }

  /// Derives an AES-256 encryption key from a master password using Argon2id.
  static Future<SecretKey> deriveKeyFromPassword(String password, List<int> salt) async {
    final argon2 = Argon2id(
      memory: 65536, // 64 MB
      iterations: 3,
      parallelism: 1,
      hashLength: 32,
    );
    final secretKey = await argon2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    return secretKey;
  }

  /// Exports vault database records to an Argon2id encrypted .vault archive payload string.
  static Future<String> createEncryptedArchive({
    required String jsonContent,
    required String password,
  }) async {
    final algorithm = AesGcm.with256bits();
    // 32-byte random salt (do not reuse AES-GCM nonce generator length for KDF)
    final salt = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    final key = await deriveKeyFromPassword(password, salt);
    final nonce = algorithm.newNonce();

    final secretBox = await algorithm.encrypt(
      utf8.encode(jsonContent),
      secretKey: key,
      nonce: nonce,
    );

    final archiveData = {
      'version': 1,
      'algorithm': 'Argon2id-AES256GCM',
      'salt': base64.encode(salt),
      'nonce': base64.encode(secretBox.nonce),
      'mac': base64.encode(secretBox.mac.bytes),
      'payload': base64.encode(secretBox.cipherText),
    };

    return jsonEncode(archiveData);
  }

  /// Decrypts an Argon2id encrypted .vault archive using the supplied master password.
  static Future<String> decryptArchive({
    required String archiveJson,
    required String password,
  }) async {
    final Map<String, dynamic> data = jsonDecode(archiveJson);
    final salt = base64.decode(data['salt'] as String);
    final nonce = base64.decode(data['nonce'] as String);
    final macBytes = base64.decode(data['mac'] as String);
    final cipherText = base64.decode(data['payload'] as String);

    final key = await deriveKeyFromPassword(password, salt);
    final algorithm = AesGcm.with256bits();

    final secretBox = SecretBox(
      cipherText,
      nonce: nonce,
      mac: Mac(macBytes),
    );

    final clearBytes = await algorithm.decrypt(secretBox, secretKey: key);
    return utf8.decode(clearBytes);
  }

  /// Clears in-memory keys from volatile memory.
  static void wipeInMemoryKey() {
    _cachedKey = null;
    _keyLoad = null;
  }
}
