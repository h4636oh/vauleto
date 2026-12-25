// Vauleto Link protocol crypto, phone side. Mirrors extension/src/protocol.js;
// the specification is extension/PROTOCOL.md.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const int linkProtocolVersion = 1;
const int linkDefaultPort = 47123;
const String linkLabel = 'vauleto-link v1';
const int linkKeyLength = 32;
const int linkNonceLength = 32;

/// A protocol failure. [code] is sent to the peer for handshake errors.
class LinkProtocolException implements Exception {
  final String code;
  final String message;
  const LinkProtocolException(this.code, [this.message = '']);
  @override
  String toString() => 'LinkProtocolException($code${message.isEmpty ? '' : ': $message'})';
}

String b64uEncode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Strict base64url (no padding, no other characters) of [length] bytes.
Uint8List b64uDecode(Object? s, [int? length]) {
  if (s is! String || !RegExp(r'^[A-Za-z0-9_-]*$').hasMatch(s)) {
    throw const LinkProtocolException('protocol', 'bad base64url');
  }
  final Uint8List out;
  try {
    out = base64Url.decode(base64Url.normalize(s));
  } on FormatException {
    throw const LinkProtocolException('protocol', 'bad base64url');
  }
  if (length != null && out.length != length) {
    throw const LinkProtocolException('protocol', 'bad length');
  }
  return out;
}

final Random _rng = Random.secure();

Uint8List linkRandomBytes(int n) =>
    Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

/// Constant-time equality for byte strings of equal length.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

Uint8List _concat(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

/// label || 0x00 || extLong || extEph || extNonce || phoneEph || phoneNonce
Uint8List buildTranscript({
  required List<int> extLong,
  required List<int> extEph,
  required List<int> extNonce,
  required List<int> phoneEph,
  required List<int> phoneNonce,
}) =>
    _concat([utf8.encode(linkLabel), const [0], extLong, extEph, extNonce, phoneEph, phoneNonce]);

class LinkSessionKeys {
  final Uint8List e2p; // extension -> phone AES key
  final Uint8List p2e; // phone -> extension AES key
  final Uint8List macExt;
  final Uint8List macPhone;
  const LinkSessionKeys(this.e2p, this.p2e, this.macExt, this.macPhone);
}

final X25519 _x25519 = X25519();

Future<SimpleKeyPair> newX25519KeyPair() => _x25519.newKeyPair();

Future<Uint8List> x25519PublicBytes(SimpleKeyPair kp) async =>
    Uint8List.fromList((await kp.extractPublicKey()).bytes);

/// X25519(own, peer); rejects the all-zero result of low-order points.
Future<Uint8List> x25519(SimpleKeyPair own, List<int> peerPublic) async {
  final shared = await _x25519.sharedSecretKey(
    keyPair: own,
    remotePublicKey: SimplePublicKey(peerPublic, type: KeyPairType.x25519),
  );
  final bytes = Uint8List.fromList(await shared.extractBytes());
  if (bytes.every((b) => b == 0)) {
    throw const LinkProtocolException('protocol', 'low-order key');
  }
  return bytes;
}

/// HKDF-SHA256(ikm = dh1 || dh2, salt = pairing secret, info = transcript).
Future<LinkSessionKeys> deriveSessionKeys(
  List<int> dh1,
  List<int> dh2,
  List<int> secret,
  List<int> transcript,
) async {
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 128);
  final okm = Uint8List.fromList(await (await hkdf.deriveKey(
    secretKey: SecretKey(_concat([dh1, dh2])),
    nonce: secret,
    info: transcript,
  ))
      .extractBytes());
  return LinkSessionKeys(
    okm.sublist(0, 32),
    okm.sublist(32, 64),
    okm.sublist(64, 96),
    okm.sublist(96, 128),
  );
}

Future<Uint8List> hmacSha256(List<int> key, List<int> data) async {
  final mac = await Hmac.sha256().calculateMac(data, secretKey: SecretKey(key));
  return Uint8List.fromList(mac.bytes);
}

/// Bytes of the discovery tag (PROTOCOL.md section 2):
/// HMAC-SHA256(S, "vauleto-link probe v1")[0..16]. Proves knowledge of the
/// pairing secret without revealing it; the phone answers nothing else.
const int linkProbeTagLength = 16;
const int linkProbeNonceLength = 16;

Future<Uint8List> probeTag(List<int> secret) async =>
    (await hmacSha256(secret, utf8.encode('vauleto-link probe v1'))).sublist(0, linkProbeTagLength);

/// The phone's answer to a probe with [nonce]: HMAC-SHA256(S, "vauleto-link
/// probe reply v1" || nonce). Lets the extension tell its phone from any
/// other HTTP server on that address.
Future<Uint8List> probeProof(List<int> secret, List<int> nonce) =>
    hmacSha256(secret, _concat([utf8.encode('vauleto-link probe reply v1'), nonce]));

/// Authenticates the address the phone reports in a probe reply ("h"):
/// HMAC-SHA256(S, "vauleto-link probe addr v1" || nonce || utf8(h)).
Future<Uint8List> probeAddressProof(List<int> secret, List<int> nonce, String hostPort) =>
    hmacSha256(secret, _concat([utf8.encode('vauleto-link probe addr v1'), nonce, utf8.encode(hostPort)]));

/// Length in bytes of the mDNS name label (16 hex characters).
const int linkMdnsLabelBytes = 8;

/// The phone's mDNS host label for one pairing (PROTOCOL.md section 2):
/// lowercase hex of HMAC-SHA256(S, "vauleto-link mdns v1")[0..8]. Meaningless
/// to anyone without S; the extension looks up `<label>-<random>.local`.
Future<String> mdnsLabel(List<int> secret) async {
  final mac = await hmacSha256(secret, utf8.encode('vauleto-link mdns v1'));
  return mac.sublist(0, linkMdnsLabelBytes).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

Future<Uint8List> confirmExt(LinkSessionKeys k, List<int> transcript) =>
    hmacSha256(k.macExt, _concat([utf8.encode('ext'), transcript]));

Future<Uint8List> confirmPhone(LinkSessionKeys k, List<int> transcript) =>
    hmacSha256(k.macPhone, _concat([utf8.encode('phone'), transcript]));

/// AES-256-GCM frames, one key per direction. Frame = 8-byte big-endian
/// counter || ciphertext || 16-byte tag; nonce = 4 zero bytes || counter;
/// AAD = counter. Each direction's counter starts at 0 and must increase by
/// exactly one, so replayed, dropped or reordered frames are rejected.
class FrameCipher {
  FrameCipher({required List<int> sendKey, required List<int> recvKey})
      : _send = SecretKey(List<int>.unmodifiable(sendKey)),
        _recv = SecretKey(List<int>.unmodifiable(recvKey));

  final SecretKey _send;
  final SecretKey _recv;
  final AesGcm _aes = AesGcm.with256bits();
  int sendCounter = 0;
  int recvCounter = 0;

  static Uint8List _header(int counter) {
    final h = ByteData(8)..setUint64(0, counter);
    return h.buffer.asUint8List();
  }

  static Uint8List _nonce(List<int> header) => _concat([Uint8List(4), header]);

  Future<Uint8List> sealBytes(List<int> plain) async {
    final header = _header(sendCounter++);
    final box = await _aes.encrypt(plain, secretKey: _send, nonce: _nonce(header), aad: header);
    return _concat([header, box.cipherText, box.mac.bytes]);
  }

  Future<Uint8List> seal(Map<String, Object?> message) =>
      sealBytes(utf8.encode(jsonEncode(message)));

  Future<Uint8List> openBytes(List<int> frame) async {
    if (frame.length < 8 + 16) throw const LinkProtocolException('protocol', 'short frame');
    final header = Uint8List.fromList(frame.sublist(0, 8));
    final counter = ByteData.sublistView(header).getUint64(0);
    if (counter != recvCounter) throw const LinkProtocolException('replay', 'unexpected counter');
    final List<int> plain;
    try {
      plain = await _aes.decrypt(
        SecretBox(
          frame.sublist(8, frame.length - 16),
          nonce: _nonce(header),
          mac: Mac(frame.sublist(frame.length - 16)),
        ),
        secretKey: _recv,
        aad: header,
      );
    } on SecretBoxAuthenticationError {
      throw const LinkProtocolException('protocol', 'decrypt failed');
    }
    recvCounter++;
    return Uint8List.fromList(plain);
  }

  /// Decrypts and parses one message; throws [LinkProtocolException].
  Future<Map<String, Object?>> open(List<int> frame) async {
    final plain = await openBytes(frame);
    final Object? msg;
    try {
      msg = jsonDecode(utf8.decode(plain));
    } on FormatException {
      throw const LinkProtocolException('protocol', 'bad json');
    }
    if (msg is! Map<String, Object?> || msg['type'] is! String) {
      throw const LinkProtocolException('protocol', 'bad message');
    }
    return msg;
  }
}

/// Pairing data read from the extension's QR code.
class LinkPairingCode {
  final Uint8List extPub;
  final Uint8List secret;
  final String name;
  const LinkPairingCode(this.extPub, this.secret, this.name);

  String get id => b64uEncode(extPub);

  /// Parses `vauleto-pair:1:<b64u extPub>:<b64u secret>:<url-encoded name>`.
  /// Returns null for anything else.
  static LinkPairingCode? tryParse(String? text) {
    if (text == null) return null;
    final parts = text.trim().split(':');
    if (parts.length != 5 || parts[0] != 'vauleto-pair' || parts[1] != '$linkProtocolVersion') {
      return null;
    }
    try {
      final pub = b64uDecode(parts[2], linkKeyLength);
      final secret = b64uDecode(parts[3], linkKeyLength);
      var name = Uri.decodeComponent(parts[4]).replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
      if (name.isEmpty) name = 'Browser';
      if (name.length > 40) name = name.substring(0, 40);
      return LinkPairingCode(pub, secret, name);
    } on LinkProtocolException {
      return null;
    } on ArgumentError {
      return null; // bad percent-encoding
    } on FormatException {
      return null;
    }
  }
}

/// "Use while locked" (PROTOCOL.md section 9): ties the unlock message to
/// this handshake. HMAC-SHA256(macExt, "vauleto-link unlock v1" || T).
Future<Uint8List> unlockBinding(LinkSessionKeys k, List<int> transcript) =>
    hmacSha256(k.macExt, _concat([utf8.encode('vauleto-link unlock v1'), transcript]));
