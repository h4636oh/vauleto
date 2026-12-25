// Starts the real LinkServer and drives it with the browser extension's own
// protocol module (extension/test/e2e.mjs, run with Node).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Sha256;

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

import 'link_fake_keystore.dart';
import 'link_fixtures.dart';

/// Lets the driven script lock and unlock the vault (LOCK / UNLOCK) and turn
/// on "Use while locked" (`ENABLE id pin`).
class _Vault {
  _Vault(this.source, this.escrow, this.host, this.port);
  final StaticLinkDataSource source;
  final LinkEscrow escrow;
  final InternetAddress host;
  final int port;
}

/// Runs `node <args>` and answers its stdio line protocol (see e2e.mjs).
Future<(int, String)> _drive(LinkServer server, MemoryPairingStore store, List<String> args, {_Vault? vault}) async {
  final proc = await Process.start('node', args);
  final out = StringBuffer();
  final stderrDone = proc.stderr.transform(utf8.decoder).forEach(out.write);
  final lines = proc.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .timeout(const Duration(seconds: 120));
  // `await for` handles one line at a time (pairings must be stored in order).
  await for (final line in lines) {
    out.writeln(line);
    if (line.startsWith('PAIR ')) {
      final code = LinkPairingCode.tryParse(line.substring(5));
      expect(code, isNotNull, reason: 'QR text parses: $line');
      await store.add(PairedBrowser.fromCode(code!));
      server.pairingsChanged(); // as the link screen does after pairing
    } else if (line.startsWith('ASK ')) {
      await store.setAsk(line.substring(4), true);
      server.pairingsChanged();
    } else if (line == 'PAIRS_DONE') {
      proc.stdin.writeln('GO');
    } else if (line == 'WAITPUSH') {
      final pushed = await server.pushValue('OTP', '424242');
      proc.stdin.writeln(pushed ? 'PUSHED' : 'NOT_CONNECTED');
    } else if (vault != null && line == 'LOCK') {
      vault.source.isAvailable = false;
      await server.vaultLocked();
      proc.stdin.writeln('LOCKED ${server.isRunning ? 1 : 0}');
    } else if (vault != null && line == 'UNLOCK') {
      vault.source.isAvailable = true;
      if (!server.isRunning) await server.start(vault.source, port: vault.port, bindAddress: vault.host);
      proc.stdin.writeln('UNLOCKED');
    } else if (vault != null && line.startsWith('ENABLE ')) {
      final p = line.split(' ');
      await vault.escrow.enable(
          browserId: p[1], browserName: 'Chrome', pin: p[2], dbKey: Uint8List.fromList(List.filled(32, 7)));
      proc.stdin.writeln('ENABLED');
    } else if (line == 'WAITPUSHFILE') {
      final pushed = await server.pushFile(name: 'Pushed.jpg', mime: 'image/jpeg', bytes: samplePhotoJpeg);
      proc.stdin.writeln(pushed ? 'PUSHED' : 'NOT_CONNECTED');
    }
  }
  final code = await proc.exitCode;
  await stderrDone;
  // ignore: avoid_print
  print(out);
  return (code, out.toString());
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  test('extension protocol module against the real LinkServer', () async {
    final store = MemoryPairingStore();
    final asked = <String>[];
    final server = LinkServer(store: store)
      ..phoneName = 'Vauleto Test Phone'
      ..getBurst = 6
      ..getRefill = const Duration(seconds: 60)
      ..fileBurst = 4
      ..fileRefill = const Duration(seconds: 60)
      ..maxFileBytes = 4 * 1024 * 1024
      ..approvalHook = (r) async {
        asked.add(r.name);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return r.name != 'Denied Browser';
      };
    final events = <LinkEvent>[];
    final sub = server.events.listen(events.add);
    final info = await server.start(
      StaticLinkDataSource(sampleEntries()),
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );

    final (code, out) = await _drive(server, store, ['extension/test/e2e.mjs', '${info.port}']);
    expect(code, 0, reason: out);
    expect(out, contains('E2E PASS'));
    // Bytes the browser reassembled are exactly the vault's (by SHA-256).
    final received = {
      for (final m in RegExp(r'^FILE (\S+) (\d+) ([0-9a-f]{64})$', multiLine: true).allMatches(out))
        m.group(1)!: (int.parse(m.group(2)!), m.group(3)!),
    };
    Future<(int, String)> want(Uint8List b) async => (b.length, _hex((await Sha256().hash(b)).bytes));
    expect(received['Passport_1.jpg'], await want(samplePhotoJpeg));
    expect(received['Passport_scan.pdf'], await want(samplePdf));
    expect(received['Archive_1.pdf'], await want(sampleBigPdf));
    expect(received['Pushed.jpg'], await want(samplePhotoJpeg));
    expect(events.whereType<LinkValueSentEvent>().map((e) => e.label), contains('Archive 1.pdf'));

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(events.whereType<LinkValueSentEvent>().map((e) => e.label), contains('Number'));
    expect(events.whereType<LinkRejectedEvent>().map((e) => e.reason),
        containsAll(['unknown_browser', 'bad_confirm', 'denied']));
    expect(events.whereType<LinkConnectedEvent>(), isNotEmpty);
    // Only browsers with "Ask before connecting" were ever asked about; the
    // freshly paired one connected (and reconnected) with zero taps.
    expect(asked.toSet(), {'Asking Browser', 'Denied Browser'});
    final auto = events.whereType<LinkConnectedEvent>().where((e) => e.name == 'E2E Browser').toList();
    expect(auto.length, greaterThanOrEqualTo(2));
    expect(auto.every((e) => e.automatic && e.sessionId != null), isTrue);
    expect(events.whereType<LinkConnectedEvent>().where((e) => e.name == 'Asking Browser').single.automatic, isFalse);
    expect((await store.find((await store.all()).first.id))!.lastUsed, isNotNull);

    await server.stop();
    expect(server.isRunning, isFalse);
    expect(await server.pushValue('x', 'y'), isFalse);
    await sub.cancel();
  }, skip: _hasNode() ? false : 'node not installed', timeout: const Timeout(Duration(minutes: 2)));

  // Opt-in (needs Chrome): the real popup in headless Chrome against the server.
  test('extension popup in headless Chrome against the real LinkServer', () async {
    final escrow = LinkEscrow(
      platform: FakeEscrowPlatform(FakeKeystore()),
      kdf: const EscrowKdf(memoryKiB: 1024, iterations: 1),
      log: LinkAccessLog.memory(),
      notify: (_, _) async {},
      sourceFor: (_) => StaticLinkDataSource(sampleEntries()),
    );
    final store = MemoryPairingStore();
    var asked = 0;
    final server = LinkServer(store: store)
      ..deviceName = 'Pixel 8'
      ..approvalHook = (r) async {
        asked++;
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        return true;
      };
    // VAULETO_LINK_HOST=<this machine's LAN IPv4> exercises a real LAN address
    // (browser local-network rules) instead of loopback.
    final host = Platform.environment['VAULETO_LINK_HOST'] ?? '127.0.0.1';
    server.lockedAccess = escrow;
    escrow.browsers.addListener(() => server.lockedAccessChanged());
    final source = StaticLinkDataSource(sampleEntries());
    final info = await server.start(source, port: 0, bindAddress: InternetAddress(host));
    final sent = <LinkValueSentEvent>[];
    final sub = server.events.listen((e) => e is LinkValueSentEvent ? sent.add(e) : null);
    final (code, out) = await _drive(server, store, ['extension/test/chrome_check.mjs', '$host:${info.port}'],
        vault: _Vault(source, escrow, InternetAddress(host), info.port));
    expect(code, 0, reason: out);
    expect(out, contains('CHROME PASS'));
    expect(sent.map((e) => e.label), containsAll(['Number', 'Passport scan.pdf']));
    // Only after "Ask before connecting" was turned on: once, and once more
    // on the reconnect after the phone unlocked again. While locked, the
    // PIN takes the place of Allow.
    expect(asked, 2, reason: 'only after "Ask before connecting" was turned on');
    final pdfHash = _hex((await Sha256().hash(samplePdf)).bytes);
    final photoHash = _hex((await Sha256().hash(samplePhotoJpeg)).bytes);
    expect(out, contains('FILE Passport_scan.pdf ${samplePdf.length} $pdfHash'));
    expect(out, contains('FILE Pushed.jpg ${samplePhotoJpeg.length} $photoHash'));
    await sub.cancel();
    await server.stop();
  },
      skip: Platform.environment['VAULETO_CHROME_E2E'] == '1' && _hasNode()
          ? false
          : 'set VAULETO_CHROME_E2E=1 to run (needs google-chrome-stable and zbarimg)',
      timeout: const Timeout(Duration(minutes: 3)));

  test('server stays silent without the discovery tag, answers probes that carry it', () async {
    final store = MemoryPairingStore();
    final secret = linkRandomBytes(32);
    final paired = PairedBrowser(id: b64uEncode(linkRandomBytes(32)), secret: b64uEncode(secret), name: 'A', created: 1);
    await store.add(paired);
    final server = LinkServer(store: store);
    final info = await server.start(StaticLinkDataSource(sampleEntries()),
        port: 0, bindAddress: InternetAddress.loopbackIPv4);
    final base = 'ws://127.0.0.1:${info.port}';
    final tag = b64uEncode(await probeTag(secret));

    // Raw bytes back from the port for one request (empty: it just hung up).
    Future<List<int>> raw(String request) async {
      final s = await Socket.connect('127.0.0.1', info.port);
      s.write(request);
      final got = <int>[];
      await s.listen(got.addAll).asFuture<void>().timeout(const Duration(seconds: 3), onTimeout: () {});
      s.destroy();
      return got;
    }

    for (final path in ['/', '/v1', '/v1/probe?n=AAAAAAAAAAAAAAAAAAAAAA', '/v1/probe?k=${b64uEncode(linkRandomBytes(16))}&n=AAAAAAAAAAAAAAAAAAAAAA']) {
      expect(await raw('GET $path HTTP/1.1\r\nHost: x\r\n\r\n'), isEmpty, reason: path);
    }
    await expectLater(WebSocket.connect('$base/v1'), throwsA(anything));
    await expectLater(
      WebSocket.connect('$base/v1?k=$tag', headers: {'Origin': 'https://evil.example'}),
      throwsA(anything),
    );

    // A probe with the tag gets the proof (CORS for the extension origin).
    final nonce = linkRandomBytes(linkProbeNonceLength);
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:${info.port}/v1/probe?k=$tag&n=${b64uEncode(nonce)}'));
    req.headers.set('origin', 'moz-extension://abc');
    final res = await req.close();
    expect(res.statusCode, 200);
    expect(res.headers.value('access-control-allow-origin'), 'moz-extension://abc');
    final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
    expect(body['p'], b64uEncode(await probeProof(secret, nonce)));
    client.close();

    // The tag opens the socket; the hello must still name that browser's key.
    final ws = await WebSocket.connect('$base/v1?k=$tag', headers: {'Origin': 'moz-extension://abc'});
    ws.add(jsonEncode({
      't': 'hello',
      'v': 1,
      'id': b64uEncode(List.filled(32, 9)),
      'e': b64uEncode(List.filled(32, 9)),
      'n': b64uEncode(List.filled(32, 1)),
    }));
    final first = await ws.first.timeout(const Duration(seconds: 5));
    expect(jsonDecode(first as String), {'t': 'error', 'code': 'unknown_browser'});

    // Removing the browser closes the door at once.
    await store.remove(paired.id);
    server.pairingsChanged();
    expect(await raw('GET /v1/probe?k=$tag&n=${b64uEncode(nonce)} HTTP/1.1\r\nHost: x\r\n\r\n'), isEmpty);
    await server.stop();
  });

  test('server stops itself when the vault locks', () async {
    final source = StaticLinkDataSource(sampleEntries());
    final server = LinkServer(store: MemoryPairingStore());
    await server.start(source, port: 0, bindAddress: InternetAddress.loopbackIPv4);
    expect(server.isRunning, isTrue);
    source.isAvailable = false;
    for (var i = 0; i < 40 && server.isRunning; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(server.isRunning, isFalse);
    expect(server.info.value, isNull);
  });
}
