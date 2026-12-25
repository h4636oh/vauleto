// Vauleto Link: WebSocket server on the phone. Protocol: extension/PROTOCOL.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Sha256, SimpleKeyPair;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'link_crypto.dart';
import 'link_data.dart';
import 'link_locked_source.dart';
import 'link_mdns.dart';
import 'link_pairing.dart';
import 'link_ws.dart';

/// Browser link "Use while locked" as the server sees it (implemented by
/// LinkEscrow, lib/link/link_escrow.dart; PROTOCOL.md section 9).
abstract class LinkLockedAccess {
  /// Whether [browserId] may connect while the vault is locked.
  bool allows(String browserId);

  /// Whether any browser may.
  bool get any;

  /// Wrong PINs left before the access is deleted.
  int attemptsLeft(String browserId);

  /// Opens the vault for one connection with [pin] or [ticket]. [remember]
  /// (seconds; -1 until the access expires; 0 none) asks for a ticket.
  Future<LinkUnlockResult> unlock(String browserId, String browserName,
      {String? pin, Uint8List? ticket, int remember = 0});

  /// Records (and notifies) one use of the vault while locked.
  void accessed(String browserId, String browserName, String what);
}

sealed class LinkUnlockResult {
  const LinkUnlockResult();
}

class LinkUnlocked extends LinkUnlockResult {
  const LinkUnlocked(this.source, {this.ticket, this.ticketExpires, this.accessExpires});

  /// Reads the vault for this connection only; wiped when it ends.
  final LinkDataSource source;
  final Uint8List? ticket;
  final int? ticketExpires;
  final int? accessExpires;
}

class LinkUnlockRefused extends LinkUnlockResult {
  const LinkUnlockRefused(this.code, {this.left, this.waitMs, this.fatal = false});

  /// wrong_pin, try_later, bad_ticket, bad_request (retry) or pin_locked,
  /// expired, not_enabled ([fatal]: the connection closes).
  final String code;
  final int? left;
  final int? waitMs;
  final bool fatal;
}

/// A browser that completed the handshake and was approved.
class LinkConnection {
  final int sessionId;
  final String browserId;
  final String name;
  final DateTime since;

  /// Connected with its PIN while the vault was locked.
  final bool locked;
  const LinkConnection(this.sessionId, this.browserId, this.name, this.since, {this.locked = false});
}

/// A verified browser waiting for the user to allow it on the phone.
class LinkApprovalRequest {
  LinkApprovalRequest(this.browserId, this.name);
  final String browserId;
  final String name;
  final Completer<bool> _done = Completer<bool>();
  bool _remember = false;

  bool get isAnswered => _done.isCompleted;

  /// [rememberUntilLock]: don't ask again for this browser until the link
  /// stops (vault lock or switched off).
  void allow({bool rememberUntilLock = false}) {
    if (_done.isCompleted) return;
    _remember = rememberUntilLock;
    _done.complete(true);
  }

  void deny() {
    if (!_done.isCompleted) _done.complete(false);
  }
}

sealed class LinkEvent {
  const LinkEvent();
}

class LinkConnectedEvent extends LinkEvent {
  final String name;

  /// For [LinkServer.disconnect] (e.g. the "Disconnect" snackbar action).
  final int? sessionId;

  /// Whether it connected without asking (paired browser, "Ask before
  /// connecting" off).
  final bool automatic;

  /// Connected with its PIN while the vault was locked.
  final bool locked;
  const LinkConnectedEvent(this.name, {this.sessionId, this.automatic = false, this.locked = false});
}

class LinkDisconnectedEvent extends LinkEvent {
  final String name;
  const LinkDisconnectedEvent(this.name);
}

/// A field value was sent to a browser at its request.
class LinkValueSentEvent extends LinkEvent {
  final String browserName;
  final String label;
  const LinkValueSentEvent(this.browserName, this.label);
}

/// A connection attempt failed or was refused ([reason] is a protocol code).
class LinkRejectedEvent extends LinkEvent {
  final String reason;
  final String? name;
  const LinkRejectedEvent(this.reason, [this.name]);
}

/// A phone name fit to send: trimmed, control characters dropped, at most
/// 40 characters; null when nothing is left.
String? cleanDeviceName(String? name) {
  if (name == null) return null;
  var s = name.replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.runes.length > 40) s = '${String.fromCharCodes(s.runes.take(39)).trimRight()}…';
  return s.isEmpty ? null : s;
}

class LinkServerInfo {
  final int port;

  /// "host:port" of this phone, best first. The extension finds the phone
  /// by itself; these are only shown under "Having trouble?".
  final List<String> addresses;
  const LinkServerInfo(this.port, this.addresses);
}

/// Monotonic time for limits and caches (immune to wall-clock changes).
final Stopwatch _mono = Stopwatch()..start();

/// Simple token bucket.
class _Bucket {
  _Bucket(this.capacity, this.refill) : _tokens = capacity.toDouble();
  final int capacity;
  final Duration refill; // time per token
  double _tokens;
  int _last = _mono.elapsedMicroseconds;

  bool take() {
    final now = _mono.elapsedMicroseconds;
    _tokens = (_tokens + (now - _last) / refill.inMicroseconds).clamp(0, capacity.toDouble());
    _last = now;
    if (_tokens < 1) return false;
    _tokens -= 1;
    return true;
  }
}

class LinkServer {
  LinkServer({PairingStore? store, LinkPhoneIdentity? identity})
      : store = store ?? SecurePairingStore(),
        identity = identity ?? SecurePhoneIdentity();

  /// The app's server.
  static final LinkServer instance = LinkServer();

  PairingStore store;

  /// The phone's static keys (one per browser, PROTOCOL.md section 3).
  LinkPhoneIdentity identity;

  /// Sent to the browser once connected (`ready.phone`; older extensions
  /// show it as "Connected to …").
  String phoneName = 'Vauleto';

  /// This phone's friendly name ("Pixel 8"), sent encrypted in `pending` and
  /// `ready` as `device` so the extension can say "Connected to Pixel 8".
  /// Null: read from Android on each [start] (the user's device name, else
  /// the model); left out when unknown (the extension then says "your phone").
  String? deviceName;
  String? _platformName;

  /// Reads [deviceName] from the platform. Replaceable in tests.
  Future<String?> Function() deviceNameLookup = _platformDeviceName;
  static Future<String?> _platformDeviceName() async {
    try {
      return await _channel.invokeMethod<String>('deviceName');
    } catch (_) {
      return null; // Not on Android.
    }
  }

  /// [deviceName] as sent: trimmed, no control characters, at most 40
  /// characters; null when empty.
  String? get _deviceLabel => cleanDeviceName(deviceName ?? _platformName);

  /// Decides approvals instead of the UI (tests). Null: ask the user through
  /// [approvals]. Only consulted for browsers with "Ask before connecting".
  Future<bool> Function(LinkApprovalRequest request)? approvalHook;

  /// Answer mDNS questions for the pairings' host names (PROTOCOL.md
  /// section 2). Never on a loopback-only server.
  bool mdns = true;
  int mdnsPortNumber = mdnsPort;

  /// Also run the responder for a loopback-bound server (tests only).
  bool mdnsOnLoopback = false;

  /// Holds Android's Wi-Fi multicast lock while the responder runs (without
  /// it many Wi-Fi drivers drop multicast). Replaceable in tests.
  Future<void> Function(bool hold) multicastLock = _platformMulticastLock;

  static const _channel = MethodChannel('com.h4636oh.vauleto/link');
  static Future<void> _platformMulticastLock(bool hold) async {
    try {
      await _channel.invokeMethod<void>(hold ? 'acquireMulticastLock' : 'releaseMulticastLock');
    } catch (_) {
      // Not on Android (tests, desktop): nothing to hold.
    }
  }

  /// Keeps the CPU awake for [ms] while a browser is connected (0 releases),
  /// so its socket keeps working with the screen off. Replaceable in tests.
  Future<void> Function(int ms) awake = _platformAwake;
  static Future<void> _platformAwake(int ms) async {
    try {
      await _channel.invokeMethod<void>('awake', {'ms': ms});
    } catch (_) {}
  }

  /// "Use while locked" (null: the server stops when the vault locks).
  LinkLockedAccess? lockedAccess;

  /// A locked-mode connection is closed (and its key wiped) after this long
  /// without a request.
  Duration lockedIdle = const Duration(minutes: 5);

  /// How long the phone waits for the PIN.
  Duration pinTimeout = const Duration(minutes: 3);

  Duration approvalTimeout = const Duration(seconds: 60);

  /// From the WebSocket upgrade to the browser's `confirm`.
  Duration handshakeTimeout = const Duration(seconds: 5);

  /// Authenticated connections (past the handshake) at once.
  int maxSessions = 4;

  /// Connections still in the handshake at once, and connections (of any
  /// kind) from one IP address.
  int maxPending = 4;
  int maxPerAddress = 4;

  /// Largest WebSocket message (all its fragments) accepted before the
  /// handshake completes, and after it. The extension only sends requests
  /// (scans travel phone to browser, which accepts frames up to 8 MiB), so
  /// 1 MiB never limits what is shared.
  int maxPreAuthMessage = 16 * 1024;
  int maxMessage = 1024 * 1024;
  int getBurst = 10;
  Duration getRefill = const Duration(seconds: 3);
  int requestBurst = 30;
  Duration requestRefill = const Duration(milliseconds: 500);

  /// Scans larger than this are refused (`too_large`) both ways.
  int maxFileBytes = 25 * 1024 * 1024;

  /// Raw bytes per chunk frame (base64 in JSON makes frames ~1.33x this).
  int fileChunkBytes = 128 * 1024;
  int fileBurst = 4;
  Duration fileRefill = const Duration(seconds: 15);

  /// Non-null while listening.
  final ValueNotifier<LinkServerInfo?> info = ValueNotifier(null);

  /// Approved, connected browsers.
  final ValueNotifier<List<LinkConnection>> connections = ValueNotifier(const []);

  /// Connections waiting for Allow / Deny.
  final ValueNotifier<List<LinkApprovalRequest>> approvals = ValueNotifier(const []);

  final StreamController<LinkEvent> _events = StreamController<LinkEvent>.broadcast();
  Stream<LinkEvent> get events => _events.stream;

  HttpServer? _http;
  LinkDataSource? _source;
  Timer? _watch;
  final Set<_Session> _sessions = {};
  final Set<String> _trusted = {};
  int _nextSessionId = 1;
  Future<void>? _starting;
  MdnsResponder? _mdns;
  List<InternetAddress> _lan = const [];
  DateTime _lanAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isRunning => _http != null;

  /// Whether the mDNS responder is answering (false if port 5353 was not
  /// available; discovery then falls back to the subnet search).
  bool get mdnsRunning => _mdns?.isRunning ?? false;

  /// UDP port of the responder (5353 unless a test chose another).
  int? get mdnsBoundPort => _mdns?.boundPort;
  bool get isConnected => connections.value.isNotEmpty;

  /// Starts listening (no-op when already running). Tries [port] and the next
  /// four, then any free port. Stops by itself once [source] becomes
  /// unavailable (vault locked).
  Future<LinkServerInfo> start(
    LinkDataSource source, {
    int port = linkDefaultPort,
    InternetAddress? bindAddress,
  }) async {
    _source = source;
    if (_starting != null) await _starting;
    if (_http != null) return info.value!;
    final c = Completer<void>();
    _starting = c.future;
    try {
      if (deviceName == null) _platformName = await deviceNameLookup();
      final address = bindAddress ?? InternetAddress.anyIPv4;
      HttpServer? server;
      for (final p in [if (port != 0) ...[port, port + 1, port + 2, port + 3, port + 4], 0]) {
        try {
          server = await HttpServer.bind(address, p);
          break;
        } on SocketException {
          continue;
        }
      }
      if (server == null) throw const SocketException('No free port');
      server.idleTimeout = const Duration(seconds: 10);
      _http = server;
      server.listen(_onRequest, onError: (_) {});
      _watch = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!vaultOpen) unawaited(vaultLocked());
      });
      final addresses = address.isLoopback
          ? ['${address.address}:${server.port}']
          : [for (final a in await lanAddresses()) '$a:${server.port}'];
      info.value = LinkServerInfo(server.port, addresses);
      if (mdns && (!address.isLoopback || mdnsOnLoopback)) await _startMdns();
      return info.value!;
    } finally {
      _starting = null;
      c.complete();
    }
  }

  /// Refreshes the shown addresses (e.g. after joining another Wi-Fi).
  Future<void> refreshAddresses() async {
    final cur = info.value;
    if (cur == null || _http == null || _http!.address.isLoopback) return;
    _lanAt = DateTime.fromMillisecondsSinceEpoch(0);
    info.value = LinkServerInfo(cur.port, [for (final a in await lanAddresses()) '$a:${cur.port}']);
  }

  /// This phone's addresses as handed out by mDNS and probe replies: the
  /// bound address, or the LAN addresses (re-read at most every 5 s, so a
  /// Wi-Fi change is picked up).
  Future<List<InternetAddress>> _ownAddresses() async {
    final bound = _http?.address;
    if (bound == null) return const [];
    if (bound.address != InternetAddress.anyIPv4.address) return [bound];
    if (DateTime.now().difference(_lanAt) > const Duration(seconds: 5)) {
      _lan = [for (final a in await lanAddresses()) InternetAddress(a)];
      _lanAt = DateTime.now();
    }
    return _lan;
  }

  Future<void> _startMdns() async {
    final r = MdnsResponder(
      port: mdnsPortNumber,
      labels: () async => {
        for (final k in await _probeTags(const Duration(seconds: 30)))
          if (_mayAnswer(k.browser.id)) ...k.labels,
      },
      addresses: _ownAddresses,
    );
    if (!await r.start()) return;
    if (_http == null) {
      r.stop();
      return;
    }
    _mdns = r;
    await multicastLock(true);
  }

  /// Whether the vault is unlocked (normal serving, no PIN).
  bool get vaultOpen => _source?.isAvailable ?? false;

  /// Whether the server goes on while the vault is locked: some browser has
  /// "Use while locked".
  bool get servesLocked => lockedAccess?.any ?? false;

  /// Call when the vault locks (also checked every 2 s). Browsers connected
  /// the normal way are told `{"type":"locked"}` and closed (the extension
  /// then waits for the phone and reconnects by itself). The server keeps
  /// listening only for browsers with "Use while locked"; otherwise it stops.
  Future<void> vaultLocked() async {
    if (_http == null || vaultOpen) return;
    // Not the ones in locked mode (asking for the PIN, or opened with it).
    final normal = _sessions
        .where((s) => !s._lockedMode && (s._state == _State.approval || s._state == _State.ready))
        .toList();
    await Future.wait([for (final s in normal) s.closeLocked()]);
    if (!servesLocked) {
      await stop();
    } else {
      _trusted.clear();
    }
  }

  /// Call after "Use while locked" changed (turned off, expired, wrong
  /// PINs): closes locked-mode connections that lost it, and stops the
  /// server if the vault is locked and nobody has it any more.
  Future<void> lockedAccessChanged() async {
    await Future.wait([
      for (final s in _sessions.toList())
        if (s._lockedSource != null && s.browser != null && !(lockedAccess?.allows(s.browser!.id) ?? false))
          s._sendErrorAndClose('revoked'),
    ]);
    if (_http != null && !vaultOpen && !servesLocked) {
      // Let a PIN check that caused this (e.g. the fifth wrong PIN) tell
      // its browser why before everything closes.
      await Future.wait([for (final s in _sessions.toList()) ?s._unlocking]);
      if (_http != null && !vaultOpen && !servesLocked) await stop();
    }
  }

  /// Closes every connection and stops listening. Safe to call any time
  /// (e.g. from VaultNotifier.lockVault).
  Future<void> stop() async {
    _watch?.cancel();
    _watch = null;
    final server = _http;
    _http = null;
    _source = null;
    _trusted.clear();
    _tags = null;
    _seen.clear();
    if (_mdns != null) {
      _mdns!.stop();
      _mdns = null;
      unawaited(multicastLock(false));
    }
    for (final a in approvals.value) {
      a.deny();
    }
    approvals.value = const [];
    for (final s in _sessions.toList()) {
      s.close(1001);
    }
    _sessions.clear();
    connections.value = const [];
    info.value = null;
    unawaited(awake(0));
    await server?.close(force: true);
  }

  /// Sends a value to every connected browser (it copies it there). Returns
  /// whether at least one browser received it.
  Future<bool> pushValue(String label, String value) async {
    var sent = false;
    for (final s in _sessions.toList()) {
      if (s.isReady && await s.sendMessage({'type': 'push', 'label': label, 'value': value})) {
        sent = true;
      }
    }
    return sent;
  }

  /// Sends a scan to every connected browser (it offers Copy / Download).
  /// Returns whether at least one browser received all of it; false also
  /// when [bytes] is larger than [maxFileBytes].
  Future<bool> pushFile({required String name, required String mime, required Uint8List bytes}) async {
    if (bytes.length > maxFileBytes) return false;
    final kind = mime == 'application/pdf' ? 'pdf' : 'image';
    var sent = false;
    for (final s in _sessions.toList()) {
      if (s.isReady && await s.sendFile(type: 'pushFile', name: name, kind: kind, mime: mime, bytes: bytes)) {
        sent = true;
      }
    }
    return sent;
  }

  /// Drops one connected browser.
  void disconnect(int sessionId) {
    for (final s in _sessions.toList()) {
      if (s.id == sessionId) s.close(1000);
    }
  }

  /// Private IPv4 addresses of this device, Wi-Fi / hotspot first.
  static Future<List<String>> lanAddresses() async {
    List<NetworkInterface> ifaces;
    try {
      ifaces = await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4);
    } catch (_) {
      return const [];
    }
    bool isPrivate(InternetAddress a) {
      final b = a.rawAddress;
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168);
    }

    int rank(NetworkInterface i) {
      final n = i.name.toLowerCase();
      if (n.startsWith('wlan') || n.startsWith('ap') || n.startsWith('swlan')) return 0;
      if (n.startsWith('eth') || n.startsWith('en') || n.startsWith('rndis') || n.startsWith('usb')) return 1;
      if (n.startsWith('rmnet') || n.startsWith('ccmni') || n.startsWith('tun')) return 3;
      return 2;
    }

    final sorted = ifaces.toList()..sort((a, b) => rank(a).compareTo(rank(b)));
    return [
      for (final i in sorted)
        for (final a in i.addresses)
          if (isPrivate(a) && rank(i) < 3) a.address,
    ];
  }

  // ------------------------------------------------------------ internals --

  static bool _originAllowed(String? origin) {
    if (origin == null || origin.isEmpty || origin == 'null') return true;
    return origin.startsWith('chrome-extension://') ||
        origin.startsWith('moz-extension://') ||
        origin.startsWith('safari-web-extension://');
  }

  /// Drops the connection without a byte of HTTP: to a scanner the port
  /// looks like something that accepts and hangs up, not like Vauleto.
  static Future<void> _silent(HttpRequest req) async {
    try {
      final socket = await req.response.detachSocket(writeHeaders: false);
      socket.destroy();
    } catch (_) {}
  }

  List<_Known>? _tags;
  Future<List<_Known>>? _tagsLoading;
  int _tagsAt = -1 << 40;

  /// Call after pairing or removing a browser so the pairing list is re-read
  /// at once (a removed browser otherwise works for up to 30 s; a new one is
  /// picked up on its first probe anyway).
  void pairingsChanged() => _tags = null;

  /// Current paired browsers (version 2 only; older pairings get no answer)
  /// with their mDNS labels, cached for up to [maxAge].
  Future<List<_Known>> _probeTags(Duration maxAge) async {
    final cached = _tags;
    if (cached != null && _mono.elapsedMilliseconds - _tagsAt < maxAge.inMilliseconds) return cached;
    return _tagsLoading ??= () async {
      try {
        final list = <_Known>[];
        // Labels of the previous, current and next hour: allows for clock
        // differences and for this cache living across an hour boundary.
        final period = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ linkMdnsPeriodSeconds;
        for (final b in await store.all()) {
          if (b.outdated) continue;
          final secret = b64uDecode(b.secret, linkKeyLength);
          list.add(_Known(b, secret, {for (var d = -1; d <= 1; d++) await mdnsLabel(secret, period + d)}));
        }
        _tags = list;
        _tagsAt = _mono.elapsedMilliseconds;
        return list;
      } catch (_) {
        return const <_Known>[];
      } finally {
        _tagsLoading = null;
      }
    }();
  }

  /// Nonces of accepted tags (monotonic ms when seen), so each tag works
  /// once. Kept for twice the allowed clock skew; only requests with a valid
  /// tag are added, so strangers cannot fill it.
  final Map<String, int> _seen = {};
  static const int _maxSeen = 4096;

  bool _firstUse(String nonce) {
    final now = _mono.elapsedMilliseconds;
    final keep = 2 * linkClockSkew.inMilliseconds + 60000;
    _seen.removeWhere((_, at) => now - at > keep);
    if (_seen.containsKey(nonce)) return false;
    if (_seen.length >= _maxSeen) _seen.remove(_seen.keys.first);
    _seen[nonce] = now;
    return true;
  }

  /// The paired browser whose fresh discovery tag `k` (for nonce `n` and
  /// time `t`, PROTOCOL.md section 2) the request carries, or null: wrong
  /// or reused tag, time too far from this phone's clock (except for a
  /// browser's first connection right after its scan: it learns the phone's
  /// clock from `ready.now` and corrects by it from then on). A miss re-reads
  /// the store (at most every 300 ms) so a browser paired a moment ago is
  /// found on its next probe.
  Future<PairedBrowser?> _browserForTag(Map<String, String> query) async {
    final k = query['k'], n = query['n'], t = query['t'];
    if (k == null || k.length != 22 || n == null || t == null || !RegExp(r'^[0-9]{1,15}$').hasMatch(t)) {
      return null;
    }
    final seconds = int.parse(t);
    final inTime = (DateTime.now().millisecondsSinceEpoch - seconds * 1000).abs() <= linkClockSkew.inMilliseconds;
    final Uint8List got, nonce;
    try {
      got = b64uDecode(k, linkProbeTagLength);
      nonce = b64uDecode(n, linkProbeNonceLength);
    } on LinkProtocolException {
      return null;
    }
    Future<PairedBrowser?> match(List<_Known> known) async {
      PairedBrowser? hit;
      for (final x in known) {
        if (!inTime && !x.browser.justPaired) continue;
        if (constantTimeEquals(got, await probeTag(x.secret, nonce, seconds))) hit = x.browser;
      }
      return hit;
    }

    final hit = await match(await _probeTags(const Duration(seconds: 30))) ??
        await match(await _probeTags(const Duration(milliseconds: 300)));
    if (hit == null || !_firstUse(n)) return null;
    return hit;
  }

  Future<void> _onRequest(HttpRequest req) async {
    try {
      // Everything without a valid discovery tag gets no answer at all
      // (PROTOCOL.md section 2), so the phone does not announce itself.
      final Map<String, String> query;
      try {
        query = req.uri.queryParameters;
      } catch (_) {
        return await _silent(req);
      }
      final origin = req.headers.value('origin');
      if (req.method != 'GET' || !_originAllowed(origin)) return await _silent(req);
      final path = req.uri.path;
      if (path != '/v2/probe' && path != '/v2') return await _silent(req);
      final browser = await _browserForTag(query);
      if (browser == null || _http == null || !_mayAnswer(browser.id)) return await _silent(req);
      final upgrade = WebSocketTransformer.isUpgradeRequest(req);

      if (path == '/v2/probe' && !upgrade) {
        final nonce = b64uDecode(query['n'], linkProbeNonceLength);
        final secret = b64uDecode(browser.secret, linkKeyLength);
        final proof = await probeProof(secret, nonce);
        // Where to connect next time (the extension may have come in by
        // mDNS name); authenticated so it cannot be redirected.
        final remote = req.connectionInfo?.remoteAddress;
        final own = await _ownAddresses();
        final ip = remote == null ? (own.isEmpty ? null : own.first) : pickAddressFor(remote, own);
        final hostPort = ip == null ? null : '${ip.address}:${_http!.port}';
        final r = req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        if (origin != null && origin.isNotEmpty && origin != 'null') {
          r.headers
            ..set('access-control-allow-origin', origin)
            ..set(HttpHeaders.varyHeader, 'Origin');
        }
        final hostProof = hostPort == null ? null : b64uEncode(await probeAddressProof(secret, nonce, hostPort));
        r.write(jsonEncode({'v': linkProtocolVersion, 'p': b64uEncode(proof), 'h': ?hostPort, 'hp': ?hostProof}));
        await r.close();
        return;
      }
      if (path != '/v2' || !upgrade) return await _silent(req);
      // Handshakes in progress, and connections per address, are capped;
      // only authenticated connections count towards [maxSessions] (checked
      // when the handshake completes).
      final ip = req.connectionInfo?.remoteAddress.address ?? '';
      if (_sessions.where((x) => !x.authenticated).length >= maxPending ||
          _sessions.where((x) => x.remoteIp == ip).length >= maxPerAddress) {
        return await _silent(req);
      }
      // No compression: compressing secrets next to attacker-influenced data
      // can leak them through sizes. Message sizes are limited as the bytes
      // arrive (small until the handshake is done).
      _Session? session;
      final ws = await upgradeGuarded(req,
          limit: () => (session?.authenticated ?? false) ? maxMessage : maxPreAuthMessage, hardMax: maxMessage);
      final s = session = _Session(this, _nextSessionId++, ws, browser.id, ip);
      if (_http == null) {
        await ws.close(1001);
        return;
      }
      _sessions.add(s);
      s.start();
    } catch (_) {
      // Bad request or the client went away.
    }
  }

  /// While the vault is locked only browsers with "Use while locked" get an
  /// answer; to the others the phone is as silent as when the link is off.
  bool _mayAnswer(String browserId) => vaultOpen || (lockedAccess?.allows(browserId) ?? false);

  void _emit(LinkEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _sessionReady(_Session s, {required bool automatic, bool locked = false}) {
    connections.value = [
      ...connections.value,
      LinkConnection(s.id, s.browser!.id, s.browser!.name, DateTime.now(), locked: locked),
    ];
    _emit(LinkConnectedEvent(s.browser!.name, sessionId: s.id, automatic: automatic, locked: locked));
    _keepAwake();
  }

  /// A connected browser keeps the CPU awake (bounded; renewed by requests).
  void _keepAwake() => unawaited(awake((lockedIdle + const Duration(minutes: 1)).inMilliseconds));

  void _sessionClosed(_Session s) {
    _sessions.remove(s);
    if (!_sessions.any((x) => x.isReady)) unawaited(awake(0));
    if (connections.value.any((c) => c.sessionId == s.id)) {
      connections.value = connections.value.where((c) => c.sessionId != s.id).toList();
      _emit(LinkDisconnectedEvent(s.browser?.name ?? 'Browser'));
    }
  }

  /// Whether [b] must be allowed on the phone: "Ask before connecting" is on
  /// (the default for newly paired browsers), except for its first
  /// connection right after the scan and after "Don't ask again until
  /// Vauleto locks".
  bool _needsApproval(PairedBrowser b) => b.ask && !b.justPaired && !_trusted.contains(b.id);

  /// Paired browsers connect without asking when the user turned "Ask before
  /// connecting" off for them (or right after pairing: the scan approved it).
  Future<bool> _approve(PairedBrowser b, void Function(LinkApprovalRequest) created) async {
    if (!_needsApproval(b)) return true;
    final req = LinkApprovalRequest(b.id, b.name);
    created(req);
    final hook = approvalHook;
    if (hook != null) return hook(req);
    approvals.value = [...approvals.value, req];
    try {
      final ok = await req._done.future.timeout(approvalTimeout, onTimeout: () => false);
      if (ok && req._remember && _http != null) _trusted.add(b.id);
      return ok;
    } finally {
      approvals.value = approvals.value.where((r) => r != req).toList();
    }
  }
}

enum _State { hello, confirm, approval, pin, ready, closed }

class _Session {
  _Session(this.server, this.id, this.ws, this.taggedId, this.remoteIp);

  final LinkServer server;
  final int id;
  final WebSocket ws;
  final String remoteIp;

  /// The browser whose discovery tag opened this socket; its hello must
  /// name the same key.
  final String taggedId;
  _State _state = _State.hello;
  PairedBrowser? browser;
  FrameCipher? _cipher;
  Uint8List? _transcript;
  LinkSessionKeys? _keys;
  Timer? _deadline;
  Future<void> _chain = Future.value();
  Future<void> _sendChain = Future.value();
  late final _Bucket _gets = _Bucket(server.getBurst, server.getRefill);
  late final _Bucket _requests = _Bucket(server.requestBurst, server.requestRefill);
  late final _Bucket _files = _Bucket(server.fileBurst, server.fileRefill);
  bool _fileBusy = false;
  int _nextXfer = 1;
  LinkApprovalRequest? _pendingApproval;

  /// Locked mode: the vault was locked when this browser connected, so it
  /// is asked for its PIN (and then reads through [_lockedSource]).
  bool _lockedMode = false;

  /// Locked mode: the vault as this browser's PIN opened it (null otherwise).
  LinkDataSource? _lockedSource;

  /// Locked mode: the expected `bind` of the unlock message (section 9).
  Uint8List? _unlockBind;
  Timer? _idle;

  /// Locked mode: document titles from the last list, for the access log.
  final Map<String, String> _titles = {};

  bool get isReady => _state == _State.ready;

  /// Past the handshake (the browser proved its key and the pairing secret).
  bool get authenticated => _state == _State.approval || _state == _State.pin || _state == _State.ready;

  void start() {
    _deadline = Timer(server.handshakeTimeout, () => _fail('timeout'));
    ws.listen(
      (data) => _chain = _chain.then((_) => _onData(data)).catchError((Object e) {
        _fail(e is LinkProtocolException ? e.code : 'protocol');
      }),
      onDone: () => close(ws.closeCode ?? 1000),
      onError: (_) => close(1011),
      cancelOnError: true,
    );
  }

  void _sendPlainError(String code) {
    try {
      ws.add(jsonEncode({'t': 'error', 'code': code}));
    } catch (_) {}
  }

  void _fail(String code, {bool tellPeer = true}) {
    if (_state == _State.closed) return;
    if (tellPeer && _state.index <= _State.confirm.index) _sendPlainError(code);
    server._emit(LinkRejectedEvent(code, browser?.name));
    close(1008);
  }

  /// The vault locked under a normal connection: say so, then close.
  Future<void> closeLocked() async {
    if (_state == _State.ready) {
      await sendMessage({'type': 'locked'});
      await _sendChain;
    }
    close(1001);
  }

  void close(int code) {
    if (_state == _State.closed) return;
    _state = _State.closed;
    _deadline?.cancel();
    _idle?.cancel();
    final src = _lockedSource;
    _lockedSource = null;
    if (src is LinkWipeable) (src as LinkWipeable).wipe();
    _unlockBind = null;
    _titles.clear();
    _pendingApproval?.deny();
    try {
      ws.close(code);
    } catch (_) {}
    server._sessionClosed(this);
  }

  Future<bool> sendMessage(Map<String, Object?> m) {
    final cipher = _cipher;
    if (cipher == null || _state == _State.closed) return Future.value(false);
    final done = Completer<bool>();
    _sendChain = _sendChain.then((_) async {
      try {
        final frame = await cipher.seal(m);
        if (_state == _State.closed) return done.complete(false);
        ws.add(frame);
        done.complete(true);
      } catch (_) {
        done.complete(false);
      }
    });
    return done.future;
  }

  Map<String, Object?> _parseText(Object? data) {
    if (data is! String || data.length > 4096) {
      throw const LinkProtocolException('protocol', 'expected text');
    }
    final Object? m;
    try {
      m = jsonDecode(data);
    } on FormatException {
      throw const LinkProtocolException('protocol', 'bad json');
    }
    if (m is! Map<String, Object?>) throw const LinkProtocolException('protocol', 'bad json');
    return m;
  }

  Future<void> _onData(Object? data) async {
    switch (_state) {
      case _State.hello:
        await _onHello(_parseText(data));
      case _State.confirm:
        await _onConfirm(_parseText(data));
      case _State.approval:
        throw const LinkProtocolException('protocol', 'message before approval');
      case _State.pin:
        if (data is! List<int> || data.length > 4096) {
          throw const LinkProtocolException('protocol', 'expected binary frame');
        }
        await _onUnlock(await _cipher!.open(data));
      case _State.ready:
        if (data is! List<int> || data.length > server.maxMessage) {
          throw const LinkProtocolException('protocol', 'expected binary frame');
        }
        await _onRequest(await _cipher!.open(data));
      case _State.closed:
        return;
    }
  }

  Future<void> _onHello(Map<String, Object?> m) async {
    if (m['t'] != 'hello') throw const LinkProtocolException('protocol', 'expected hello');
    if (m['v'] != linkProtocolVersion) throw const LinkProtocolException('version');
    final extLong = b64uDecode(m['id'], linkKeyLength);
    final extEph = b64uDecode(m['e'], linkKeyLength);
    final extNonce = b64uDecode(m['n'], linkNonceLength);
    final b = await server.store.find(b64uEncode(extLong));
    if (b == null || b.id != taggedId || b.outdated) throw const LinkProtocolException('unknown_browser');
    browser = b;
    final SimpleKeyPair static = await server.identity.keyFor(b.id);
    final staticPub = await x25519PublicBytes(static);
    final SimpleKeyPair eph = await newX25519KeyPair();
    final ephPub = await x25519PublicBytes(eph);
    final phoneNonce = linkRandomBytes(linkNonceLength);
    final dh1 = await x25519(eph, extEph);
    final dh2 = await x25519(eph, extLong);
    final dh3 = await x25519(static, extEph);
    final t = buildTranscript(
      extLong: extLong,
      extEph: extEph,
      extNonce: extNonce,
      phoneStatic: staticPub,
      phoneEph: ephPub,
      phoneNonce: phoneNonce,
    );
    final keys = await deriveSessionKeys(dh1, dh2, dh3, b64uDecode(b.secret, linkKeyLength), t);
    _keys = keys;
    _transcript = t;
    if (_state == _State.closed) return;
    _state = _State.confirm;
    ws.add(jsonEncode({
      't': 'hello2',
      's': b64uEncode(staticPub),
      'e': b64uEncode(ephPub),
      'n': b64uEncode(phoneNonce),
      'c': b64uEncode(await confirmPhone(keys, t)),
    }));
  }

  Future<void> _onConfirm(Map<String, Object?> m) async {
    if (m['t'] != 'confirm') throw const LinkProtocolException('protocol', 'expected confirm');
    final got = b64uDecode(m['c'], 32);
    final want = await confirmExt(_keys!, _transcript!);
    if (!constantTimeEquals(got, want)) throw const LinkProtocolException('bad_confirm');
    _cipher = FrameCipher(sendKey: _keys!.p2e, recvKey: _keys!.e2p);
    final keys = _keys!, transcript = _transcript!;
    _keys = null;
    _transcript = null;
    _deadline?.cancel();
    if (server._sessions.where((x) => x != this && x.authenticated).length >= server.maxSessions) {
      await sendMessage({'type': 'error', 'code': 'busy'});
      await _sendChain;
      return close(1008);
    }
    if (!server.vaultOpen) {
      // Locked: only "Use while locked" browsers get here (the others get no
      // answer at all); the PIN replaces "Ask before connecting".
      final access = server.lockedAccess;
      if (access == null || !access.allows(browser!.id)) {
        await sendMessage({'type': 'error', 'code': 'locked'});
        await _sendChain;
        return close(1008);
      }
      _lockedMode = true;
      _unlockBind = await unlockBinding(keys, transcript);
      _state = _State.pin;
      _deadline = Timer(server.pinTimeout, () => _sendErrorAndClose('timeout'));
      await sendMessage({
        'type': 'pending',
        'why': 'pin',
        'left': access.attemptsLeft(browser!.id),
        'device': ?server._deviceLabel,
      });
      return;
    }
    _state = _State.approval;
    // "why" tells the extension what it is waiting for; future reasons
    // (e.g. unlocking the phone) can be added without a version bump.
    if (server._needsApproval(browser!)) {
      await sendMessage({'type': 'pending', 'why': 'approval', 'device': ?server._deviceLabel});
    }
    unawaited(_awaitApproval());
  }

  Future<void> _awaitApproval() async {
    final b = browser!;
    final automatic = !server._needsApproval(b);
    final bool ok;
    try {
      ok = await server._approve(b, (r) => _pendingApproval = r);
    } catch (_) {
      return _fail('denied');
    }
    _pendingApproval = null;
    if (_state != _State.approval) return;
    if (!ok) {
      server._emit(LinkRejectedEvent('denied', b.name));
      await sendMessage({'type': 'error', 'code': 'denied'});
      await _sendChain;
      close(1008);
      return;
    }
    _state = _State.ready;
    unawaited(server.store.touch(b.id).then((_) => server.pairingsChanged()).catchError((_) {}));
    await sendMessage({
      'type': 'ready',
      'phone': server.phoneName,
      'device': ?server._deviceLabel,
      'v': linkProtocolVersion,
      'features': ['files'],
      'now': DateTime.now().millisecondsSinceEpoch,
    });
    server._sessionReady(this, automatic: automatic);
  }

  Future<void> _reply(Object? rid, Map<String, Object?> body) => sendMessage({...body, 'rid': rid});

  Future<void> _sendErrorAndClose(String code) async {
    if (_state == _State.closed) return;
    server._emit(LinkRejectedEvent(code, browser?.name));
    await sendMessage({'type': 'error', 'code': code});
    await _sendChain;
    close(1008);
  }

  /// The unlock being handled (see [LinkServer.lockedAccessChanged]).
  Future<void>? _unlocking;

  Future<void> _onUnlock(Map<String, Object?> m) {
    final f = _handleUnlock(m);
    _unlocking = f.catchError((_) {}).whenComplete(() => _unlocking = null);
    return f;
  }

  /// `{"type":"unlock","bind":…,"pin":…,"remember":s}` or `{…,"ticket":…}`.
  Future<void> _handleUnlock(Map<String, Object?> m) async {
    if (m['type'] != 'unlock') throw const LinkProtocolException('protocol', 'expected unlock');
    final bind = _unlockBind;
    if (bind == null || !constantTimeEquals(b64uDecode(m['bind'], 32), bind)) {
      throw const LinkProtocolException('protocol', 'unlock not bound to this session');
    }
    final access = server.lockedAccess;
    final b = browser!;
    if (access == null || !access.allows(b.id)) return _sendErrorAndClose('not_enabled');
    final pin = m['pin'], ticketText = m['ticket'], remember = m['remember'];
    final ticket = ticketText == null ? null : b64uDecode(ticketText, 32);
    if ((pin == null) == (ticket == null) || (pin != null && pin is! String)) {
      throw const LinkProtocolException('protocol', 'unlock needs a pin or a ticket');
    }
    // A remembered ticket lasts at most 7 days, even when the access itself
    // never expires: the browser asks for the PIN again at least weekly.
    var keep = remember is int ? remember : 0;
    if (keep < 0 || keep > linkMaxTicketSeconds) keep = linkMaxTicketSeconds;
    final r = await access.unlock(b.id, b.name, pin: pin as String?, ticket: ticket, remember: keep);
    if (_state != _State.pin) {
      if (r is LinkUnlocked && r.source is LinkWipeable) (r.source as LinkWipeable).wipe();
      return;
    }
    switch (r) {
      case LinkUnlockRefused(fatal: true):
        await _sendErrorAndClose(r.code);
      case LinkUnlockRefused():
        _deadline?.cancel();
        _deadline = Timer(server.pinTimeout, () => _sendErrorAndClose('timeout'));
        await sendMessage({'type': 'pinError', 'code': r.code, 'left': ?r.left, 'wait': ?r.waitMs});
      case LinkUnlocked():
        _deadline?.cancel();
        _lockedSource = r.source;
        _unlockBind = null;
        _state = _State.ready;
        _touchIdle();
        unawaited(server.store.touch(b.id).then((_) => server.pairingsChanged()).catchError((_) {}));
        await sendMessage({
          'type': 'ready',
          'phone': server.phoneName,
          'device': ?server._deviceLabel,
          'v': linkProtocolVersion,
          'features': ['files', 'locked'],
          'locked': true,
          'now': DateTime.now().millisecondsSinceEpoch,
          if (r.ticket != null) 'ticket': b64uEncode(r.ticket!),
          if (r.ticket != null) 'ticketExpires': r.ticketExpires,
          'accessExpires': r.accessExpires,
        });
        server._sessionReady(this, automatic: true, locked: true);
    }
  }

  /// Locked mode: close (and wipe the key) after [LinkServer.lockedIdle]
  /// without a request.
  void _touchIdle() {
    if (_lockedSource == null) return;
    _idle?.cancel();
    _idle = Timer(server.lockedIdle, () => _sendErrorAndClose('idle'));
    server._keepAwake();
  }

  Future<void> _onRequest(Map<String, Object?> m) async {
    final rid = m['rid'];
    if (rid is! int) throw const LinkProtocolException('protocol', 'missing rid');
    if (!_requests.take()) {
      await _reply(rid, {'type': 'error', 'code': 'rate_limited'});
      return;
    }
    final locked = _lockedSource;
    final source = locked ?? server._source;
    if (locked != null) {
      if (!(server.lockedAccess?.allows(browser!.id) ?? false)) return _sendErrorAndClose('revoked');
      _touchIdle();
    } else {
      server._keepAwake();
    }
    if (source == null || !source.isAvailable) {
      await _reply(rid, {'type': 'error', 'code': 'locked'});
      if (locked == null) unawaited(server.vaultLocked());
      return;
    }
    switch (m['type']) {
      case 'ping':
        await _reply(rid, {'type': 'pong'});
      case 'list':
        final docs = await source.listDocs();
        if (locked != null) {
          _titles
            ..clear()
            ..addAll({for (final d in docs) d.id: d.title});
        }
        await _reply(rid, {
          'type': 'list',
          'docs': [for (final d in docs) d.toJson()],
        });
      case 'get':
        final docId = m['id'], path = m['path'];
        if (docId is! String || path is! String || docId.length > 256 || path.length > 2048) {
          await _reply(rid, {'type': 'error', 'code': 'bad_request'});
          return;
        }
        if (!_gets.take()) {
          await _reply(rid, {'type': 'error', 'code': 'rate_limited'});
          return;
        }
        final v = await source.value(docId, path);
        if (v == null) {
          await _reply(rid, {'type': 'error', 'code': 'not_found'});
          return;
        }
        await _reply(rid, {'type': 'value', 'label': v.label, 'value': v.value});
        server._emit(LinkValueSentEvent(browser!.name, v.label));
        if (locked != null) {
          final title = _titles[docId];
          server.lockedAccess?.accessed(browser!.id, browser!.name, title == null ? v.label : '$title › ${v.label}');
        }
      case 'getFile':
        await _onGetFile(rid, m, source);
      case 'bye':
        close(1000);
      default:
        await _reply(rid, {'type': 'error', 'code': 'unsupported'});
    }
  }

  Future<void> _onGetFile(int rid, Map<String, Object?> m, LinkDataSource source) async {
    final docId = m['id'], fileId = m['file'];
    if (docId is! String || fileId is! String || docId.length > 256 || fileId.length > 256) {
      await _reply(rid, {'type': 'error', 'code': 'bad_request'});
      return;
    }
    if (_fileBusy) {
      await _reply(rid, {'type': 'error', 'code': 'busy'});
      return;
    }
    if (!_files.take()) {
      await _reply(rid, {'type': 'error', 'code': 'rate_limited'});
      return;
    }
    final size = await source.fileSize(docId, fileId);
    if (size == null) {
      await _reply(rid, {'type': 'error', 'code': 'not_found'});
      return;
    }
    if (size > server.maxFileBytes) {
      await _reply(rid, {'type': 'error', 'code': 'too_large', 'size': size, 'max': server.maxFileBytes});
      return;
    }
    final f = await source.file(docId, fileId);
    if (f == null) {
      await _reply(rid, {'type': 'error', 'code': 'not_found'});
      return;
    }
    _fileBusy = true;
    // Not awaited: the request chain keeps serving pings/gets meanwhile.
    unawaited(() async {
      try {
        final ok = await sendFile(rid: rid, type: 'file', name: f.name, kind: f.kind, mime: f.mime, bytes: f.bytes);
        if (ok) {
          server._emit(LinkValueSentEvent(browser!.name, f.name));
          if (_lockedSource != null) server.lockedAccess?.accessed(browser!.id, browser!.name, f.name);
        }
      } finally {
        _fileBusy = false;
      }
    }());
  }

  /// Header frame, then `chunks` frames of [LinkServer.fileChunkBytes] raw
  /// bytes each (base64url in JSON). The receiver checks size and SHA-256.
  Future<bool> sendFile({
    int? rid,
    required String type,
    required String name,
    required String kind,
    required String mime,
    required Uint8List bytes,
  }) async {
    final xfer = _nextXfer++;
    final chunk = server.fileChunkBytes;
    final chunks = (bytes.length + chunk - 1) ~/ chunk;
    final hash = await Sha256().hash(bytes);
    final header = await sendMessage({
      'type': type,
      'rid': ?rid,
      'xfer': xfer,
      'name': name,
      'kind': kind,
      'mime': mime,
      'size': bytes.length,
      'sha256': b64uEncode(hash.bytes),
      'chunks': chunks,
    });
    if (!header) return false;
    for (var i = 0; i < chunks; i++) {
      if (_state == _State.closed) return false;
      final end = (i + 1) * chunk > bytes.length ? bytes.length : (i + 1) * chunk;
      final ok = await sendMessage({
        'type': 'chunk',
        'xfer': xfer,
        'i': i,
        'data': b64uEncode(Uint8List.sublistView(bytes, i * chunk, end)),
      });
      if (!ok) return false;
    }
    return true;
  }
}

/// A paired browser with its pairing secret and current mDNS labels.
class _Known {
  const _Known(this.browser, this.secret, this.labels);
  final PairedBrowser browser;
  final Uint8List secret;
  final Set<String> labels;
}

/// Longest a remembered-PIN ticket lasts (PROTOCOL.md section 9).
const int linkMaxTicketSeconds = 7 * 86400;
