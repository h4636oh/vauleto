// A fake of the Android Keystore channel behind "Use while locked"
// (LinkEscrowStore.kt), for lib/link/link_escrow.dart tests.

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_escrow.dart';

/// The Kotlin side in memory: one random HMAC key per id (never readable
/// from Dart), records by id. [wipeKeys] simulates a different phone.
class FakeKeystore {
  final keys = <String, Uint8List>{};
  final records = <String, String>{};
  final expiries = <String, int?>{};
  final calls = <String>[];

  void wipeKeys() => keys.clear();

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    final a = (call.arguments as Map?) ?? const {};
    final id = a['id'] as String?;
    switch (call.method) {
      case 'hmac':
        var k = keys[id];
        if (k == null) {
          if (a['create'] != true) throw PlatformException(code: 'gone', message: 'key is gone');
          k = keys[id!] = linkRandomBytes(32);
        }
        final mac = await Hmac.sha256().calculateMac(a['data'] as Uint8List, secretKey: SecretKey(k));
        return Uint8List.fromList(mac.bytes);
      case 'keyInfo':
        return keys.containsKey(id) ? {'exists': true, 'level': 'tee'} : {'exists': false};
      case 'put':
        records[id!] = a['data'] as String;
        expiries[id] = a['expiresAt'] as int?;
        return null;
      case 'get':
        return records[id];
      case 'all':
        return Map<String, String?>.of(records);
      case 'delete':
        records.remove(id);
        expiries.remove(id);
        keys.remove(id);
        return null;
      case 'deleteAll':
        records.clear();
        expiries.clear();
        keys.clear();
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
  Future<Uint8List> hmac(String id, Uint8List data, {bool create = false}) async =>
      (await _call('hmac', {'id': id, 'data': data, 'create': create}))! as Uint8List;
  @override
  Future<String?> keyLevel(String id) async {
    final m = (await _call('keyInfo', {'id': id}))! as Map;
    return m['exists'] == true ? m['level'] as String? : null;
  }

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
}
