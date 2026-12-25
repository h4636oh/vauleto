// Vauleto Link: WebSocket upgrade with a size limit that is enforced while
// the bytes arrive (PROTOCOL.md section 2, "Other transport rules").
//
// dart:io's WebSocket collects a whole message (all its fragments) in memory
// before handing it over, and its own `maxPayloadLength` is fixed at upgrade
// time and checked per frame only. The server needs a small limit before the
// handshake and a larger one after it, counted over all fragments of a
// message. So the server upgrades by hand and gives `WebSocket` a socket
// whose incoming bytes pass through [LinkFrameGuard], which reads only the
// frame headers and closes the connection as soon as a frame or message is
// announced larger than allowed: nothing over the limit is ever buffered.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Sha1;

/// Thrown into the WebSocket's stream when a peer exceeds the limit.
class LinkFrameTooLarge implements Exception {
  const LinkFrameTooLarge(this.size, this.limit);
  final int size;
  final int limit;
  @override
  String toString() => 'LinkFrameTooLarge($size > $limit)';
}

/// Watches client-to-server WebSocket frames (RFC 6455 section 5.2) without
/// changing them. [limit] is read for every frame, so it can grow once the
/// peer has authenticated.
class LinkFrameGuard {
  LinkFrameGuard(this.limit);

  final int Function() limit;
  final List<int> _header = [];
  int _skip = 0;
  int _message = 0;

  /// Checks [data]; throws [LinkFrameTooLarge] on the first frame (or
  /// message, counting continuation frames) over [limit], and for control
  /// frames over 125 bytes.
  void check(List<int> data) {
    var i = 0;
    while (i < data.length) {
      if (_skip > 0) {
        final n = _skip < data.length - i ? _skip : data.length - i;
        _skip -= n;
        i += n;
        continue;
      }
      _header.add(data[i++]);
      if (_header.length < 2) continue;
      final len7 = _header[1] & 0x7f;
      final masked = (_header[1] & 0x80) != 0;
      final ext = len7 == 126 ? 2 : (len7 == 127 ? 8 : 0);
      if (_header.length < 2 + ext + (masked ? 4 : 0)) continue;
      var len = len7;
      if (ext == 2) {
        len = (_header[2] << 8) | _header[3];
      } else if (ext == 8) {
        len = 0;
        for (var k = 2; k < 10; k++) {
          if (len > (1 << 44)) throw LinkFrameTooLarge(len, limit());
          len = len * 256 + _header[k];
        }
      }
      final opcode = _header[0] & 0x0f;
      final fin = (_header[0] & 0x80) != 0;
      if (opcode >= 8) {
        if (len > 125) throw LinkFrameTooLarge(len, 125);
      } else {
        if (opcode != 0) _message = 0; // a new text/binary message
        _message += len;
        final max = limit();
        if (len > max || _message > max) throw LinkFrameTooLarge(_message, max);
        if (fin) _message = 0;
      }
      _header.clear();
      _skip = len;
    }
  }
}

/// A [Socket] whose incoming bytes are checked by [guard]; on a violation
/// the connection is destroyed at once.
class _GuardedSocket extends Stream<Uint8List> implements Socket {
  _GuardedSocket(this._socket, this.guard);

  final Socket _socket;
  final LinkFrameGuard guard;

  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return _socket.transform(StreamTransformer<Uint8List, Uint8List>.fromHandlers(
      handleData: (data, sink) {
        try {
          guard.check(data);
        } on LinkFrameTooLarge catch (e) {
          _socket.destroy();
          sink.addError(e);
          sink.close();
          return;
        }
        sink.add(data);
      },
    )).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding e) => _socket.encoding = e;
  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) => _socket.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  Future<void> flush() => _socket.flush();
  @override
  Future<void> close() => _socket.close();
  @override
  Future<void> get done => _socket.done;
  @override
  void destroy() => _socket.destroy();
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => _socket.writeAll(objects, separator);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  bool setOption(SocketOption option, bool enabled) => _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
}

const String _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// Upgrades [req] (already known to be a WebSocket upgrade) to a server-side
/// WebSocket without compression whose incoming frames are limited by
/// [limit]. [hardMax] is also given to dart:io as its per-frame limit.
Future<WebSocket> upgradeGuarded(HttpRequest req, {required int Function() limit, required int hardMax}) async {
  final key = req.headers.value('sec-websocket-key');
  if (key == null || req.headers.value('sec-websocket-version') != '13') {
    throw const WebSocketException('bad upgrade');
  }
  final digest = await Sha1().hash(utf8.encode('$key$_wsGuid'));
  final r = req.response
    ..statusCode = HttpStatus.switchingProtocols
    ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
    ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
    ..headers.set('Sec-WebSocket-Accept', base64Encode(digest.bytes))
    ..headers.contentLength = 0;
  final socket = await r.detachSocket();
  return WebSocket.fromUpgradedSocket(
    _GuardedSocket(socket, LinkFrameGuard(limit)),
    serverSide: true,
    compression: CompressionOptions.compressionOff,
    maxPayloadLength: hardMax,
  );
}
