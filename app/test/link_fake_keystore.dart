// A fake of the Android Keystore channel behind "Use while locked"
// (LinkEscrowStore.kt), for lib/link/link_escrow.dart tests.

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_escrow.dart';

/// A Keystore key: random bytes (never readable from Dart) and, like
/// setMaxUsageCount on Android 12+, an optional number of uses left. The
/// Keystore keeps that count itself: restoring app files does not reset it.
class FakeKey {
  FakeKey(this.bytes, this.remaining);
  final Uint8List bytes;

  /// Null: no limit.
  int? remaining;
}

/// The Kotlin side in memory: Keystore keys by alias, records and sealed
/// meta values by id. [wipeKeys] simulates a different phone; [supportsLimit]
/// false an Android 11 phone; [elapsed] / [boot] the uptime ([elapsed] null:
/// not available). [snapshot] / [restore] model an attacker restoring the
/// app's files (records and meta, but not the Keystore).
class FakeKeystore {
  final keys = <String, FakeKey>{};
  final records = <String, String>{};
  final expiries = <String, int?>{};
  final meta = <String, String>{};
  final calls = <String>[];
  bool supportsLimit = true;
  bool screenLock = true;
  final guards = <String>{};
  int? elapsed;
  int boot = 1;

  void wipeKeys() => keys.clear();

  /// The app's files (records, expiries, meta), as a backup would hold them.
  ({Map<String, String> records, Map<String, int?> expiries, Map<String, String> meta}) snapshot() =>
      (records: Map.of(records), expiries: Map.of(expiries), meta: Map.of(meta));

  void restore(({Map<String, String> records, Map<String, int?> expiries, Map<String, String> meta}) s,
      {bool withMeta = true}) {
    records
      ..clear()
      ..addAll(s.records);
    expiries
      ..clear()
      ..addAll(s.expiries);
    if (withMeta) {
      meta
        ..clear()
        ..addAll(s.meta);
    }
  }

  static String alias(String id, String kind, int gen) => switch (kind) {
        'pin' when gen > 0 => 'pin_${id}_$gen',
        'aux' => 'aux_$id',
        _ => 'legacy_$id',
      };

  static String? _idOf(String alias) => alias.startsWith('pin_')
      ? alias.substring(4, alias.lastIndexOf('_'))
      : alias.substring(alias.indexOf('_') + 1);

  /// A PIN key's uses left (null: no limit or no key).
  int? remaining(String id, int gen) => keys[alias(id, 'pin', gen)]?.remaining;

  /// Uses a key directly, as code running as the app could.
  Future<Uint8List> rawHmac(String alias, List<int> data) async {
    final k = keys[alias];
    if (k == null) throw PlatformException(code: 'gone', message: 'key is gone');
    if (k.remaining != null) {
      if (k.remaining! <= 0) {
        keys.remove(alias);
        throw PlatformException(code: 'gone', message: 'key used up');
      }
      k.remaining = k.remaining! - 1;
    }
    final mac = await Hmac.sha256().calculateMac(data, secretKey: SecretKey(k.bytes));
    return Uint8List.fromList(mac.bytes);
  }

  void _delete(String id) {
    records.remove(id);
    expiries.remove(id);
    meta.remove('hi_$id');
    guards.remove(id);
    keys.removeWhere((a, _) => _idOf(a) == id);
  }

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    final a = (call.arguments as Map?) ?? const {};
    final id = a['id'] as String?;
    switch (call.method) {
      case 'hmac':
        if (!screenLock) {
          for (final k in records.keys.toList()) {
            _delete(k);
          }
          throw PlatformException(code: 'gone', message: 'no screen lock');
        }
        final kind = a['key'] as String? ?? 'legacy';
        final al = alias(id!, kind, (a['gen'] as int?) ?? 0);
        if (keys[al] == null && a['create'] == true) {
          final max = a['maxUses'] as int?;
          keys[al] = FakeKey(linkRandomBytes(32), kind == 'pin' && supportsLimit ? max : null);
        }
        return rawHmac(al, a['data'] as Uint8List);
      case 'keyInfo':
        final k = keys[alias(id!, 'pin', (a['gen'] as int?) ?? 0)];
        if (k == null) return {'exists': false};
        return {
          'exists': true,
          'level': 'tee',
          if (supportsLimit) 'remaining': k.remaining ?? -1,
        };
      case 'guard':
        guards.add(id!);
        return 'ok';
      case 'prune':
        final keep = a['keep'] as int;
        keys.removeWhere((al, _) =>
            _idOf(al) == id && ((al.startsWith('pin_') && al != alias(id!, 'pin', keep)) ||
                (al.startsWith('legacy_') && keep > 0)));
        return null;
      case 'put':
        records[id!] = a['data'] as String;
        expiries[id] = a['expiresAt'] as int?;
        return null;
      case 'get':
        return records[id];
      case 'all':
        return Map<String, String?>.of(records);
      case 'delete':
        _delete(id!);
        return null;
      case 'deleteAll':
        for (final k in {...records.keys, ...keys.keys.map(_idOf).whereType<String>()}) {
          _delete(k);
        }
        return null;
      case 'uptime':
        return elapsed == null ? null : {'elapsed': elapsed, 'boot': boot};
      case 'getMeta':
        return meta[a['key'] as String];
      case 'putMeta':
        final d = a['data'] as String?;
        if (d == null) {
          meta.remove(a['key'] as String);
        } else {
          meta[a['key'] as String] = d;
        }
        return null;
    }
    throw MissingPluginException();
  }
}

/// [FakeKeystore] without a method channel (tests that must not install the
/// Flutter test binding, e.g. because they use a real HttpClient).
class FakeEscrowPlatform implements LinkEscrowPlatform {
  FakeEscrowPlatform(this.ks);
  final FakeKeystore ks;

  Future<Object?> _call(String method, [Map<String, Object?>? args]) async {
    try {
      return await ks.handle(MethodCall(method, args));
    } on PlatformException catch (e) {
      if (e.code == 'gone') throw const LinkEscrowGone();
      rethrow;
    }
  }

  @override
  Future<Uint8List> hmac(String id, Uint8List data,
          {LinkEscrowKey key = LinkEscrowKey.legacy, int gen = 0, bool create = false, int? maxUses}) async =>
      (await _call('hmac',
          {'id': id, 'data': data, 'key': key.name, 'gen': gen, 'create': create, 'maxUses': maxUses}))! as Uint8List;

  @override
  Future<LinkEscrowKeyInfo?> keyInfo(String id, int gen) async {
    final m = (await _call('keyInfo', {'id': id, 'gen': gen}))! as Map;
    return m['exists'] == true ? LinkEscrowKeyInfo(m['level'] as String?, m['remaining'] as int?) : null;
  }

  @override
  Future<bool> guard(String id) async => await _call('guard', {'id': id}) == 'ok';
  @override
  Future<void> prune(String id, int keep) => _call('prune', {'id': id, 'keep': keep});
  @override
  Future<void> put(String id, String data, int? expiresAt) => _call('put', {'id': id, 'data': data, 'expiresAt': expiresAt});
  @override
  Future<String?> get(String id) async => await _call('get', {'id': id}) as String?;
  @override
  Future<Map<String, String?>> all() async => (await _call('all'))! as Map<String, String?>;
  @override
  Future<void> delete(String id) => _call('delete', {'id': id});
  @override
  Future<void> deleteAll() => _call('deleteAll');
  @override
  Future<LinkUptime?> uptime() async {
    final m = await _call('uptime') as Map?;
    return m == null ? null : LinkUptime(m['elapsed'] as int, m['boot'] as int?);
  }

  @override
  Future<String?> getMeta(String key) async => await _call('getMeta', {'key': key}) as String?;
  @override
  Future<void> putMeta(String key, String? data) => _call('putMeta', {'key': key, 'data': data});
}
