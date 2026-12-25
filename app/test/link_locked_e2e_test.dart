// The phone side of extension/test/locked_e2e.mjs: the real LinkServer with
// a vault that locks and unlocks, and "Use while locked" (LinkEscrow over a
// fake Keystore channel).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_crypto.dart';
import 'package:vauleto/link/link_data.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/link/link_locked_source.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

import 'link_fake_keystore.dart';
import 'link_fixtures.dart';

/// What a PIN opens in the test: the fixtures, if the key is the right one.
class _LockedSource extends StaticLinkDataSource implements LinkWipeable {
  _LockedSource(this.key) : super(sampleEntries());
  final Uint8List key;
  bool wiped = false;
  @override
  bool get isAvailable => !wiped;
  @override
  void wipe() {
    wiped = true;
    key.fillRange(0, key.length, 0);
  }
}

bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('phone locked: notice + reconnect; Use while locked: PIN, tickets, revocation', () async {
    final ks = FakeKeystore();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannelLinkEscrowPlatform.channel, ks.handle);
    final dbKey = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    var offset = Duration.zero;
    final opened = <_LockedSource>[];
    final notes = <String>[];
    final escrow = LinkEscrow(
      kdf: const EscrowKdf(memoryKiB: 1024, iterations: 1),
      clock: () => DateTime.now().add(offset),
      log: LinkAccessLog.memory(),
      notify: (t, x) async => notes.add(t),
      pinProblem: (_) => null, // the script's 6-digit PINs predate today's PIN rules
      sourceFor: (k) {
        expect(k, dbKey, reason: 'the PIN / ticket opened the real database key');
        final s = _LockedSource(k);
        opened.add(s);
        return s;
      },
    );
    final store = MemoryPairingStore();
    final server = LinkServer(store: store, identity: MemoryPhoneIdentity())
      ..lockedAccess = escrow
      ..deviceName = 'Pixel 8';
    escrow.browsers.addListener(() => server.lockedAccessChanged()); // as LinkController does
    final events = <LinkEvent>[];
    final sub = server.events.listen(events.add);
    final vault = StaticLinkDataSource(sampleEntries());
    final info = await server.start(vault, port: 0, bindAddress: InternetAddress.loopbackIPv4);
    final port = info.port;

    final proc = await Process.start('node', ['../extension/test/locked_e2e.mjs', '$port']);
    final out = StringBuffer();
    final errDone = proc.stderr.transform(utf8.decoder).forEach(out.write);
    final lines = proc.stdout.transform(utf8.decoder).transform(const LineSplitter())
        .timeout(const Duration(seconds: 150));
    Future<String> nameOf(String id) async => (await store.find(id))!.name;
    await for (final line in lines) {
      out.writeln(line);
      final parts = line.split(' ');
      switch (parts.first) {
        case 'PAIR':
          // "Ask before connecting" off (this test is about locked mode).
          await store.add(PairedBrowser.fromCode(LinkPairingCode.tryParse(line.substring(5))!).copyWith(ask: false));
          server.pairingsChanged();
        case 'PAIRS_DONE':
          proc.stdin.writeln('GO');
        case 'LOCK':
          vault.isAvailable = false;
          await server.vaultLocked();
          proc.stdin.writeln('LOCKED ${server.isRunning ? 1 : 0}');
        case 'UNLOCK':
          vault.isAvailable = true;
          if (!server.isRunning) {
            await server.start(vault, port: port, bindAddress: InternetAddress.loopbackIPv4);
          }
          proc.stdin.writeln('UNLOCKED');
        case 'ENABLE':
          await escrow.enable(
              browserId: parts[1], browserName: await nameOf(parts[1]), pin: parts[2], dbKey: Uint8List.fromList(dbKey));
          proc.stdin.writeln('ENABLED');
        case 'FORGET':
          await escrow.forgetRemembered(parts[1]);
          proc.stdin.writeln('FORGOT');
        case 'DISABLE':
          await escrow.disable(parts[1], browserName: await nameOf(parts[1]));
          proc.stdin.writeln('DISABLED');
        case 'ADVANCE':
          offset += Duration(milliseconds: int.parse(parts[1]));
          proc.stdin.writeln('ADVANCED');
      }
    }
    final code = await proc.exitCode;
    await errDone;
    // ignore: avoid_print
    print(out);
    expect(code, 0, reason: '$out');
    expect('$out', contains('LOCKED E2E PASS'));

    // Every locked connection had its key wiped when it ended.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(opened, isNotEmpty);
    expect(opened.every((s) => s.wiped), isTrue);
    expect(opened.every((s) => s.key.every((b) => b == 0)), isTrue);
    expect(events.whereType<LinkConnectedEvent>().where((e) => e.locked), isNotEmpty);
    final log = (await escrow.log.all()).map((e) => e.what).toList();
    expect(log, containsAll(['Wrong PIN', 'Connected while locked (PIN, remembered)',
        'Connected while locked (remembered)', 'Passport › Number']));
    expect(log.any((w) => w.startsWith('Too many wrong PINs')), isTrue);
    expect(notes, contains('Locked Browser used Passport › Number'));
    expect(escrow.any, isFalse);
    await sub.cancel();
    await server.stop();
  }, skip: _hasNode() ? false : 'node not installed', timeout: const Timeout(Duration(minutes: 3)));
}
