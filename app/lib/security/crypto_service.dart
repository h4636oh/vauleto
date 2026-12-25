import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, PlatformException, Uint8List;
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

  /// The database key, stored only wrapped by a Keystore key that needs the
  /// owner's fingerprint or PIN (see KeyGuard.kt). Never stored in the clear.
  ///
  /// [_wrappedKeyAlias]: wrapped by the time-window key (any unlock in the
  /// last 30 seconds opens it). The only copy below Android 11; on 11+ just
  /// a fallback until the per-use copy has opened once, then deleted.
  /// [_perUseKeyAlias] (Android 11+): wrapped by a per-use key that opens
  /// only for the one decryption Vauleto's own unlock prompt was shown for.
  static const String _wrappedKeyAlias = 'vauleto_db_key_wrapped_v1';
  static const String _perUseKeyAlias = 'vauleto_db_key_wrapped_v2';
  static const MethodChannel _guard = MethodChannel('com.h4636oh.vauleto/keyguard');

  /// Whether the database key is bound to each unlock prompt (Android 11+).
  /// Then opening the key shows the unlock prompt itself.
  static Future<bool> keyNeedsOwnPrompt() async {
    try {
      return await _guard.invokeMethod<bool>('perUse') ?? false;
    } on MissingPluginException {
      return false; // tests
    }
  }

  /// Opens the database key now (showing the unlock prompt on Android 11+).
  /// False when the person backed out of the prompt.
  static Future<bool> unlockKey() async {
    try {
      await _getDatabaseMasterKey();
      return true;
    } on PlatformException catch (e) {
      if (e.code == 'auth_canceled' || e.code == 'auth_failed') return false;
      rethrow;
    }
  }

  static Future<SecretKey> _loadOrCreateKey() async {
    if (await keyNeedsOwnPrompt()) return _loadPerUse();

    final wrapped = await _storage.read(key: _wrappedKeyAlias);
    if (wrapped != null) {
      final bytes = await _unwrap(base64.decode(wrapped));
      return _cachedKey = SecretKey(bytes);
    }

    // First run, or a key from before wrapping: wrap it, prove the wrapped
    // copy opens, and only then drop the unprotected one.
    final legacy = await _storage.read(key: _keyAlias);
    final List<int> bytes = legacy != null
        ? base64.decode(legacy)
        : await (await AesGcm.with256bits().newSecretKey()).extractBytes();
    final blob = await _wrap(bytes);
    final check = await _unwrap(blob);
    if (!_sameBytes(check, bytes)) {
      throw StateError('Key protection check failed; nothing was changed');
    }
    await _storage.write(key: _wrappedKeyAlias, value: base64.encode(blob));
    if (legacy != null) await _storage.delete(key: _keyAlias);
    return _cachedKey = SecretKey(bytes);
  }

  /// Android 11+: one prompt, bound to opening the per-use copy.
  static Future<SecretKey> _loadPerUse() async {
    final perUse = await _storage.read(key: _perUseKeyAlias);
    final timeWindow = await _storage.read(key: _wrappedKeyAlias);
    if (perUse != null) {
      try {
        final bytes = (await _guard.invokeMethod<Uint8List>('unwrapPerUse', {
          'data': base64.decode(perUse),
        }))!;
        // The per-use copy works: the time-window fallback goes for good.
        if (timeWindow != null) {
          await _storage.delete(key: _wrappedKeyAlias);
          await _guard.invokeMethod<void>('dropTimeWindowKey');
        }
        return _cachedKey = SecretKey(bytes);
      } on PlatformException catch (e) {
        // Backing out is not a fault. Anything else: if the fallback copy is
        // still there, make a new per-use copy from it below.
        if (e.code == 'auth_canceled' || e.code == 'auth_failed' || timeWindow == null) rethrow;
      }
    }

    // First run on Android 11+, or moving over from the time-window copy (or
    // from an unprotected key from before wrapping): one prompt makes the
    // per-use copy. The old copy stays as a fallback until that one opens.
    final legacyPlain = timeWindow == null ? await _storage.read(key: _keyAlias) : null;
    List<int>? plain = legacyPlain != null
        ? base64.decode(legacyPlain)
        : timeWindow == null
        ? await (await AesGcm.with256bits().newSecretKey()).extractBytes()
        : null;
    Map<Object?, Object?> made;
    try {
      made = await _wrapPerUse(plain: plain, legacy: timeWindow);
    } on PlatformException catch (e) {
      if (e.code != 'legacy_needs_auth' || timeWindow == null) rethrow;
      // This phone wants its own prompt for the old key: open it first.
      plain = await _unwrap(base64.decode(timeWindow));
      made = await _wrapPerUse(plain: plain, legacy: null);
    }
    final key = made['key']! as Uint8List;
    final fallback = made['timeWindow'] as Uint8List?;
    if (fallback != null) await _storage.write(key: _wrappedKeyAlias, value: base64.encode(fallback));
    await _storage.write(key: _perUseKeyAlias, value: base64.encode(made['perUse']! as Uint8List));
    if (legacyPlain != null) await _storage.delete(key: _keyAlias);
    return _cachedKey = SecretKey(key);
  }

  static Future<Map<Object?, Object?>> _wrapPerUse({List<int>? plain, String? legacy}) async =>
      (await _guard.invokeMethod<Map<Object?, Object?>>('wrapPerUse', {
        if (plain != null) 'data': Uint8List.fromList(plain),
        if (legacy != null) 'legacy': base64.decode(legacy),
      }))!;

  static Future<Uint8List> _wrap(List<int> key) async =>
      (await _guard.invokeMethod<Uint8List>('wrap', {'data': Uint8List.fromList(key)}))!;

  static Future<Uint8List> _unwrap(List<int> blob) async =>
      (await _guard.invokeMethod<Uint8List>('unwrap', {'data': Uint8List.fromList(blob)}))!;

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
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
  ///
  /// [keyBytes]: decrypt with this key instead of the unlocked vault's. Only
  /// Browser link "Use while locked" passes it (the database key it opened
  /// with a browser's PIN, lib/link/link_escrow.dart); it never touches the
  /// app's own cached key, so the app itself stays locked.
  static Future<List<Map<String, dynamic>?>> decryptManyJson(
    List<String> encryptedJsons, {
    List<int>? keyBytes,
  }) async {
    if (encryptedJsons.isEmpty) return const [];
    keyBytes ??= await (await _getDatabaseMasterKey()).extractBytes();
    return Isolate.run(() async {
      final algorithm = AesGcm.with256bits();
      final k = SecretKey(keyBytes!);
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

  /// Browser link "Use while locked" (lib/link/link_escrow.dart) only: the
  /// database key, freshly unwrapped by KeyGuard, which needs the owner's
  /// fingerprint or PIN within the last 30 s (it prompts otherwise). Used
  /// once to make a browser's PIN-protected copy; the caller wipes it.
  static Future<Uint8List> keyBytesForLinkEscrow() async {
    final wrapped = await _storage.read(key: _wrappedKeyAlias);
    if (wrapped == null) throw StateError('The vault key is not set up yet');
    return _unwrap(base64.decode(wrapped));
  }

  /// Whether the vault key is in memory (unlocked), so encrypting will not
  /// prompt for it.
  static bool get hasUnlockedKey => _cachedKey != null;

  /// Clears in-memory keys from volatile memory.
  static void wipeInMemoryKey() {
    _cachedKey = null;
    _keyLoad = null;
  }
}
