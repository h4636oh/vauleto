// Vauleto Link: WebSocket server on the phone. Protocol: extension/PROTOCOL.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Sha256, SimpleKeyPair;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'link_crypto.dart';
import 'link_data.dart';
import 'link_mdns.dart';
import 'link_pairing.dart';

/// A browser that completed the handshake and was approved.
class LinkConnection {
  final int sessionId;
  final String browserId;
  final String name;
  final DateTime since;
  const LinkConnection(this.sessionId, this.browserId, this.name, this.since);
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
  const LinkConnectedEvent(this.name, {this.sessionId, this.automatic = false});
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

class LinkServerInfo {
  final int port;

  /// "host:port" of this phone, best first. The extension finds the phone
  /// by itself; these are only shown under "Having trouble?".
  final List<String> addresses;
  const LinkServerInfo(this.port, this.addresses);
}

/// Simple token bucket.
class _Bucket {
  _Bucket(this.capacity, this.refill) : _tokens = capacity.toDouble();
  final int capacity;
  final Duration refill; // time per token
  double _tokens;
  DateTime _last = DateTime.now();

  bool take() {
    final now = DateTime.now();
    _tokens = (_tokens + now.difference(_last).inMicroseconds / refill.inMicroseconds)
        .clamp(0, capacity.toDouble());
    _last = now;
    if (_tokens < 1) return false;
    _tokens -= 1;
    return true;
  }
}

class LinkServer {
  LinkServer({PairingStore? store}) : store = store ?? SecurePairingStore();

  /// The app's server.
  static final LinkServer instance = LinkServer();

  PairingStore store;

  /// Shown to the browser once connected.
  String phoneName = 'Vauleto';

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

  Duration approvalTimeout = const Duration(seconds: 60);
  Duration handshakeTimeout = const Duration(seconds: 15);
  int maxSessions = 4;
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
      server.idleTimeout = const Duration(seconds: 30);
      _http = server;
      server.listen(_onRequest, onError: (_) {});
      _watch = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!(_source?.isAvailable ?? false)) stop();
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
      labels: () async => {for (final k in await _probeTags(const Duration(seconds: 30))) k.label},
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
  DateTime _tagsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Call after pairing or removing a browser so the tag list is re-read
  /// at once (a removed browser's tag otherwise works for up to 30 s; a new
  /// one is picked up on its first probe anyway).
  void pairingsChanged() => _tags = null;

  /// Tags of all paired browsers, cached for up to [maxAge].
  Future<List<_Known>> _probeTags(Duration maxAge) async {
    final cached = _tags;
    if (cached != null && DateTime.now().difference(_tagsAt) < maxAge) return cached;
    return _tagsLoading ??= () async {
      try {
        final list = <_Known>[];
        for (final b in await store.all()) {
          final secret = b64uDecode(b.secret, linkKeyLength);
          list.add(_Known(b, await probeTag(secret), await mdnsLabel(secret)));
        }
        _tags = list;
        _tagsAt = DateTime.now();
        return list;
      } catch (_) {
        return const <_Known>[];
      } finally {
        _tagsLoading = null;
      }
    }();
  }

  /// The paired browser whose discovery tag is [k], or null. A miss re-reads
  /// the store (at most every 300 ms) so a browser paired a moment ago is
  /// found on its next probe.
  Future<PairedBrowser?> _browserForTag(String? k) async {
    if (k == null || k.length != 22) return null;
    final Uint8List got;
    try {
      got = b64uDecode(k, linkProbeTagLength);
    } on LinkProtocolException {
      return null;
    }
    PairedBrowser? match(List<_Known> tags) {
      PairedBrowser? hit;
      for (final k in tags) {
        if (constantTimeEquals(got, k.tag)) hit = k.browser;
      }
      return hit;
    }

    return match(await _probeTags(const Duration(seconds: 30))) ??
        match(await _probeTags(const Duration(milliseconds: 300)));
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
      final browser = await _browserForTag(query['k']);
      if (browser == null || _http == null) return await _silent(req);
      final upgrade = WebSocketTransformer.isUpgradeRequest(req);

      if (req.uri.path == '/v1/probe' && !upgrade) {
        final Uint8List nonce;
        try {
          nonce = b64uDecode(query['n'], linkProbeNonceLength);
        } on LinkProtocolException {
          return await _silent(req);
        }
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
      if (req.uri.path != '/v1' || !upgrade) return await _silent(req);
      if (_sessions.length >= maxSessions) {
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        return;
      }
      // No compression: compressing secrets next to attacker-influenced data
      // can leak them through sizes.
      final ws = await WebSocketTransformer.upgrade(req, compression: CompressionOptions.compressionOff);
      if (_http == null) {
        await ws.close(1001);
        return;
      }
      final s = _Session(this, _nextSessionId++, ws, browser.id);
      _sessions.add(s);
      s.start();
    } catch (_) {
      // Bad request or the client went away.
    }
  }

  void _emit(LinkEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _sessionReady(_Session s, {required bool automatic}) {
    connections.value = [
      ...connections.value,
      LinkConnection(s.id, s.browser!.id, s.browser!.name, DateTime.now()),
    ];
    _emit(LinkConnectedEvent(s.browser!.name, sessionId: s.id, automatic: automatic));
  }

  void _sessionClosed(_Session s) {
    _sessions.remove(s);
    if (connections.value.any((c) => c.sessionId == s.id)) {
      connections.value = connections.value.where((c) => c.sessionId != s.id).toList();
      _emit(LinkDisconnectedEvent(s.browser?.name ?? 'Browser'));
    }
  }

  /// Paired browsers connect without asking (scanning their code was the
  /// approval) unless the user turned on "Ask before connecting" for them.
  Future<bool> _approve(PairedBrowser b, void Function(LinkApprovalRequest) created) async {
    if (!b.ask || _trusted.contains(b.id)) return true;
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

enum _State { hello, confirm, approval, ready, closed }

class _Session {
  _Session(this.server, this.id, this.ws, this.taggedId);

  final LinkServer server;
  final int id;
  final WebSocket ws;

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

  bool get isReady => _state == _State.ready;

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

  void close(int code) {
    if (_state == _State.closed) return;
    _state = _State.closed;
    _deadline?.cancel();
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
      case _State.ready:
        if (data is! List<int> || data.length > 64 * 1024) {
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
    if (b == null || b.id != taggedId) throw const LinkProtocolException('unknown_browser');
    browser = b;
    final SimpleKeyPair eph = await newX25519KeyPair();
    final ephPub = await x25519PublicBytes(eph);
    final phoneNonce = linkRandomBytes(linkNonceLength);
    final dh1 = await x25519(eph, extEph);
    final dh2 = await x25519(eph, extLong);
    final t = buildTranscript(
      extLong: extLong,
      extEph: extEph,
      extNonce: extNonce,
      phoneEph: ephPub,
      phoneNonce: phoneNonce,
    );
    final keys = await deriveSessionKeys(dh1, dh2, b64uDecode(b.secret, linkKeyLength), t);
    _keys = keys;
    _transcript = t;
    if (_state == _State.closed) return;
    _state = _State.confirm;
    ws.add(jsonEncode({
      't': 'hello2',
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
    _keys = null;
    _transcript = null;
    _deadline?.cancel();
    _state = _State.approval;
    // "why" tells the extension what it is waiting for; future reasons
    // (e.g. unlocking the phone) can be added without a version bump.
    if (browser!.ask && !server._trusted.contains(browser!.id)) {
      await sendMessage({'type': 'pending', 'why': 'approval'});
    }
    unawaited(_awaitApproval());
  }

  Future<void> _awaitApproval() async {
    final b = browser!;
    final automatic = !b.ask;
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
    unawaited(server.store.touch(b.id).catchError((_) {}));
    await sendMessage({
      'type': 'ready',
      'phone': server.phoneName,
      'v': linkProtocolVersion,
      'features': ['files'],
    });
    server._sessionReady(this, automatic: automatic);
  }

  Future<void> _reply(Object? rid, Map<String, Object?> body) => sendMessage({...body, 'rid': rid});

  Future<void> _onRequest(Map<String, Object?> m) async {
    final rid = m['rid'];
    if (rid is! int) throw const LinkProtocolException('protocol', 'missing rid');
    if (!_requests.take()) {
      await _reply(rid, {'type': 'error', 'code': 'rate_limited'});
      return;
    }
    final source = server._source;
    if (source == null || !source.isAvailable) {
      await _reply(rid, {'type': 'error', 'code': 'locked'});
      unawaited(server.stop());
      return;
    }
    switch (m['type']) {
      case 'ping':
        await _reply(rid, {'type': 'pong'});
      case 'list':
        await _reply(rid, {
          'type': 'list',
          'docs': [for (final d in await source.listDocs()) d.toJson()],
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
        if (ok) server._emit(LinkValueSentEvent(browser!.name, f.name));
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

/// A paired browser with its discovery tag and mDNS label.
class _Known {
  const _Known(this.browser, this.tag, this.label);
  final PairedBrowser browser;
  final Uint8List tag;
  final String label;
}
