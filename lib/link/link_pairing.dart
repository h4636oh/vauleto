import 'dart:convert';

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

  /// "Ask before connecting": show Allow / Deny for each connection. Off by
  /// default: scanning the browser's code is the approval, and later
  /// connections only show a "connected" notice with Disconnect.
  final bool ask;

  const PairedBrowser({
    required this.id,
    required this.secret,
    required this.name,
    required this.created,
    this.lastUsed,
    this.ask = false,
  });

  factory PairedBrowser.fromCode(LinkPairingCode code) => PairedBrowser(
        id: code.id,
        secret: b64uEncode(code.secret),
        name: code.name,
        created: DateTime.now().millisecondsSinceEpoch,
      );

  PairedBrowser copyWith({int? lastUsed, bool? ask}) => PairedBrowser(
        id: id,
        secret: secret,
        name: name,
        created: created,
        lastUsed: lastUsed ?? this.lastUsed,
        ask: ask ?? this.ask,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'secret': secret,
        'name': name,
        'created': created,
        if (lastUsed != null) 'lastUsed': lastUsed,
        if (ask) 'ask': true,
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
