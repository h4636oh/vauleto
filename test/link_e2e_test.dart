// Starts the real LinkServer and drives it with the browser extension's own
// protocol module (extension/test/e2e.mjs, run with Node).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Sha256;

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

import 'link_fixtures.dart';

/// Runs `node <args>` and answers its stdio line protocol (see e2e.mjs).
Future<(int, String)> _drive(LinkServer server, MemoryPairingStore store, List<String> args) async {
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
    } else if (line == 'PAIRS_DONE') {
      proc.stdin.writeln('GO');
    } else if (line == 'WAITPUSH') {
      final pushed = await server.pushValue('OTP', '424242');
      proc.stdin.writeln(pushed ? 'PUSHED' : 'NOT_CONNECTED');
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
    final server = LinkServer(store: store)
      ..phoneName = 'Vauleto Test Phone'
      ..getBurst = 6
      ..getRefill = const Duration(seconds: 60)
      ..fileBurst = 4
      ..fileRefill = const Duration(seconds: 60)
      ..maxFileBytes = 4 * 1024 * 1024
      ..approvalHook = (r) async {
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
    expect((await store.find((await store.all()).first.id))!.lastUsed, isNotNull);

    await server.stop();
    expect(server.isRunning, isFalse);
    expect(await server.pushValue('x', 'y'), isFalse);
    await sub.cancel();
  }, skip: _hasNode() ? false : 'node not installed', timeout: const Timeout(Duration(minutes: 2)));

  // Opt-in (needs Chrome): the real popup in headless Chrome against the server.
  test('extension popup in headless Chrome against the real LinkServer', () async {
    final store = MemoryPairingStore();
    final server = LinkServer(store: store)..approvalHook = (r) async => true;
    // VAULETO_LINK_HOST=<this machine's LAN IPv4> exercises a real LAN address
    // (browser local-network rules) instead of loopback.
    final host = Platform.environment['VAULETO_LINK_HOST'] ?? '127.0.0.1';
    final info = await server.start(StaticLinkDataSource(sampleEntries()),
        port: 0, bindAddress: InternetAddress(host));
    final sent = <LinkValueSentEvent>[];
    final sub = server.events.listen((e) => e is LinkValueSentEvent ? sent.add(e) : null);
    final (code, out) = await _drive(server, store, ['extension/test/chrome_check.mjs', '$host:${info.port}']);
    expect(code, 0, reason: out);
    expect(out, contains('CHROME PASS'));
    expect(sent.map((e) => e.label), containsAll(['Number', 'Passport scan.pdf']));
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

  test('server refuses web-page origins and wrong paths', () async {
    final server = LinkServer(store: MemoryPairingStore());
    final info = await server.start(StaticLinkDataSource(sampleEntries()),
        port: 0, bindAddress: InternetAddress.loopbackIPv4);
    final base = 'ws://127.0.0.1:${info.port}';
    await expectLater(
      WebSocket.connect('$base/v1', headers: {'Origin': 'https://evil.example'}),
      throwsA(isA<WebSocketException>()),
    );
    await expectLater(WebSocket.connect('$base/other'), throwsA(isA<WebSocketException>()));
    final ok = await WebSocket.connect('$base/v1', headers: {'Origin': 'moz-extension://abc'});
    // Unknown key: plaintext error, then close.
    ok.add(jsonEncode({
      't': 'hello',
      'v': 1,
      'id': b64uEncode(List.filled(32, 9)),
      'e': b64uEncode(List.filled(32, 9)),
      'n': b64uEncode(List.filled(32, 1)),
    }));
    final first = await ok.first.timeout(const Duration(seconds: 5));
    expect(jsonDecode(first as String), {'t': 'error', 'code': 'unknown_browser'});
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
