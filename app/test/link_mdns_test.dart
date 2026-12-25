// The phone's mDNS responder (lib/link/link_mdns.dart): packet parsing and
// building, and the responder inside a running LinkServer answering only the
// names of paired browsers.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_mdns.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

import 'link_fixtures.dart';

/// A DNS query for [name] ([type] 1 = A, 28 = AAAA), optionally QU.
Uint8List query(String name, {int type = 1, int id = 0x1234, bool qu = false}) {
  final b = BytesBuilder()
    ..add([id >> 8, id & 0xFF, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final l in name.split('.')) {
    b
      ..addByte(l.length)
      ..add(l.codeUnits);
  }
  b.add([0, type >> 8, type & 0xFF, qu ? 0x80 : 0, 1]);
  return b.takeBytes();
}

/// Answers of a response: (name, type, rdata).
List<(String, int, List<int>)> answers(Uint8List p) {
  final bd = ByteData.sublistView(p);
  final qd = bd.getUint16(4), an = bd.getUint16(6), ar = bd.getUint16(10);
  var o = 12;
  String name() {
    final parts = <String>[];
    while (p[o] != 0) {
      final len = p[o];
      parts.add(String.fromCharCodes(p.sublist(o + 1, o + 1 + len)));
      o += 1 + len;
    }
    o++;
    return parts.join('.');
  }

  for (var i = 0; i < qd; i++) {
    name();
    o += 4;
  }
  final out = <(String, int, List<int>)>[];
  for (var i = 0; i < an + ar; i++) {
    final n = name();
    final type = bd.getUint16(o);
    final len = bd.getUint16(o + 8);
    out.add((n, type, p.sublist(o + 10, o + 10 + len)));
    o += 10 + len;
  }
  return out;
}

/// Sends [packet] from an ephemeral port (a "legacy unicast" querier, like a
/// one-shot resolver) and returns the reply, or null after [wait].
Future<Uint8List?> ask(int port, Uint8List packet, {Duration wait = const Duration(milliseconds: 600)}) async {
  final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final got = Completer<Uint8List?>();
  s.listen((e) {
    final d = s.receive();
    if (d != null && !got.isCompleted) got.complete(d.data);
  });
  s.send(packet, InternetAddress.loopbackIPv4, port);
  final r = await got.future.timeout(wait, onTimeout: () => null);
  s.close();
  return r;
}

void main() {
  test('parses questions, ignores responses and garbage', () {
    final q = parseMdnsQuery(query('0123456789abcdef-x1y2.local', qu: true))!;
    expect(q.id, 0x1234);
    expect(q.questions.single.name, '0123456789abcdef-x1y2.local');
    expect(q.questions.single.unicast, isTrue);
    expect(mdnsLabelOf(q.questions.single), '0123456789abcdef');
    expect(mdnsLabelOf(parseMdnsQuery(query('0123456789ABCDEF.local'))!.questions.single), '0123456789abcdef');
    for (final other in ['vauleto.local', '0123456789abcdef.example.com', 'x.0123456789abcdef.local',
      '0123456789abcde.local', '0123456789abcdef-.local', '0123456789abcdef-x_y.local']) {
      expect(mdnsLabelOf(parseMdnsQuery(query(other))!.questions.single), isNull, reason: other);
    }
    final resp = query('a.local')..[2] = 0x84;
    expect(parseMdnsQuery(resp), isNull);
    expect(parseMdnsQuery(Uint8List.fromList([1, 2, 3])), isNull);
    // A compression loop must not hang.
    final loop = Uint8List.fromList([0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0xC0, 12, 0, 1, 0, 1]);
    expect(parseMdnsQuery(loop), isNull);
  });

  test('answer carries the A record and an NSEC (no AAAA), legacy echoes id', () {
    final q = parseMdnsQuery(query('0123456789abcdef-ab.local'))!;
    final r = buildMdnsResponse(id: 7, questions: q.questions, ipv4: InternetAddress('192.168.1.23'), legacy: true);
    expect(r[0] << 8 | r[1], 7);
    final a = answers(r);
    expect(a.first.$1, '0123456789abcdef-ab.local');
    expect(a.first.$2, 1);
    expect(a.first.$3, [192, 168, 1, 23]);
    expect(a.any((x) => x.$2 == 47), isTrue);
    final m = buildMdnsResponse(id: 7, questions: q.questions, ipv4: InternetAddress('192.168.1.23'), legacy: false);
    expect(m[0] << 8 | m[1], 0, reason: 'multicast responses carry id 0');
  });

  test('picks the address on the querier\'s subnet', () {
    final ours = [InternetAddress('10.0.0.5'), InternetAddress('192.168.43.1')];
    expect(pickAddressFor(InternetAddress('192.168.43.120'), ours)!.address, '192.168.43.1');
    expect(pickAddressFor(InternetAddress('10.0.0.77'), ours)!.address, '10.0.0.5');
  });

  test('LinkServer answers only the names of paired browsers, only while running', () async {
    final store = MemoryPairingStore();
    final secret = linkRandomBytes(32);
    final b = PairedBrowser(id: b64uEncode(linkRandomBytes(32)), secret: b64uEncode(secret), name: 'A', created: 1);
    await store.add(b);
    final locks = <bool>[];
    final server = LinkServer(store: store, identity: MemoryPhoneIdentity())
      ..mdnsPortNumber = 0
      ..mdnsOnLoopback = true
      ..multicastLock = (hold) async => locks.add(hold);
    await server.start(StaticLinkDataSource(sampleEntries()), port: 0, bindAddress: InternetAddress.loopbackIPv4);
    expect(server.mdnsRunning, isTrue);
    expect(locks, [true]);
    final port = server.mdnsBoundPort!;
    final period = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ linkMdnsPeriodSeconds;
    final label = await mdnsLabel(secret, period);
    // Labels of other hours: the neighbours are answered (clock skew), older ones not.
    expect(await ask(port, query('${await mdnsLabel(secret, period + 1)}-ab.local')), isNotNull);
    expect(await ask(port, query('${await mdnsLabel(secret, period - 5)}-ab.local')), isNull);

    final sw = Stopwatch()..start();
    final hit = await ask(port, query('$label-k3j9qz.local'));
    expect(hit, isNotNull);
    expect(answers(hit!).first.$3, [127, 0, 0, 1]);
    // ignore: avoid_print
    print('mDNS answer in ${sw.elapsedMilliseconds} ms');
    expect(answers((await ask(port, query('$label.local', type: 28)))!).single.$2, 47, reason: 'AAAA: NSEC only');

    // Strangers: other labels, names that merely look similar, "vauleto".
    final other = await mdnsLabel(linkRandomBytes(32), period);
    for (final n in ['$other-k3j9qz.local', 'vauleto.local', '$label-k3j9qz.lan', 'x.$label.local']) {
      expect(await ask(port, query(n)), isNull, reason: n);
    }

    // Removed browser: its name goes quiet at once.
    await store.remove(b.id);
    server.pairingsChanged();
    expect(await ask(port, query('$label-zz.local')), isNull);

    await store.add(b);
    server.pairingsChanged();
    expect(await ask(port, query('$label-zz.local')), isNotNull);
    await server.stop();
    expect(server.mdnsRunning, isFalse);
    expect(locks, [true, false]);
    expect(await ask(port, query('$label-zz.local')), isNull, reason: 'nothing answers once the link is off');
  });
}
