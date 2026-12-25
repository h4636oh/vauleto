import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';

import 'link_fixtures.dart';

Uint8List seq(int n, int start) => Uint8List.fromList(List.generate(n, (i) => (i + start) & 255));
Uint8List hex(String h) =>
    Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
String toHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('cross-implementation vectors (computed by extension/src/protocol.js)', () {
    final t = buildTranscript(
      extLong: seq(32, 10),
      extEph: seq(32, 20),
      extNonce: seq(32, 30),
      phoneStatic: seq(32, 60),
      phoneEph: seq(32, 40),
      phoneNonce: seq(32, 50),
    );

    test('HKDF session keys and confirmations', () async {
      final k = await deriveSessionKeys(seq(32, 1), seq(32, 100), seq(32, 150), seq(32, 200), t);
      expect(toHex(k.e2p), 'd3b75b9b0263b55101453aab0ded3ea7e1e9de7f2a646cc3193b70b640061e25');
      expect(toHex(k.p2e), 'cd47b670f24214446afb10863a5a21b8deb818e859ed211fc026b2680f249acc');
      expect(toHex(k.macExt), '154b7a662eaae43cbaaa70ca418fd41f7f5d0e6ddddfa51c558e3fc37b2d096f');
      expect(toHex(k.macPhone), '3c8b7900b600c0b80541d5060dc2e28a2eda9514708590d023eee06cb10155be');
      expect(toHex(await confirmExt(k, t)), '9280820b6ff18e13886743c384bf9f9091449916168b41af6fdf58347a81cd92');
      expect(toHex(await confirmPhone(k, t)), '740ca9bbcaaeaffb65a417374a0d7667cafcff86eb772fce96772fe48f6cc052');
    });

    test('frame produced by the extension opens on the phone', () async {
      final k = await deriveSessionKeys(seq(32, 1), seq(32, 100), seq(32, 150), seq(32, 200), t);
      final phone = FrameCipher(sendKey: k.p2e, recvKey: k.e2p);
      final frame = hex('00000000000000005424dde13a9b0b17881d68fe6fe53c169af231c65de87b90e2cbdca7f667cda681a2c21dfb098a');
      expect(await phone.open(frame), {'type': 'ping', 'rid': 1});
      // And the phone's own seal with the extension's key reproduces it.
      final ext = FrameCipher(sendKey: k.e2p, recvKey: k.p2e);
      expect(toHex(await ext.sealBytes(utf8.encode('{"type":"ping","rid":1}'))), toHex(frame));
    });

    test('discovery tag, mDNS label and probe proof', () async {
      expect(b64uEncode(await probeTag(seq(32, 200), seq(16, 0), 1700000000)), 'tgi3jLlqOnTAdEHBXnBuWg');
      expect(await mdnsLabel(seq(32, 200), 472222), '784c4bcadeafcee2');
      expect(toHex(await probeProof(seq(32, 200), seq(16, 0))),
          'f4ab768dd39bd604bf91762b954b900106231c7c1698f796b5cfb73031a8e590');
    });

    test('X25519 matches RFC 7748', () async {
      final alice = await X25519().newKeyPairFromSeed(
          hex('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a'));
      final shared = await x25519(alice, hex('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f'));
      expect(toHex(shared), '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742');
    });

    test('low-order public key is rejected', () async {
      final kp = await newX25519KeyPair();
      expect(() => x25519(kp, Uint8List(32)), throwsA(isA<LinkProtocolException>()));
    });
  });

  group('handshake', () {
    test('both sides derive the same keys; wrong secret or static key gives different keys', () async {
      final extLong = await newX25519KeyPair();
      final extEph = await newX25519KeyPair();
      final phoneEph = await newX25519KeyPair();
      final phoneStatic = await MemoryPhoneIdentity().keyFor('browser');
      final ps = await x25519PublicBytes(phoneStatic);
      final secret = linkRandomBytes(32);
      final nE = linkRandomBytes(32), nP = linkRandomBytes(32);
      final t = buildTranscript(
        extLong: await x25519PublicBytes(extLong),
        extEph: await x25519PublicBytes(extEph),
        extNonce: nE,
        phoneStatic: ps,
        phoneEph: await x25519PublicBytes(phoneEph),
        phoneNonce: nP,
      );
      final pe = await x25519PublicBytes(phoneEph);
      final extKeys =
          await deriveSessionKeys(await x25519(extEph, pe), await x25519(extLong, pe), await x25519(extEph, ps), secret, t);
      final phoneDh3 = await x25519(phoneStatic, await x25519PublicBytes(extEph));
      final phoneKeys = await deriveSessionKeys(
        await x25519(phoneEph, await x25519PublicBytes(extEph)),
        await x25519(phoneEph, await x25519PublicBytes(extLong)),
        phoneDh3,
        secret,
        t,
      );
      expect(phoneKeys.e2p, extKeys.e2p);
      expect(phoneKeys.p2e, extKeys.p2e);
      expect(await confirmExt(phoneKeys, t), await confirmExt(extKeys, t));
      expect(phoneKeys.e2p, isNot(phoneKeys.p2e));

      final wrong = await deriveSessionKeys(
        await x25519(phoneEph, await x25519PublicBytes(extEph)),
        await x25519(phoneEph, await x25519PublicBytes(extLong)),
        phoneDh3,
        linkRandomBytes(32),
        t,
      );
      expect(constantTimeEquals(await confirmExt(wrong, t), await confirmExt(extKeys, t)), isFalse);
      // A different transcript (e.g. swapped nonce) changes everything.
      final t2 = Uint8List.fromList(t)..[t.length - 1] ^= 1;
      final other = await deriveSessionKeys(
        await x25519(phoneEph, await x25519PublicBytes(extEph)),
        await x25519(phoneEph, await x25519PublicBytes(extLong)),
        phoneDh3,
        secret,
        t2,
      );
      expect(other.e2p, isNot(extKeys.e2p));
      // An impostor with the secret but another static key cannot match.
      final impostor = await MemoryPhoneIdentity().keyFor('browser');
      final fake = await deriveSessionKeys(
        await x25519(phoneEph, await x25519PublicBytes(extEph)),
        await x25519(phoneEph, await x25519PublicBytes(extLong)),
        await x25519(impostor, await x25519PublicBytes(extEph)),
        secret,
        t,
      );
      expect(constantTimeEquals(await confirmPhone(fake, t), await confirmPhone(extKeys, t)), isFalse);
    });

    test('phone identity: stable per browser, different across browsers', () async {
      final id = MemoryPhoneIdentity();
      final a1 = await x25519PublicBytes(await id.keyFor('a'));
      final a2 = await x25519PublicBytes(await MemoryPhoneIdentity(await id.masterSecret()).keyFor('a'));
      final b = await x25519PublicBytes(await id.keyFor('b'));
      expect(a1, a2);
      expect(a1, isNot(b));
    });
  });

  group('framing', () {
    late FrameCipher ext;
    late FrameCipher phone;
    setUp(() {
      final a = linkRandomBytes(32), b = linkRandomBytes(32);
      ext = FrameCipher(sendKey: a, recvKey: b);
      phone = FrameCipher(sendKey: b, recvKey: a);
    });

    test('round trip in both directions', () async {
      for (var i = 0; i < 3; i++) {
        expect(await phone.open(await ext.seal({'type': 'get', 'rid': i})), {'type': 'get', 'rid': i});
        expect(await ext.open(await phone.seal({'type': 'value', 'value': 'x$i'})),
            {'type': 'value', 'value': 'x$i'});
      }
    });

    test('replayed frame is rejected', () async {
      final f = await ext.seal({'type': 'ping', 'rid': 1});
      await phone.open(f);
      expect(() => phone.open(f), throwsA(isA<LinkProtocolException>().having((e) => e.code, 'code', 'replay')));
    });

    test('out-of-order and dropped frames are rejected', () async {
      final f0 = await ext.seal({'type': 'ping', 'rid': 1});
      final f1 = await ext.seal({'type': 'ping', 'rid': 2});
      expect(() => phone.open(f1), throwsA(isA<LinkProtocolException>()));
      expect(await phone.open(f0), {'type': 'ping', 'rid': 1});
      expect(await phone.open(f1), {'type': 'ping', 'rid': 2});
    });

    test('counter rewritten in the header fails authentication', () async {
      await phone.open(await ext.seal({'type': 'ping', 'rid': 1}));
      final f = await ext.seal({'type': 'ping', 'rid': 2});
      // Pretend frame 1 is frame 1 but taken from a frame encrypted as 0:
      final a = linkRandomBytes(32);
      final forged = await FrameCipher(sendKey: a, recvKey: a).seal({'type': 'ping', 'rid': 9});
      forged.setRange(0, 8, f.sublist(0, 8));
      expect(() => phone.open(forged), throwsA(isA<LinkProtocolException>()));
      expect(await phone.open(f), {'type': 'ping', 'rid': 2}); // state not advanced by the failure
    });

    test('tampered ciphertext and own-direction frames are rejected', () async {
      final f = await ext.seal({'type': 'ping', 'rid': 1});
      final bad = Uint8List.fromList(f)..[12] ^= 0x01;
      expect(() => phone.open(bad), throwsA(isA<LinkProtocolException>()));
      // A frame the phone itself sent cannot be reflected back to it.
      final mine = await phone.seal({'type': 'ping', 'rid': 5});
      expect(() => phone.open(mine), throwsA(isA<LinkProtocolException>()));
      expect(() => phone.open(Uint8List(10)), throwsA(isA<LinkProtocolException>()));
    });

    test('non-object plaintext is rejected', () async {
      expect(() async => phone.open(await ext.sealBytes(utf8.encode('[1,2]'))), throwsA(isA<LinkProtocolException>()));
    });
  });

  group('pairing code', () {
    final pub = b64uEncode(seq(32, 1)), sec = b64uEncode(seq(32, 2));
    test('parses the extension QR text', () {
      final c = LinkPairingCode.tryParse('vauleto-pair:2:$pub:$sec:Firefox%20on%20Linux')!;
      expect(c.name, 'Firefox on Linux');
      expect(c.extPub, seq(32, 1));
      expect(c.secret, seq(32, 2));
      expect(c.id, pub);
    });
    test('rejects malformed codes', () {
      for (final s in [
        null,
        '',
        'https://example.com',
        'vauleto-pair:1:$pub:$sec:x',
        'vauleto-pair:3:$pub:$sec:x',
        'vauleto-pair:2:$pub:$sec',
        'vauleto-pair:2:${pub}A:$sec:x',
        'vauleto-pair:2:$pub:${b64uEncode(seq(16, 0))}:x',
        'vauleto-pair:2:$pub=:$sec:x',
        'vauleto-pair:2:$pub:$sec:%E0%A4%A',
      ]) {
        expect(LinkPairingCode.tryParse(s), isNull, reason: '$s');
      }
      expect(LinkPairingCode.isOutdated('vauleto-pair:1:$pub:$sec:x'), isTrue);
      expect(LinkPairingCode.isOutdated('vauleto-pair:2:$pub:$sec:x'), isFalse);
    });
    test('a scanned browser asks before connecting (after its first connection)', () {
      final b = PairedBrowser.fromCode(LinkPairingCode.tryParse('vauleto-pair:2:$pub:$sec:x')!);
      expect(b.ask, isTrue);
      expect(b.justPaired, isTrue);
      expect(b.copyWith(lastUsed: 1).justPaired, isFalse);
      expect(b.v, linkProtocolVersion);
      final old = PairedBrowser.tryFromJson({'id': 'x', 'secret': sec, 'name': 'n', 'created': 1})!;
      expect(old.outdated, isTrue);
      expect(PairedBrowser.tryFromJson(b.toJson())!.outdated, isFalse);
    });
    test('cleans and limits the name', () {
      final long = Uri.encodeComponent('A\u0007${'b' * 60}');
      expect(LinkPairingCode.tryParse('vauleto-pair:2:$pub:$sec:$long')!.name, 'A${'b' * 39}');
      expect(LinkPairingCode.tryParse('vauleto-pair:2:$pub:$sec:')!.name, 'Browser');
    });
    test('store replaces re-pairs and caps the list', () async {
      final store = MemoryPairingStore();
      for (var i = 0; i < 12; i++) {
        await store.add(PairedBrowser(id: 'k$i', secret: sec, name: 'B$i', created: i));
      }
      expect((await store.all()).length, PairingStore.maxPaired);
      expect(await store.find('k0'), isNull);
      await store.add(PairedBrowser(id: 'k11', secret: sec, name: 'New', created: 99));
      expect((await store.find('k11'))!.name, 'New');
      await store.remove('k11');
      expect(await store.find('k11'), isNull);
    });
  });

  group('documents listed to the browser', () {
    test('no values, stable paths, primary field', () {
      final docs = [for (final e in sampleEntries()) linkDocOf(e)];
      final json = jsonEncode([for (final d in docs) d.toJson()]);
      expect(json, isNot(contains('P1234567')));
      expect(json, isNot(contains('hunter2')));
      expect(docs.first.primary, 'Passport > Number');
      expect(docs[1].fields.single.label, 'Wi-Fi');
      final v = linkValueOf(sampleEntries().first, 'Passport > Emails [2]')!;
      expect(v.label, 'Emails [2]');
      expect(v.value, 'b@example.com');
      expect(linkValueOf(sampleEntries().first, 'nope'), isNull);
    });

    test('vault source waits for lazily decrypted scans, else reads them from the database', () async {
      final full = sampleEntries().first;
      final pending = full.copyWith(attachments: const [], attachmentsLoaded: false);
      var state = VaultState(entries: [pending], isAppUnlocked: true);
      final dbReads = <String>[];
      final src = VaultLinkDataSource(
        () => state,
        attachmentsReady: () async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          state = VaultState(entries: [full], isAppUnlocked: true); // decrypted meanwhile
        },
        loadAttachments: (id) async {
          dbReads.add(id);
          return full.attachments;
        },
      );
      final docs = await src.listDocs();
      expect(docs.single.files.length, 2);
      expect(docs.single.filesPending, isFalse);

      state = VaultState(entries: [pending], isAppUnlocked: true);
      expect((await src.file('doc-passport', 'att-pdf'))!.bytes, samplePdf);
      expect(dbReads, ['doc-passport']);
      state = const VaultState(entries: []);
      expect(await src.file('doc-passport', 'att-pdf'), isNull); // locked
    });

    test('attachments: metadata without bytes, exact sizes, safe names', () async {
      final entries = sampleEntries();
      final passport = linkDocOf(entries.first);
      expect(passport.files.map((f) => (f.id, f.name, f.kind, f.mime, f.size)).toList(), [
        ('att-photo', 'Passport 1.jpg', 'image', 'image/jpeg', samplePhotoJpeg.length),
        ('att-pdf', 'Passport scan.pdf', 'pdf', 'application/pdf', samplePdf.length),
      ]);
      expect(jsonEncode(passport.toJson()).length, lessThan(2000));
      final src = StaticLinkDataSource(entries);
      expect((await src.file('doc-archive', 'att-big'))!.bytes, sampleBigPdf);
      expect(await src.fileSize('doc-archive', 'att-huge'), sampleHugeFile.length);
      expect(await src.file('doc-passport', 'nope'), isNull);
      final odd = VaultEntry(id: 'x', rootKey: 'a/b:c', payload: const ScalarNode(''), createdAt: 0, updatedAt: 0);
      final raw = VaultAttachment(id: 'r', dataBase64: base64Encode([1, 2, 3, 4]), name: '../evil\u0000', createdAt: 0);
      expect(attachmentFileName(odd, raw, 0, 1), '.._evil_.jpg');
      expect(attachmentSize(raw), 4);
      expect(attachmentFileName(odd, VaultAttachment(id: 'r', dataBase64: 'AA==', createdAt: 0), 0, 1), 'a_b_c.jpg');
    });
  });
}
