// "Use while locked" escrow (lib/link/link_escrow.dart) against a fake of the
// Android Keystore channel (LinkEscrowStore.kt).
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/link/link_server.dart';

import 'link_fake_keystore.dart';

class _Source extends StaticLinkDataSource {
  _Source(this.key) : super(const []);
  final Uint8List key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeKeystore ks;
  late DateTime now;
  late List<String> notes;
  final dbKey = Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 1));
  const browser = 'BROWSER_KEY_b64u_aaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const name = 'Chrome on laptop';
  const pin = 'Kiwi-4938';
  const wrong = 'wrongpin1';
  final id = linkEscrowId(browser);

  LinkEscrow make() => LinkEscrow(
        kdf: const EscrowKdf(memoryKiB: 256, iterations: 1),
        clock: () => now,
        log: LinkAccessLog.memory(),
        sourceFor: _Source.new,
        notify: (t, x) async => notes.add('$t | $x'),
      );

  setUp(() {
    ks = FakeKeystore();
    now = DateTime(2026, 12, 25, 12);
    notes = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannelLinkEscrowPlatform.channel, ks.handle);
  });

  Future<LinkEscrow> enabled({Duration? lifetime, String p = pin}) async {
    final e = make();
    final info = await e.enable(
        browserId: browser, browserName: name, pin: p, dbKey: Uint8List.fromList(dbKey), lifetime: lifetime);
    expect(info.level, 'tee');
    return e;
  }

  Uint8List keyOf(LinkUnlockResult r) => ((r as LinkUnlocked).source as _Source).key;
  String codeOf(LinkUnlockResult r) => (r as LinkUnlockRefused).code;

  /// Wrong PINs through [e], waiting out each delay; the last result.
  Future<LinkUnlockResult> wrongPins(LinkEscrow e, int n) async {
    late LinkUnlockResult r;
    for (var i = 0; i < n; i++) {
      r = await e.unlock(browser, name, pin: wrong);
      now = now.add(const Duration(minutes: 2));
      if (ks.elapsed != null) ks.elapsed = ks.elapsed! + 120000;
    }
    return r;
  }

  test('PIN rules: 8+ characters with a letter, or 10+ digits', () {
    expect(linkPinProblem('493817'), isNotNull, reason: '6 digits no longer enough');
    expect(linkPinProblem('49381726'), isNotNull, reason: '8 digits: need 10');
    expect(linkPinProblem('493817265'), isNotNull);
    expect(linkPinProblem('4938172651'), isNull);
    expect(linkPinProblem('0123456789'), 'Too easy to guess');
    expect(linkPinProblem('9876543210'), 'Too easy to guess');
    expect(linkPinProblem('1111111111'), 'Too easy to guess');
    expect(linkPinProblem('abc1234'), isNotNull, reason: '7 characters');
    expect(linkPinProblem('abcd1234'), isNull);
    expect(linkPinProblem('12345678!'), isNotNull, reason: 'no letter and not digits only');
    expect(linkPinProblem('aaaaaaaa'), 'Too easy to guess');
    expect(linkPinProblem(' abcd1234'), isNotNull);
    expect(linkPinProblem('correct horse'), isNull);
    expect(linkPinProblem('a' * 65), isNotNull);
    expect(linkPinStrength('493817'), 0);
    expect(linkPinStrength('4938172651'), 1);
    expect(linkPinStrength('abcd1234'), 1);
    expect(linkPinStrength('Tr0ub4dor&3x'), 2);
    expect(linkPinStrength('49381726519372'), 2);
  });

  test('a new copy refuses a weak PIN', () async {
    final e = make();
    final key = Uint8List.fromList(dbKey);
    await expectLater(
        e.enable(browserId: browser, browserName: name, pin: '493817', dbKey: key), throwsArgumentError);
    expect(key.every((b) => b == 0), isTrue, reason: 'the key is wiped anyway');
    expect(ks.records, isEmpty);
  });

  test('wrap and unwrap: right PIN opens the key; nothing secret is stored', () async {
    final e = await enabled();
    expect(e.allows(browser), isTrue);
    expect(e.any, isTrue);
    expect(e.browsers.value[browser]!.hardwareLimit, isTrue);
    expect(e.browsers.value[browser]!.weakPin, isFalse);
    final stored = ks.records.values.single;
    expect(stored, isNot(contains(pin)));
    expect(stored, isNot(contains(b64uEncode(dbKey))));
    expect(stored, isNot(contains(base64.encode(dbKey))));
    expect(ks.records.keys.single, id);
    expect(ks.records.keys.single, isNot(contains(browser)));

    final r = await e.unlock(browser, name, pin: pin);
    expect(keyOf(r), dbKey);
    expect((r as LinkUnlocked).ticket, isNull);
    // A fresh instance (app restart) finds it again.
    final again = make();
    await again.load(paired: {browser});
    expect(again.allows(browser), isTrue);
    expect(keyOf(await again.unlock(browser, name, pin: pin)), dbKey);
  });

  test('the copy needs this phone\'s Keystore key, not just the PIN', () async {
    final e = await enabled();
    ks.wipeKeys(); // e.g. the files copied to another phone
    final r = await e.unlock(browser, name, pin: pin);
    expect(r, isA<LinkUnlockRefused>());
    expect((r as LinkUnlockRefused).fatal, isTrue);
    expect(e.allows(browser), isFalse);
  });

  test('wrong PINs: counted across restarts, backoff, deleted after 5', () async {
    var e = await enabled();
    for (var i = 1; i <= 4; i++) {
      final r = await e.unlock(browser, name, pin: wrong) as LinkUnlockRefused;
      expect(r.code, 'wrong_pin');
      expect(r.left, 5 - i);
      expect(r.waitMs, linkEscrowBackoff(i).inMilliseconds);
      // Too soon: refused without counting (and without using the key).
      final left = ks.remaining(id, 1);
      final soon = await e.unlock(browser, name, pin: pin) as LinkUnlockRefused;
      expect(soon.code, 'try_later');
      expect(soon.left, 5 - i);
      expect(ks.remaining(id, 1), left);
      now = now.add(linkEscrowBackoff(i));
      // Restarting the app keeps the count (it lives in the sealed record).
      e = make();
      await e.load(paired: {browser});
      expect(e.attemptsLeft(browser), 5 - i);
    }
    final last = await e.unlock(browser, name, pin: wrong) as LinkUnlockRefused;
    expect(last.code, 'pin_locked');
    expect(last.fatal, isTrue);
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty, reason: 'Keystore keys deleted too');
    expect(e.allows(browser), isFalse);
    expect(notes.last, contains('turned off'));
    expect((await e.log.all()).first.what, contains('Too many wrong PINs'));
    // Even the right PIN is useless now.
    expect(codeOf(await e.unlock(browser, name, pin: pin)), 'not_enabled');
  });

  test('a right PIN resets the count and gives the PIN key a fresh use limit', () async {
    final e = await enabled();
    expect(ks.remaining(id, 1), linkEscrowPinKeyUses - 1, reason: 'one use to seal');
    await e.unlock(browser, name, pin: wrong);
    expect(ks.remaining(id, 1), linkEscrowPinKeyUses - 2);
    now = now.add(const Duration(seconds: 3));
    expect(keyOf(await e.unlock(browser, name, pin: pin)), dbKey);
    expect(e.attemptsLeft(browser), 5);
    expect(ks.keys.containsKey(FakeKeystore.alias(id, 'pin', 1)), isFalse, reason: 'old PIN key deleted');
    expect(ks.remaining(id, 2), linkEscrowPinKeyUses - 1);
    // And again.
    expect(keyOf(await e.unlock(browser, name, pin: pin)), dbKey);
    expect(ks.remaining(id, 3), linkEscrowPinKeyUses - 1);
  });

  test('the counter cannot be reset by editing the record', () async {
    final e = await enabled();
    await e.unlock(browser, name, pin: wrong);
    final outer = jsonDecode(ks.records[id]!) as Map;
    final body = jsonDecode(outer['body'] as String) as Map;
    expect(body['fail'], 1);
    body['fail'] = 0;
    ks.records[id] = jsonEncode({'body': jsonEncode(body), 'mac': outer['mac']});
    final fresh = make();
    await fresh.load(paired: {browser});
    expect(fresh.allows(browser), isFalse, reason: 'a record whose MAC fails is deleted');
    expect(ks.records, isEmpty);
  });

  test('rollback: an older record is refused', () async {
    final e = await enabled();
    final before = ks.snapshot();
    await wrongPins(e, 2);
    // Only the record file restored (the high-water mark is kept apart).
    ks.restore(before, withMeta: false);
    final fresh = make();
    await fresh.load(paired: {browser});
    expect(fresh.allows(browser), isFalse);
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty);
    expect((await fresh.log.all()).first.what, contains('older copy'));
  });

  test('rollback of all app files: the Keystore use count still ends it after 5', () async {
    var e = await enabled();
    final before = ks.snapshot();
    expect(codeOf(await wrongPins(e, 3)), 'wrong_pin');
    // Everything the app stores back as it was: count 0, sequence matching.
    ks.restore(before);
    e = make();
    await e.load(paired: {browser});
    expect(e.attemptsLeft(browser), 2, reason: 'the used tries are read back from the Keystore');
    expect(codeOf(await wrongPins(e, 1)), 'wrong_pin');
    expect(codeOf(await wrongPins(e, 1)), 'pin_locked');
    expect(ks.records, isEmpty);
  });

  test('code running as the app cannot get more than 5 tries out of the PIN key', () async {
    final e = await enabled();
    final alias = FakeKeystore.alias(id, 'pin', 1);
    for (var i = 0; i < linkEscrowMaxFailures; i++) {
      await ks.rawHmac(alias, [i]); // guesses straight at the Keystore, no Dart counter
    }
    await expectLater(ks.rawHmac(alias, [9]), throwsA(isA<PlatformException>()));
    // The real PIN now finds the copy dead.
    final r = await e.unlock(browser, name, pin: pin) as LinkUnlockRefused;
    expect(r.fatal, isTrue);
    expect(ks.records, isEmpty);
  });

  test('a restored record of an earlier PIN key generation is useless', () async {
    final e = await enabled();
    final before = ks.snapshot();
    expect(keyOf(await e.unlock(browser, name, pin: pin)), dbKey); // rotates to generation 2
    ks.restore(before); // record and meta naming generation 1
    final fresh = make();
    await fresh.load(paired: {browser});
    expect(fresh.allows(browser), isFalse, reason: 'its PIN key was deleted');
    expect(codeOf(await fresh.unlock(browser, name, pin: pin)), 'not_enabled');
  });

  test('phones without a use limit (Android 11 or older) still count in software', () async {
    ks.supportsLimit = false;
    final e = await enabled();
    expect(e.browsers.value[browser]!.hardwareLimit, isFalse);
    expect(keyOf(await e.unlock(browser, name, pin: pin)), dbKey);
    expect(codeOf(await wrongPins(e, 5)), 'pin_locked');
    expect(ks.records, isEmpty);
  });

  test('removing the screen lock deletes the copies', () async {
    final e = await enabled();
    ks.screenLock = false;
    expect(codeOf(await e.unlock(browser, name, pin: pin)), 'not_enabled');
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty);
  });

  test('expiry: refused and deleted once expired; Never does not expire', () async {
    final e = await enabled(lifetime: const Duration(days: 1));
    expect(ks.expiries.values.single, now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    now = now.add(const Duration(hours: 23));
    expect(e.allows(browser), isTrue);
    now = now.add(const Duration(hours: 2));
    final r = await e.unlock(browser, name, pin: pin) as LinkUnlockRefused;
    expect(r.code, 'expired');
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty);

    final never = await enabled();
    expect(ks.expiries.values.single, isNull);
    now = now.add(const Duration(days: 3650));
    expect(never.allows(browser), isTrue);
    // load() drops expired records (the app was not running at expiry).
    await enabled(lifetime: const Duration(days: 7));
    now = now.add(const Duration(days: 8));
    final later = make();
    await later.load(paired: {browser});
    expect(later.any, isFalse);
    expect(ks.records, isEmpty);
  });

  group('the clock cannot be set back', () {
    test('trusted time', () {
      expect(linkTrustedNow(wall: 1000), 1000);
      // Same boot: last + uptime since, even with the clock set back.
      expect(linkTrustedNow(wall: 500, up: const LinkUptime(9000, 1), lastTrusted: 1000, lastElapsed: 4000, lastBoot: 1),
          6000);
      // A clock ahead wins.
      expect(linkTrustedNow(wall: 99999, up: const LinkUptime(9000, 1), lastTrusted: 1000, lastElapsed: 4000, lastBoot: 1),
          99999);
      // After a reboot: at least the time since that boot.
      expect(linkTrustedNow(wall: 500, up: const LinkUptime(300, 2), lastTrusted: 1000, lastElapsed: 4000, lastBoot: 1),
          1300);
      expect(linkTrustedNow(wall: 500, up: const LinkUptime(300, null), lastTrusted: 1000, lastElapsed: 4000), 1300);
      // No uptime: never below the last reading.
      expect(linkTrustedNow(wall: 500, lastTrusted: 1000), 1000);
    });

    test('expiry', () async {
      ks.elapsed = 1000;
      final e = await enabled(lifetime: const Duration(days: 1));
      ks.elapsed = ks.elapsed! + const Duration(days: 2).inMilliseconds;
      now = now.subtract(const Duration(hours: 1)); // set back
      expect(codeOf(await e.unlock(browser, name, pin: pin)), 'expired');
    });

    test('expiry across a reboot', () async {
      ks.elapsed = 1000;
      final e = await enabled(lifetime: const Duration(days: 1));
      ks.boot = 2;
      ks.elapsed = const Duration(days: 2).inMilliseconds;
      now = now.subtract(const Duration(days: 30));
      expect(codeOf(await e.unlock(browser, name, pin: pin)), 'expired');
    });

    test('backoff counts uptime, not the clock', () async {
      ks.elapsed = 1000;
      final e = await enabled();
      await e.unlock(browser, name, pin: wrong);
      now = now.add(const Duration(hours: 1)); // set forward
      final soon = await e.unlock(browser, name, pin: pin) as LinkUnlockRefused;
      expect(soon.code, 'try_later');
      expect(soon.waitMs, linkEscrowBackoff(1).inMilliseconds);
      ks.elapsed = ks.elapsed! + linkEscrowBackoff(1).inMilliseconds;
      expect(keyOf(await e.unlock(browser, name, pin: pin)), dbKey);
    });
  });

  test('copies made before: weak PINs keep working, are flagged, and move to the new keys', () async {
    // A version 1 record as older releases wrote it: one unlimited key for
    // the PIN, the MAC and tickets; a 6-digit PIN.
    const oldPin = '493817';
    final legacy = Uint8List.fromList(List<int>.generate(32, (i) => 200 - i));
    ks.keys[FakeKeystore.alias(id, 'legacy', 0)] = FakeKey(legacy, null);
    final salt = linkRandomBytes(32);
    final a = await (await Argon2id(memory: 256, iterations: 1, parallelism: 1, hashLength: 32)
            .deriveKeyFromPassword(password: oldPin, nonce: salt))
        .extractBytes();
    Future<List<int>> mac(List<int> d) async => (await Hmac.sha256().calculateMac(d, secretKey: SecretKey(legacy))).bytes;
    final h = await mac([...utf8.encode('vauleto-link pin v1'), ...a]);
    final aad = [...utf8.encode('vauleto-link escrow v1'), ...utf8.encode(browser)];
    final kek = await (await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
            .deriveKey(secretKey: SecretKey([...h, ...a]), nonce: salt, info: aad))
        .extractBytes();
    final aes = AesGcm.with256bits();
    final copy = (await aes.encrypt(dbKey, secretKey: SecretKey(kek), nonce: aes.newNonce(), aad: aad)).concatenation();
    final body = jsonEncode({
      'v': 1,
      'id': browser,
      'at': now.millisecondsSinceEpoch,
      'exp': null,
      'salt': b64uEncode(salt),
      'copy': b64uEncode(copy),
      'kdf': const EscrowKdf(memoryKiB: 256, iterations: 1).toJson(),
      'fail': 0,
      'last': null,
      'tickets': [],
    });
    ks.records[id] = jsonEncode({
      'body': body,
      'mac': b64uEncode(await mac(utf8.encode('vauleto-link record v1\u0000$body'))),
    });

    final e = make();
    await e.load(paired: {browser});
    final info = e.browsers.value[browser]!;
    expect(info.weakPin, isNull, reason: 'not known until the PIN is typed');
    expect(info.hardwareLimit, isFalse);
    expect(keyOf(await e.unlock(browser, name, pin: oldPin)), dbKey);
    final after = e.browsers.value[browser]!;
    expect(after.weakPin, isTrue);
    expect(after.hardwareLimit, isTrue);
    expect(ks.keys.containsKey(FakeKeystore.alias(id, 'legacy', 0)), isFalse, reason: 'legacy key deleted');
    expect(ks.remaining(id, 1), linkEscrowPinKeyUses - 1);
    // Still opens, now through the use-limited key.
    final again = make();
    await again.load(paired: {browser});
    expect(keyOf(await again.unlock(browser, name, pin: oldPin, remember: 60)), dbKey);
  });

  test('records of browsers no longer paired are dropped', () async {
    await enabled();
    final e = make();
    await e.load(paired: {'someone else'});
    expect(e.any, isFalse);
    expect(ks.records, isEmpty);
  });

  test('tickets: issued on request, open the key, capped, revocable', () async {
    final e = await enabled(lifetime: const Duration(days: 7));
    final r = await e.unlock(browser, name, pin: pin, remember: 86400) as LinkUnlocked;
    final ticket = r.ticket!;
    expect(ticket.length, 32);
    expect(r.ticketExpires, now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    expect(ks.records.values.single, isNot(contains(b64uEncode(ticket))), reason: 'phone keeps no ticket');
    final pinUses = ks.remaining(id, 2);
    expect(keyOf(await e.unlock(browser, name, ticket: ticket)), dbKey);
    expect(ks.remaining(id, 2), pinUses, reason: 'tickets do not use up PIN tries');

    // A random ticket is refused without counting as a PIN attempt.
    final bad = await e.unlock(browser, name, ticket: linkRandomBytes(32)) as LinkUnlockRefused;
    expect(bad.code, 'bad_ticket');
    expect(bad.fatal, isFalse);
    expect(e.attemptsLeft(browser), 5);

    // "Until access expires" is capped at the access's own expiry.
    final r2 = await e.unlock(browser, name, pin: pin, remember: -1) as LinkUnlocked;
    expect(r2.ticketExpires, r2.accessExpires);

    // Tickets expire.
    now = now.add(const Duration(days: 2));
    expect(codeOf(await e.unlock(browser, name, ticket: ticket)), 'bad_ticket');
    expect(keyOf(await e.unlock(browser, name, ticket: r2.ticket)), dbKey);

    // Forget remembered browsers.
    await e.forgetRemembered(browser);
    expect(codeOf(await e.unlock(browser, name, ticket: r2.ticket)), 'bad_ticket');

    // A new PIN (turning it on again) invalidates old tickets.
    final r3 = await e.unlock(browser, name, pin: pin, remember: 3600) as LinkUnlocked;
    await e.enable(browserId: browser, browserName: name, pin: 'Other-8273', dbKey: Uint8List.fromList(dbKey));
    expect(codeOf(await e.unlock(browser, name, ticket: r3.ticket)), 'bad_ticket');
    expect(codeOf(await e.unlock(browser, name, pin: pin)), 'wrong_pin');

    // Turning it off revokes everything.
    await e.disable(browser, browserName: name);
    expect(codeOf(await e.unlock(browser, name, ticket: r3.ticket)), 'not_enabled');
    expect(ks.keys, isEmpty);
  });

  test('disableAll and the access log', () async {
    final e = await enabled();
    e.accessed(browser, name, 'Passport › Number');
    await Future<void>.delayed(Duration.zero);
    expect(notes.last, 'Chrome on laptop used Passport › Number | While Vauleto was locked');
    await e.disableAll();
    expect(e.any, isFalse);
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty);
    final log = await e.log.all();
    expect(log.map((x) => x.what), containsAll(['Passport › Number', 'Use while locked turned on']));
  });

  test('transcript binding differs per session', () async {
    final k = LinkSessionKeys(linkRandomBytes(32), linkRandomBytes(32), linkRandomBytes(32), linkRandomBytes(32));
    final a = await unlockBinding(k, utf8.encode('transcript one'));
    final b = await unlockBinding(k, utf8.encode('transcript two'));
    expect(a.length, 32);
    expect(constantTimeEquals(a, b), isFalse);
    expect(await unlockBinding(k, utf8.encode('transcript one')), a);
  });
}
