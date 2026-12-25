// "Use while locked" escrow (lib/link/link_escrow.dart) against a fake of the
// Android Keystore channel (LinkEscrowStore.kt).
import 'dart:convert';
import 'dart:typed_data';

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

  Future<LinkEscrow> enabled({Duration? lifetime, String pin = '493817'}) async {
    final e = make();
    final level = await e.enable(
        browserId: browser, browserName: name, pin: pin, dbKey: Uint8List.fromList(dbKey), lifetime: lifetime);
    expect(level, 'tee');
    return e;
  }

  Uint8List keyOf(LinkUnlockResult r) => ((r as LinkUnlocked).source as _Source).key;

  test('PIN rules', () {
    expect(linkPinProblem('12345'), isNotNull);
    expect(linkPinProblem('123456'), 'Too easy to guess');
    expect(linkPinProblem('654321'), 'Too easy to guess');
    expect(linkPinProblem('000000'), 'Too easy to guess');
    expect(linkPinProblem(' 49381'), isNotNull);
    expect(linkPinProblem('493817'), isNull);
    expect(linkPinProblem('correct horse'), isNull);
    expect(linkPinStrength('493817'), 0);
    expect(linkPinStrength('49381726'), 1);
    expect(linkPinStrength('Tr0ub4dor&3x'), 2);
  });

  test('wrap and unwrap: right PIN opens the key; nothing secret is stored', () async {
    final e = await enabled();
    expect(e.allows(browser), isTrue);
    expect(e.any, isTrue);
    final stored = ks.records.values.single;
    expect(stored, isNot(contains('493817')));
    expect(stored, isNot(contains(b64uEncode(dbKey))));
    expect(stored, isNot(contains(base64.encode(dbKey))));
    expect(ks.records.keys.single, linkEscrowId(browser));
    expect(ks.records.keys.single, isNot(contains(browser)));

    final r = await e.unlock(browser, name, pin: '493817');
    expect(keyOf(r), dbKey);
    expect((r as LinkUnlocked).ticket, isNull);
    // A fresh instance (app restart) finds it again.
    final again = make();
    await again.load(paired: {browser});
    expect(again.allows(browser), isTrue);
    expect(keyOf(await again.unlock(browser, name, pin: '493817')), dbKey);
  });

  test('the copy needs this phone\'s Keystore key, not just the PIN', () async {
    final e = await enabled();
    ks.wipeKeys(); // e.g. the files copied to another phone
    final r = await e.unlock(browser, name, pin: '493817');
    expect(r, isA<LinkUnlockRefused>());
    expect((r as LinkUnlockRefused).fatal, isTrue);
    expect(e.allows(browser), isFalse);
  });

  test('wrong PINs: counted across restarts, backoff, deleted after 5', () async {
    var e = await enabled();
    for (var i = 1; i <= 4; i++) {
      final r = await e.unlock(browser, name, pin: '111112') as LinkUnlockRefused;
      expect(r.code, 'wrong_pin');
      expect(r.left, 5 - i);
      expect(r.waitMs, linkEscrowBackoff(i).inMilliseconds);
      // Too soon: refused without counting.
      final soon = await e.unlock(browser, name, pin: '493817') as LinkUnlockRefused;
      expect(soon.code, 'try_later');
      expect(soon.left, 5 - i);
      now = now.add(linkEscrowBackoff(i));
      // Restarting the app keeps the count (it lives in the sealed record).
      e = make();
      await e.load(paired: {browser});
      expect(e.attemptsLeft(browser), 5 - i);
    }
    final last = await e.unlock(browser, name, pin: '111112') as LinkUnlockRefused;
    expect(last.code, 'pin_locked');
    expect(last.fatal, isTrue);
    expect(ks.records, isEmpty);
    expect(ks.keys, isEmpty, reason: 'Keystore key deleted too');
    expect(e.allows(browser), isFalse);
    expect(notes.last, contains('turned off'));
    expect((await e.log.all()).first.what, contains('Too many wrong PINs'));
    // Even the right PIN is useless now.
    expect((await e.unlock(browser, name, pin: '493817') as LinkUnlockRefused).code, 'not_enabled');
  });

  test('a right PIN resets the count', () async {
    final e = await enabled();
    await e.unlock(browser, name, pin: '111112');
    now = now.add(const Duration(seconds: 3));
    expect(keyOf(await e.unlock(browser, name, pin: '493817')), dbKey);
    expect(e.attemptsLeft(browser), 5);
  });

  test('the counter cannot be reset by editing the record', () async {
    final e = await enabled();
    await e.unlock(browser, name, pin: '111112');
    final id = ks.records.keys.single;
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

  test('expiry: refused and deleted once expired; Never does not expire', () async {
    final e = await enabled(lifetime: const Duration(days: 1));
    expect(ks.expiries.values.single, now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    now = now.add(const Duration(hours: 23));
    expect(e.allows(browser), isTrue);
    now = now.add(const Duration(hours: 2));
    final r = await e.unlock(browser, name, pin: '493817') as LinkUnlockRefused;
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

  test('records of browsers no longer paired are dropped', () async {
    await enabled();
    final e = make();
    await e.load(paired: {'someone else'});
    expect(e.any, isFalse);
    expect(ks.records, isEmpty);
  });

  test('tickets: issued on request, open the key, capped, revocable', () async {
    final e = await enabled(lifetime: const Duration(days: 7));
    final r = await e.unlock(browser, name, pin: '493817', remember: 86400) as LinkUnlocked;
    final ticket = r.ticket!;
    expect(ticket.length, 32);
    expect(r.ticketExpires, now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    expect(ks.records.values.single, isNot(contains(b64uEncode(ticket))), reason: 'phone keeps no ticket');
    expect(keyOf(await e.unlock(browser, name, ticket: ticket)), dbKey);

    // A random ticket is refused without counting as a PIN attempt.
    final bad = await e.unlock(browser, name, ticket: linkRandomBytes(32)) as LinkUnlockRefused;
    expect(bad.code, 'bad_ticket');
    expect(bad.fatal, isFalse);
    expect(e.attemptsLeft(browser), 5);

    // "Until access expires" is capped at the access's own expiry.
    final r2 = await e.unlock(browser, name, pin: '493817', remember: -1) as LinkUnlocked;
    expect(r2.ticketExpires, r2.accessExpires);

    // Tickets expire.
    now = now.add(const Duration(days: 2));
    expect((await e.unlock(browser, name, ticket: ticket) as LinkUnlockRefused).code, 'bad_ticket');
    expect(keyOf(await e.unlock(browser, name, ticket: r2.ticket)), dbKey);

    // Forget remembered browsers.
    await e.forgetRemembered(browser);
    expect((await e.unlock(browser, name, ticket: r2.ticket) as LinkUnlockRefused).code, 'bad_ticket');

    // A new PIN (turning it on again) invalidates old tickets.
    final r3 = await e.unlock(browser, name, pin: '493817', remember: 3600) as LinkUnlocked;
    await e.enable(browserId: browser, browserName: name, pin: '827364', dbKey: Uint8List.fromList(dbKey));
    expect((await e.unlock(browser, name, ticket: r3.ticket) as LinkUnlockRefused).code, 'bad_ticket');
    expect((await e.unlock(browser, name, pin: '493817') as LinkUnlockRefused).code, 'wrong_pin');

    // Turning it off revokes everything.
    await e.disable(browser, browserName: name);
    expect((await e.unlock(browser, name, ticket: r3.ticket) as LinkUnlockRefused).code, 'not_enabled');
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
