// Vauleto Link: a minimal mDNS responder (RFC 6762) so a paired browser can
// reach the phone at `<label>-<random>.local` (PROTOCOL.md section 2).
//
// It only ANSWERS: it never announces, probes or browses, and it answers only
// A/AAAA/ANY questions for the labels of paired browsers (derived from their
// pairing secrets, so they mean nothing to anyone else). Questions for any
// other name are ignored. It runs only while the link server runs.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

const int mdnsPort = 5353;
final InternetAddress mdnsGroup = InternetAddress('224.0.0.251');

const int _typeA = 1;
const int _typeAAAA = 28;
const int _typeNsec = 47;
const int _typeAny = 255;
const int _classIn = 1;

/// One question from a query packet.
class MdnsQuestion {
  /// Lowercase labels, e.g. ['0123456789abcdef-x1y2', 'local'].
  final List<String> labels;
  final int type;

  /// Unicast response requested (top bit of the class).
  final bool unicast;
  const MdnsQuestion(this.labels, this.type, this.unicast);
  String get name => labels.join('.');
}

/// A parsed query: [id] and the raw question section for legacy unicast replies.
class MdnsQuery {
  final int id;
  final List<MdnsQuestion> questions;
  const MdnsQuery(this.id, this.questions);
}

/// Parses a DNS query packet; null for responses, other opcodes or garbage.
MdnsQuery? parseMdnsQuery(Uint8List p) {
  if (p.length < 12 || p.length > 9000) return null;
  final bd = ByteData.sublistView(p);
  final id = bd.getUint16(0);
  final flags = bd.getUint16(2);
  if (flags & 0x8000 != 0) return null; // a response
  if ((flags >> 11) & 0xF != 0) return null; // opcode must be QUERY
  final qd = bd.getUint16(4);
  if (qd == 0 || qd > 32) return null;
  var o = 12;
  final out = <MdnsQuestion>[];
  for (var i = 0; i < qd; i++) {
    final r = _readName(p, o);
    if (r == null) return null;
    o = r.$2;
    if (o + 4 > p.length) return null;
    final type = bd.getUint16(o);
    final cls = bd.getUint16(o + 2);
    o += 4;
    if (cls & 0x7FFF != _classIn && cls & 0x7FFF != 255) continue;
    out.add(MdnsQuestion(r.$1, type, cls & 0x8000 != 0));
  }
  return MdnsQuery(id, out);
}

/// Reads a (possibly compressed) name at [o]; returns lowercase labels and the
/// offset after the name in the original position.
(List<String>, int)? _readName(Uint8List p, int o) {
  final labels = <String>[];
  int? end;
  var jumps = 0;
  var total = 0;
  while (true) {
    if (o >= p.length) return null;
    final len = p[o];
    if (len == 0) {
      end ??= o + 1;
      break;
    }
    if (len & 0xC0 == 0xC0) {
      if (o + 1 >= p.length || ++jumps > 16) return null;
      end ??= o + 2;
      o = ((len & 0x3F) << 8) | p[o + 1];
      continue;
    }
    if (len & 0xC0 != 0) return null;
    if (o + 1 + len > p.length) return null;
    total += len + 1;
    if (total > 255) return null;
    labels.add(String.fromCharCodes(p.sublist(o + 1, o + 1 + len)).toLowerCase());
    o += 1 + len;
  }
  return (labels, end);
}

final RegExp _hostLabel = RegExp(r'^([0-9a-f]{16})(?:-[a-z0-9]{1,16})?$');

/// The pairing label a question asks for, when it is `<label>[-<suffix>].local`.
String? mdnsLabelOf(MdnsQuestion q) {
  if (q.labels.length != 2 || q.labels[1] != 'local') return null;
  return _hostLabel.firstMatch(q.labels[0])?.group(1);
}

void _writeName(BytesBuilder b, List<String> labels) {
  for (final l in labels) {
    final bytes = l.codeUnits;
    b.addByte(bytes.length);
    b.add(bytes);
  }
  b.addByte(0);
}

void _u16(BytesBuilder b, int v) => b
  ..addByte((v >> 8) & 0xFF)
  ..addByte(v & 0xFF);

void _u32(BytesBuilder b, int v) {
  _u16(b, (v >> 16) & 0xFFFF);
  _u16(b, v & 0xFFFF);
}

/// NSEC saying "this name has an A record and nothing else" (RFC 6762 §6.1),
/// so resolvers stop waiting for AAAA.
void _nsec(BytesBuilder b, List<String> name, int ttl, bool flush) {
  _writeName(b, name);
  _u16(b, _typeNsec);
  _u16(b, _classIn | (flush ? 0x8000 : 0));
  _u32(b, ttl);
  final rdata = BytesBuilder();
  _writeName(rdata, name);
  rdata.add([0, 1, 0x40]); // window 0, 1 byte, bit 1 = A
  final r = rdata.takeBytes();
  _u16(b, r.length);
  b.add(r);
}

/// Builds the answer to the matching [questions] (all for this phone) with
/// [ipv4]. [legacy]: reply to a one-shot querier from a port other than 5353
/// (RFC 6762 §6.7): echo the id and the questions, short TTL, no cache-flush.
Uint8List buildMdnsResponse({
  required int id,
  required List<MdnsQuestion> questions,
  required InternetAddress ipv4,
  required bool legacy,
}) {
  final ttl = legacy ? 10 : 120;
  final flush = !legacy;
  final answers = BytesBuilder();
  final additional = BytesBuilder();
  var an = 0, ar = 0;
  final doneA = <String>{}, doneNsec = <String>{};
  for (final q in questions) {
    final wantsA = q.type == _typeA || q.type == _typeAny;
    if (wantsA && doneA.add(q.name)) {
      _writeName(answers, q.labels);
      _u16(answers, _typeA);
      _u16(answers, _classIn | (flush ? 0x8000 : 0));
      _u32(answers, ttl);
      _u16(answers, 4);
      answers.add(ipv4.rawAddress);
      an++;
    }
    if (doneNsec.add(q.name)) {
      if (wantsA) {
        _nsec(additional, q.labels, ttl, flush);
        ar++;
      } else {
        _nsec(answers, q.labels, ttl, flush);
        an++;
      }
    }
  }
  final b = BytesBuilder();
  _u16(b, legacy ? id : 0);
  _u16(b, 0x8400); // response, authoritative
  _u16(b, legacy ? questions.length : 0);
  _u16(b, an);
  _u16(b, 0);
  _u16(b, ar);
  if (legacy) {
    for (final q in questions) {
      _writeName(b, q.labels);
      _u16(b, q.type);
      _u16(b, _classIn);
    }
  }
  b.add(answers.takeBytes());
  b.add(additional.takeBytes());
  return b.takeBytes();
}

/// Picks which of [ours] to announce to a querier at [from]: the one sharing
/// the longest prefix with it (same Wi-Fi), else the first.
InternetAddress? pickAddressFor(InternetAddress from, List<InternetAddress> ours) {
  if (ours.isEmpty) return null;
  final f = from.rawAddress;
  if (f.length != 4) return ours.first;
  var best = ours.first;
  var bestBits = -1;
  for (final a in ours) {
    final r = a.rawAddress;
    if (r.length != 4) continue;
    var bits = 0;
    for (var i = 0; i < 4; i++) {
      final x = r[i] ^ f[i];
      if (x != 0) {
        bits += 8 - x.bitLength;
        break;
      }
      bits += 8;
    }
    if (bits > bestBits) {
      bestBits = bits;
      best = a;
    }
  }
  return best;
}

/// Answers mDNS questions for the current pairing labels.
class MdnsResponder {
  MdnsResponder({
    required this.labels,
    required this.addresses,
    this.port = mdnsPort,
    this.joinGroup = true,
  });

  /// Current pairing labels (16 hex characters each).
  final FutureOr<Set<String>> Function() labels;

  /// This phone's IPv4 addresses to hand out, best first.
  final FutureOr<List<InternetAddress>> Function() addresses;
  final int port;

  /// Joins 224.0.0.251 (off in tests that query by unicast).
  final bool joinGroup;

  RawDatagramSocket? _socket;
  int answered = 0;

  bool get isRunning => _socket != null;

  /// The UDP port actually bound (differs from [port] when that is 0).
  int? get boundPort => _socket?.port;

  /// Binds the port (shared with the system's own mDNS stack via
  /// SO_REUSEADDR). Returns false when that is impossible; the link then
  /// simply works without the name.
  Future<bool> start() async {
    if (_socket != null) return true;
    RawDatagramSocket? s;
    for (final reusePort in [true, false]) {
      try {
        s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true, reusePort: reusePort);
        break;
      } catch (_) {
        continue;
      }
    }
    if (s == null) return false;
    _socket = s;
    s.multicastHops = 255; // RFC 6762 §11: receivers check TTL 255
    s.multicastLoopback = true;
    if (joinGroup) {
      var joined = false;
      try {
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
          try {
            s.joinMulticast(mdnsGroup, i);
            joined = true;
          } catch (_) {}
        }
      } catch (_) {}
      if (!joined) {
        try {
          s.joinMulticast(mdnsGroup);
        } catch (_) {}
      }
    }
    s.listen((ev) {
      if (ev == RawSocketEvent.read) {
        Datagram? d;
        while ((d = s!.receive()) != null) {
          unawaited(_onPacket(d!).catchError((_) {}));
        }
      }
    }, onError: (_) {});
    return true;
  }

  void stop() {
    _socket?.close();
    _socket = null;
  }

  Future<void> _onPacket(Datagram d) async {
    final q = parseMdnsQuery(d.data);
    if (q == null || q.questions.isEmpty) return;
    final mine = await labels();
    if (mine.isEmpty) return;
    final matching = [
      for (final x in q.questions)
        if (mine.contains(mdnsLabelOf(x)) && (x.type == _typeA || x.type == _typeAAAA || x.type == _typeAny)) x,
    ];
    if (matching.isEmpty) return;
    final ip = pickAddressFor(d.address, await addresses());
    final s = _socket;
    if (ip == null || s == null) return;
    final legacy = d.port != mdnsPort;
    final packet = buildMdnsResponse(id: q.id, questions: matching, ipv4: ip, legacy: legacy);
    answered++;
    if (legacy) {
      s.send(packet, d.address, d.port);
      return;
    }
    _setMulticastInterface(s, ip);
    s.send(packet, mdnsGroup, port);
    if (matching.any((x) => x.unicast)) s.send(packet, d.address, port);
  }

  /// IP_MULTICAST_IF, so the answer leaves through the Wi-Fi the question
  /// came from (and not, say, mobile data). Linux/Android option numbers.
  static void _setMulticastInterface(RawDatagramSocket s, InternetAddress ip) {
    if (!(Platform.isLinux || Platform.isAndroid)) return;
    try {
      s.setRawOption(RawSocketOption(RawSocketOption.levelIPv4, 32, Uint8List.fromList(ip.rawAddress)));
    } catch (_) {}
  }
}
