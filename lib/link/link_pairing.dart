import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show SimpleKeyPair, X25519;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'link_crypto.dart';

/// A browser paired by scanning its QR code. [id] is the extension's
/// long-term X25519 public key (base64url); [secret] the 32-byte pairing
/// secret (base64url). Neither is vault data; both live in secure storage.
class PairedBrowser {
  final String id;
  final String secret;
  final String name;
  final int created;
  final int? lastUsed;

  /// "Ask before connecting": show Allow / Deny for each connection. On for
  /// a newly scanned browser (a copied browser profile then cannot connect
  /// without a tap), except for its first connection right after the scan
  /// (scanning is the approval); the user can turn it off per browser.
  final bool ask;

  /// Protocol version of the pairing. Version 1 pairings (before the phone
  /// had a static key) no longer connect: the browser must be paired again.
  final int v;

  const PairedBrowser({
    required this.id,
    required this.secret,
    required this.name,
    required this.created,
    this.lastUsed,
    this.ask = false,
    this.v = linkProtocolVersion,
  });

  factory PairedBrowser.fromCode(LinkPairingCode code) => PairedBrowser(
        id: code.id,
        secret: b64uEncode(code.secret),
        name: code.name,
        created: DateTime.now().millisecondsSinceEpoch,
        ask: true,
      );

  /// Paired with an older protocol version: it must be paired again.
  bool get outdated => v < linkProtocolVersion;

  /// Its first connection, shortly after the scan: needs no Allow tap even
  /// with "Ask before connecting" on (scanning the code was the approval).
  bool get justPaired =>
      lastUsed == null && DateTime.now().millisecondsSinceEpoch - created < firstConnectWindow.inMilliseconds;

  static const Duration firstConnectWindow = Duration(minutes: 10);

  PairedBrowser copyWith({int? lastUsed, bool? ask}) => PairedBrowser(
        id: id,
        secret: secret,
        name: name,
        created: created,
        lastUsed: lastUsed ?? this.lastUsed,
        ask: ask ?? this.ask,
        v: v,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'secret': secret,
        'name': name,
        'created': created,
        if (lastUsed != null) 'lastUsed': lastUsed,
        if (ask) 'ask': true,
        'v': v,
      };

  static PairedBrowser? tryFromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], secret = j['secret'], name = j['name'], created = j['created'];
    if (id is! String || secret is! String || name is! String || created is! int) return null;
    return PairedBrowser(
      id: id,
      secret: secret,
      name: name,
      created: created,
      lastUsed: j['lastUsed'] is int ? j['lastUsed'] as int : null,
      ask: j['ask'] == true,
      v: j['v'] is int ? j['v'] as int : 1,
    );
  }
}

/// Where paired browsers are kept.
abstract class PairingStore {
  Future<List<PairedBrowser>> all();
  Future<void> saveAll(List<PairedBrowser> browsers);

  /// Most paired browsers kept; pairing one more drops the oldest.
  static const int maxPaired = 10;

  Future<PairedBrowser?> find(String id) async {
    for (final b in await all()) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// Adds [b], replacing an earlier pairing of the same key.
  Future<void> add(PairedBrowser b) async {
    final list = (await all()).where((x) => x.id != b.id).toList()..add(b);
    list.sort((a, c) => a.created.compareTo(c.created));
    while (list.length > maxPaired) {
      list.removeAt(0);
    }
    await saveAll(list);
  }

  Future<void> remove(String id) async =>
      saveAll((await all()).where((x) => x.id != id).toList());

  /// Turns "Ask before connecting" on or off for one browser.
  Future<void> setAsk(String id, bool ask) async =>
      saveAll([for (final b in await all()) b.id == id ? b.copyWith(ask: ask) : b]);

  Future<void> touch(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await saveAll([for (final b in await all()) b.id == id ? b.copyWith(lastUsed: now) : b]);
  }
}

class MemoryPairingStore extends PairingStore {
  List<PairedBrowser> _list = [];
  @override
  Future<List<PairedBrowser>> all() async => List.of(_list);
  @override
  Future<void> saveAll(List<PairedBrowser> browsers) async => _list = List.of(browsers);
}

/// Android Keystore-backed storage (same options as the vault key).
class SecurePairingStore extends PairingStore {
  static const _key = 'vauleto_link_pairings_v1';
  static const _enabledKey = 'vauleto_link_enabled_v1';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  @override
  Future<List<PairedBrowser>> all() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.map(PairedBrowser.tryFromJson).whereType<PairedBrowser>().toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> saveAll(List<PairedBrowser> browsers) =>
      _storage.write(key: _key, value: jsonEncode([for (final b in browsers) b.toJson()]));

  /// Whether the user turned the link on (it still only runs while unlocked).
  static Future<bool> isEnabled() async {
    try {
      return await _storage.read(key: _enabledKey) == '1';
    } catch (_) {
      return false;
    }
  }

  static Future<void> setEnabled(bool on) => _storage.write(key: _enabledKey, value: on ? '1' : '0');
}


/// The phone's static X25519 identity (PROTOCOL.md section 3). One random
/// 32-byte master secret, made once and kept in Keystore-backed secure
/// storage; the key pair for a browser is derived from it and the browser's
/// key, so each browser sees a different phone key (it cannot be used to
/// link one phone across browsers) and it survives restarts. A photo of a
/// pairing QR reveals the pairing secret but not this key.
abstract class LinkPhoneIdentity {
  final Map<String, Future<SimpleKeyPair>> _keys = {};

  /// The 32-byte master secret (created on first use).
  Future<Uint8List> masterSecret();

  /// This phone's static key pair for the browser with key [browserId].
  Future<SimpleKeyPair> keyFor(String browserId) {
    final cached = _keys[browserId];
    if (cached != null) return cached;
    return _keys[browserId] = () async {
      try {
        final seed = await hmacSha256(
            await masterSecret(), [...utf8.encode('vauleto-link phone static v2'), 0, ...utf8.encode(browserId)]);
        return await X25519().newKeyPairFromSeed(seed);
      } catch (_) {
        _keys.remove(browserId); // try again next time
        rethrow;
      }
    }();
  }
}

/// For tests: a fresh identity per instance.
class MemoryPhoneIdentity extends LinkPhoneIdentity {
  MemoryPhoneIdentity([Uint8List? secret]) : _secret = secret ?? linkRandomBytes(32);
  final Uint8List _secret;
  @override
  Future<Uint8List> masterSecret() async => _secret;
}

/// The app's identity, in Android Keystore-backed storage.
class SecurePhoneIdentity extends LinkPhoneIdentity {
  static const _key = 'vauleto_link_phone_key_v1';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  Future<Uint8List>? _secret;

  @override
  Future<Uint8List> masterSecret() => _secret ??= _load().catchError((Object e) {
        _secret = null;
        throw e;
      });

  static Future<Uint8List> _load() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null) {
        try {
          return b64uDecode(raw, linkKeyLength);
        } on LinkProtocolException {
          // Unreadable: make a new one (paired browsers then say the phone
          // changed and must be paired again).
        }
      }
      final fresh = linkRandomBytes(linkKeyLength);
      await _storage.write(key: _key, value: b64uEncode(fresh));
      return fresh;
    } on MissingPluginException {
      // No platform (unit tests): a key for this run only.
      return linkRandomBytes(linkKeyLength);
    }
  }
}
