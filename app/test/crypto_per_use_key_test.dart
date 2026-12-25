// The database key on Android 11+ (CryptoService + KeyGuard.kt): bound to
// each unlock prompt, moved over from the time-window key with a fallback
// that is kept until the per-use copy has opened once. KeyGuard is faked:
// "wrapping" prefixes a tag, so the test can see which copy was used.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/security/crypto_service.dart';

const _perUseAlias = 'vauleto_db_key_wrapped_v2';
const _timeWindowAlias = 'vauleto_db_key_wrapped_v1';
const _plainAlias = 'keyvault_master_db_key_v1';

final _key = List<int>.generate(32, (i) => i + 1);
const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

List<int> _tag(String t, List<int> b) => [...utf8.encode(t), ...b];
List<int> _untag(String t, List<int> b) {
  expect(utf8.decode(b.sublist(0, t.length)), t, reason: 'opened with the wrong key');
  return b.sublist(t.length);
}

/// The fake KeyGuard. [cancel]: the person backs out of the prompt.
/// [perUseBroken]: the per-use key can't open its copy.
/// [legacyNeedsOwnPrompt]: this phone doesn't count the bound prompt for
/// the time-window key.
class _Guard {
  bool cancel = false;
  bool perUseBroken = false;
  bool legacyNeedsOwnPrompt = false;
  final calls = <String>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (call.method) {
      case 'perUse':
        return true;
      case 'unwrapPerUse':
        if (cancel) throw PlatformException(code: 'auth_canceled');
        if (perUseBroken) throw PlatformException(code: 'key_gone');
        return Uint8List.fromList(_untag('P', args['data']! as Uint8List));
      case 'unwrap':
        return Uint8List.fromList(_untag('T', args['data']! as Uint8List));
      case 'wrapPerUse':
        if (cancel) throw PlatformException(code: 'auth_canceled');
        final legacy = args['legacy'] as Uint8List?;
        if (legacy != null && legacyNeedsOwnPrompt) throw PlatformException(code: 'legacy_needs_auth');
        final key = (args['data'] as Uint8List?) ?? _untag('T', legacy!);
        return {
          'key': Uint8List.fromList(key),
          'perUse': Uint8List.fromList(_tag('P', key)),
          'timeWindow': Uint8List.fromList(legacy ?? _tag('T', key)),
        };
      case 'dropTimeWindowKey':
        return null;
    }
    throw MissingPluginException(call.method);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Guard guard;
  const channel = MethodChannel('com.h4636oh.vauleto/keyguard');

  setUp(() {
    guard = _Guard();
    CryptoService.wipeInMemoryKey();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, guard.handle);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    CryptoService.wipeInMemoryKey();
  });

  Future<String> roundTrip() async => CryptoService.decryptString(await CryptoService.encryptString('hello'));

  test('first run: one prompt makes the per-use copy and a fallback', () async {
    FlutterSecureStorage.setMockInitialValues({});
    expect(await CryptoService.unlockKey(), isTrue);
    expect(guard.calls.where((c) => c == 'wrapPerUse'), hasLength(1));
    expect(await _storage.read(key: _perUseAlias), isNotNull);
    expect(await _storage.read(key: _timeWindowAlias), isNotNull);
    expect(await roundTrip(), 'hello');
  });

  test('next unlock opens the per-use copy, then drops the fallback for good', () async {
    FlutterSecureStorage.setMockInitialValues({
      _perUseAlias: base64.encode(_tag('P', _key)),
      _timeWindowAlias: base64.encode(_tag('T', _key)),
    });
    expect(await CryptoService.unlockKey(), isTrue);
    expect(guard.calls, containsAllInOrder(['unwrapPerUse', 'dropTimeWindowKey']));
    expect(guard.calls, isNot(contains('unwrap')));
    expect(await _storage.read(key: _timeWindowAlias), isNull);
    expect(await _storage.read(key: _perUseAlias), isNotNull);
    expect(await roundTrip(), 'hello');
  });

  test('moving over from the time-window key keeps the same database key', () async {
    FlutterSecureStorage.setMockInitialValues({_timeWindowAlias: base64.encode(_tag('T', _key))});
    expect(await CryptoService.unlockKey(), isTrue);
    expect(guard.calls.where((c) => c == 'wrapPerUse'), hasLength(1));
    final perUse = base64.decode((await _storage.read(key: _perUseAlias))!);
    expect(_untag('P', perUse), _key);
    // The old copy stays until the new one has opened once.
    expect(await _storage.read(key: _timeWindowAlias), isNotNull);
  });

  test('a phone that wants its own prompt for the old key still moves over', () async {
    FlutterSecureStorage.setMockInitialValues({_timeWindowAlias: base64.encode(_tag('T', _key))});
    guard.legacyNeedsOwnPrompt = true;
    expect(await CryptoService.unlockKey(), isTrue);
    expect(guard.calls, containsAllInOrder(['wrapPerUse', 'unwrap', 'wrapPerUse']));
    expect(_untag('P', base64.decode((await _storage.read(key: _perUseAlias))!)), _key);
  });

  test('an unprotected key from before wrapping is moved over and deleted', () async {
    FlutterSecureStorage.setMockInitialValues({_plainAlias: base64.encode(_key)});
    expect(await CryptoService.unlockKey(), isTrue);
    expect(await _storage.read(key: _plainAlias), isNull);
    expect(_untag('P', base64.decode((await _storage.read(key: _perUseAlias))!)), _key);
  });

  test('backing out of the prompt stays locked and changes nothing', () async {
    final stored = {
      _perUseAlias: base64.encode(_tag('P', _key)),
      _timeWindowAlias: base64.encode(_tag('T', _key)),
    };
    FlutterSecureStorage.setMockInitialValues(Map.of(stored));
    guard.cancel = true;
    expect(await CryptoService.unlockKey(), isFalse);
    expect(await _storage.read(key: _timeWindowAlias), stored[_timeWindowAlias]);
    expect(await _storage.read(key: _perUseAlias), stored[_perUseAlias]);
    // The next try prompts again (nothing cached from the failed one).
    guard.cancel = false;
    expect(await CryptoService.unlockKey(), isTrue);
  });

  test('a broken per-use copy is remade from the fallback', () async {
    FlutterSecureStorage.setMockInitialValues({
      _perUseAlias: base64.encode(_tag('P', [9, 9, 9])),
      _timeWindowAlias: base64.encode(_tag('T', _key)),
    });
    guard.perUseBroken = true;
    expect(await CryptoService.unlockKey(), isTrue);
    expect(guard.calls, containsAllInOrder(['unwrapPerUse', 'wrapPerUse']));
    expect(_untag('P', base64.decode((await _storage.read(key: _perUseAlias))!)), _key);
  });

  test('without a fallback, a broken per-use copy is an error, not a new empty vault', () async {
    FlutterSecureStorage.setMockInitialValues({_perUseAlias: base64.encode(_tag('P', _key))});
    guard.perUseBroken = true;
    await expectLater(CryptoService.unlockKey(), throwsA(isA<PlatformException>()));
    expect(guard.calls, isNot(contains('wrapPerUse')));
    expect(await _storage.read(key: _perUseAlias), isNotNull);
  });
}
