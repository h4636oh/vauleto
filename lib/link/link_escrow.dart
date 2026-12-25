// Browser link "Use while locked": a paired browser may read the vault while
// Vauleto is locked, with a PIN typed in the extension. Specification:
// extension/PROTOCOL.md section 9.
//
// For each browser that has it on, the phone keeps one more copy of the
// database key ("link copy"), sealed so that opening it needs BOTH
//   (a) this phone's secure hardware: an HMAC-SHA256 Android Keystore key per
//       browser that needs no user authentication but can never leave the
//       Keystore (StrongBox if present, else the TEE; LinkEscrowStore.kt), and
//   (b) the PIN, stretched with Argon2id (per-browser random salt).
//
//   a    = Argon2id(PIN, salt)                    (64 MiB, 3 passes, 32 bytes)
//   h    = KeystoreHMAC(browser key, "vauleto-link pin v1" || a)
//   KEK  = HKDF-SHA256(ikm = h || a, salt, info = "vauleto-link escrow v1" || browser id)
//   copy = AES-256-GCM(KEK, dbKey, aad = "vauleto-link escrow v1" || browser id)
//
// Every PIN guess therefore costs an Argon2id run AND a call into this
// phone's Keystore; a copy of the app's files is useless elsewhere. The PIN
// is never stored. Wrong PINs are counted inside the sealed, MAC'd record
// (5 → the copy and its Keystore key are deleted), with a growing delay.
//
// "Remember on this browser" tickets work the same way with a random 256-bit
// ticket in place of the PIN (no Argon2id needed: it is already random). The
// phone keeps only the ticket-sealed copy, never the ticket.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartSha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'link_crypto.dart';
import 'link_data.dart';
import 'link_locked_source.dart';
import 'link_server.dart';

/// Wrong PINs in a row (across connections) before the copy is deleted.
const int linkEscrowMaxFailures = 5;

/// Most remembered-browser tickets kept per browser (newest win).
const int linkEscrowMaxTickets = 3;

const _pinLabel = 'vauleto-link pin v1';
const _escrowLabel = 'vauleto-link escrow v1';
const _ticketLabel = 'vauleto-link ticket v1';
const _recordLabel = 'vauleto-link record v1';

/// Argon2id cost, stored with each record so later versions can change it.
class EscrowKdf {
  const EscrowKdf({this.memoryKiB = 65536, this.iterations = 3, this.parallelism = 1});
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  Map<String, Object?> toJson() => {'m': memoryKiB, 't': iterations, 'p': parallelism};
  static EscrowKdf fromJson(Object? j) {
    if (j is! Map) return const EscrowKdf();
    return EscrowKdf(
      memoryKiB: (j['m'] as num?)?.toInt() ?? 65536,
      iterations: (j['t'] as num?)?.toInt() ?? 3,
      parallelism: (j['p'] as num?)?.toInt() ?? 1,
    );
  }
}

/// Delay before the next PIN try after [failures] wrong ones in a row.
Duration linkEscrowBackoff(int failures) => switch (failures) {
      <= 0 => Duration.zero,
      1 => const Duration(seconds: 2),
      2 => const Duration(seconds: 10),
      3 => const Duration(seconds: 30),
      _ => const Duration(seconds: 60),
    };

/// Why [pin] is not acceptable, or null. At least 6 characters (digits or
/// letters), at most 64; no repeated or straight runs like 111111 or 123456.
String? linkPinProblem(String pin) {
  if (pin.length < 6) return 'Use at least 6 characters';
  if (pin.length > 64) return 'Use at most 64 characters';
  if (pin.trim() != pin) return 'No spaces at the start or end';
  if (RegExp(r'^\d+$').hasMatch(pin)) {
    final d = pin.codeUnits;
    final same = d.every((c) => c == d.first);
    var up = true, down = true;
    for (var i = 1; i < d.length; i++) {
      if (d[i] != d[i - 1] + 1) up = false;
      if (d[i] != d[i - 1] - 1) down = false;
    }
    if (same || up || down) return 'Too easy to guess';
  }
  return null;
}

/// 0 weak (6-7 digits) · 1 fair (8+ digits or short mixed) · 2 strong.
int linkPinStrength(String pin) {
  if (linkPinProblem(pin) != null) return 0;
  final digitsOnly = RegExp(r'^\d+$').hasMatch(pin);
  if (digitsOnly) return pin.length >= 10 ? 1 : (pin.length >= 8 ? 1 : 0);
  return pin.length >= 10 ? 2 : 1;
}

// ------------------------------------------------------------- platform --

/// The hardware half (LinkEscrowStore.kt). Replaced in tests.
abstract class LinkEscrowPlatform {
  /// HMAC-SHA256 with the browser's Keystore key (created when [create]).
  /// Throws [LinkEscrowGone] when the key does not exist.
  Future<Uint8List> hmac(String id, Uint8List data, {bool create = false});

  /// "strongbox", "tee", "software" or null (no key).
  Future<String?> keyLevel(String id);
  Future<void> put(String id, String data, int? expiresAt);
  Future<String?> get(String id);
  Future<Map<String, String?>> all();

  /// Deletes the record and the Keystore key.
  Future<void> delete(String id);
  Future<void> deleteAll();
}

class LinkEscrowGone implements Exception {
  const LinkEscrowGone();
}

class MethodChannelLinkEscrowPlatform implements LinkEscrowPlatform {
  const MethodChannelLinkEscrowPlatform();
  static const channel = MethodChannel('com.h4636oh.vauleto/link_escrow');

  @override
  Future<Uint8List> hmac(String id, Uint8List data, {bool create = false}) async {
    try {
      return (await channel.invokeMethod<Uint8List>('hmac', {'id': id, 'data': data, 'create': create}))!;
    } on PlatformException catch (e) {
      if (e.code == 'gone') throw const LinkEscrowGone();
      rethrow;
    }
  }

  @override
  Future<String?> keyLevel(String id) async {
    final m = await channel.invokeMapMethod<String, Object?>('keyInfo', {'id': id});
    return m?['exists'] == true ? m!['level'] as String? : null;
  }

  @override
  Future<void> put(String id, String data, int? expiresAt) =>
      channel.invokeMethod('put', {'id': id, 'data': data, 'expiresAt': expiresAt});

  @override
  Future<String?> get(String id) => channel.invokeMethod<String>('get', {'id': id});

  @override
  Future<Map<String, String?>> all() async =>
      (await channel.invokeMapMethod<String, String?>('all')) ?? const {};

  @override
  Future<void> delete(String id) => channel.invokeMethod('delete', {'id': id});

  @override
  Future<void> deleteAll() => channel.invokeMethod('deleteAll');
}

// ------------------------------------------------------------ access log --

class LinkAccessEntry {
  const LinkAccessEntry(this.at, this.browser, this.what);
  final int at;
  final String browser;
  final String what;
  Map<String, Object?> toJson() => {'at': at, 'b': browser, 'w': what};
  static LinkAccessEntry? tryFromJson(Object? j) {
    if (j is! Map || j['at'] is! int || j['b'] is! String || j['w'] is! String) return null;
    return LinkAccessEntry(j['at'] as int, j['b'] as String, j['w'] as String);
  }
}

/// The last 50 locked-mode events, in Keystore-backed encrypted storage.
class LinkAccessLog {
  LinkAccessLog({this.max = 50});
  final int max;
  static const _key = 'vauleto_link_access_log_v1';
  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  List<LinkAccessEntry>? _memory; // tests: no secure storage
  Future<void> _chain = Future.value();

  /// Keep the log in memory only (tests).
  LinkAccessLog.memory({this.max = 50}) : _memory = [];

  Future<List<LinkAccessEntry>> all() async {
    if (_memory != null) return List.of(_memory!);
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return [];
      final j = jsonDecode(raw);
      if (j is! List) return [];
      return j.map(LinkAccessEntry.tryFromJson).whereType<LinkAccessEntry>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> add(String browser, String what, {DateTime? at}) => _chain = _chain.then((_) async {
        final e = LinkAccessEntry((at ?? DateTime.now()).millisecondsSinceEpoch, browser, what);
        final list = [e, ...await all()].take(max).toList();
        if (_memory != null) {
          _memory = list;
          return;
        }
        try {
          await _storage.write(key: _key, value: jsonEncode([for (final x in list) x.toJson()]));
        } catch (_) {}
      });

  Future<void> clear() async {
    if (_memory != null) {
      _memory = [];
      return;
    }
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
  }
}

// --------------------------------------------------------------- records --

class _Ticket {
  _Ticket(this.salt, this.copy, this.created, this.expiresAt);
  final Uint8List salt;
  final Uint8List copy;
  final int created;
  final int? expiresAt;

  Map<String, Object?> toJson() =>
      {'s': b64uEncode(salt), 'c': b64uEncode(copy), 'at': created, 'exp': expiresAt};
  static _Ticket? tryFromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return _Ticket(b64uDecode(j['s'], 32), b64uDecode(j['c']), j['at'] as int, j['exp'] as int?);
    } catch (_) {
      return null;
    }
  }
}

class _Record {
  _Record({
    required this.browserId,
    required this.created,
    required this.expiresAt,
    required this.salt,
    required this.copy,
    required this.kdf,
    this.failures = 0,
    this.lastAttempt,
    this.tickets = const [],
  });
  final String browserId;
  final int created;
  final int? expiresAt;
  final Uint8List salt;
  final Uint8List copy;
  final EscrowKdf kdf;
  final int failures;
  final int? lastAttempt;
  final List<_Ticket> tickets;

  _Record copyWith({int? failures, int? lastAttempt, List<_Ticket>? tickets}) => _Record(
        browserId: browserId,
        created: created,
        expiresAt: expiresAt,
        salt: salt,
        copy: copy,
        kdf: kdf,
        failures: failures ?? this.failures,
        lastAttempt: lastAttempt ?? this.lastAttempt,
        tickets: tickets ?? this.tickets,
      );

  Map<String, Object?> toJson() => {
        'v': 1,
        'id': browserId,
        'at': created,
        'exp': expiresAt,
        'salt': b64uEncode(salt),
        'copy': b64uEncode(copy),
        'kdf': kdf.toJson(),
        'fail': failures,
        'last': lastAttempt,
        'tickets': [for (final t in tickets) t.toJson()],
      };

  static _Record? tryFromJson(Object? j) {
    if (j is! Map || j['v'] != 1) return null;
    try {
      return _Record(
        browserId: j['id'] as String,
        created: j['at'] as int,
        expiresAt: j['exp'] as int?,
        salt: b64uDecode(j['salt'], 32),
        copy: b64uDecode(j['copy']),
        kdf: EscrowKdf.fromJson(j['kdf']),
        failures: j['fail'] as int,
        lastAttempt: j['last'] as int?,
        tickets: [for (final t in (j['tickets'] as List? ?? const [])) ?_Ticket.tryFromJson(t)],
      );
    } catch (_) {
      return null;
    }
  }
}

/// What the Browser link screen shows for a browser with "Use while locked".
class LinkEscrowInfo {
  const LinkEscrowInfo({
    required this.browserId,
    required this.created,
    required this.expiresAt,
    required this.failures,
    required this.remembered,
  });
  final String browserId;
  final int created;

  /// Null: never expires.
  final int? expiresAt;
  final int failures;

  /// Live "remember on this browser" tickets.
  final int remembered;
}

/// Storage id of a browser's record and Keystore key: no browser key in
/// file names, just a hash.
String linkEscrowId(String browserId) {
  final h = _sha256Sync(utf8.encode('vauleto-link escrow id v1:$browserId'));
  return h.sublist(0, 16).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

Uint8List _sha256Sync(List<int> data) => Uint8List.fromList(const DartSha256().hashSync(data).bytes);

Uint8List _cat(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

void _wipe(List<int>? b) {
  if (b is Uint8List) b.fillRange(0, b.length, 0);
}

Future<Uint8List> _argon2(String pin, List<int> salt, EscrowKdf kdf) {
  final s = Uint8List.fromList(salt);
  // Seconds of CPU: off the UI isolate.
  return Isolate.run(() async {
    final k = await Argon2id(
      memory: kdf.memoryKiB,
      iterations: kdf.iterations,
      parallelism: kdf.parallelism,
      hashLength: 32,
    ).deriveKeyFromPassword(password: pin, nonce: s);
    return Uint8List.fromList(await k.extractBytes());
  });
}

final _aes = AesGcm.with256bits();

Future<Uint8List> _hkdf(List<int> ikm, List<int> salt, List<int> info) async {
  final k = await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
      .deriveKey(secretKey: SecretKey(ikm), nonce: salt, info: info);
  return Uint8List.fromList(await k.extractBytes());
}

Future<Uint8List> _seal(List<int> kek, List<int> plain, List<int> aad) async {
  final box = await _aes.encrypt(plain, secretKey: SecretKey(kek), nonce: _aes.newNonce(), aad: aad);
  return box.concatenation();
}

/// Null when [kek] is wrong (tag mismatch).
Future<Uint8List?> _open(List<int> kek, List<int> sealed, List<int> aad) async {
  try {
    final box = SecretBox.fromConcatenation(sealed, nonceLength: 12, macLength: 16);
    return Uint8List.fromList(await _aes.decrypt(box, secretKey: SecretKey(kek), aad: aad));
  } catch (_) {
    return null;
  }
}

// ----------------------------------------------------------------- escrow --

/// Keeps the per-browser link copies and answers the link server's unlock
/// requests ([LinkLockedAccess]).
class LinkEscrow implements LinkLockedAccess {
  LinkEscrow({
    LinkEscrowPlatform? platform,
    this.kdf = const EscrowKdf(),
    DateTime Function()? clock,
    LinkAccessLog? log,
    LinkDataSource Function(Uint8List dbKey)? sourceFor,
    this.notify = _platformNotify,
  })  : platform = platform ?? const MethodChannelLinkEscrowPlatform(),
        clock = clock ?? DateTime.now,
        log = log ?? LinkAccessLog(),
        sourceFor = sourceFor ?? KeyedVaultLinkDataSource.new;

  static final LinkEscrow instance = LinkEscrow();

  final LinkEscrowPlatform platform;
  final EscrowKdf kdf;
  final DateTime Function() clock;
  final LinkAccessLog log;

  /// Builds the data source a locked-mode session reads through. It owns
  /// [dbKey] and must wipe it when the session ends.
  final LinkDataSource Function(Uint8List dbKey) sourceFor;

  /// Posts `title` / `text` as a notification (generic on the lock screen).
  final Future<void> Function(String title, String text) notify;

  static const _channel = MethodChannel('com.h4636oh.vauleto/link');
  static Future<void> _platformNotify(String title, String text) async {
    try {
      await _channel.invokeMethod('notifyAccess', {'title': title, 'text': text});
    } catch (_) {}
  }

  /// Browsers with "Use while locked" on (by browser id). Updated on every
  /// change; the link server and the Browser link screen listen to it.
  final ValueNotifier<Map<String, LinkEscrowInfo>> browsers = ValueNotifier(const {});

  final Map<String, Future<void>> _serial = {};

  int get _now => clock().millisecondsSinceEpoch;

  Future<T> _one<T>(String id, Future<T> Function() f) {
    final prev = _serial[id] ?? Future.value();
    final c = Completer<T>();
    final next = prev.then((_) async {
      try {
        c.complete(await f());
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    _serial[id] = next;
    return c.future;
  }

  // ---- records ----

  Future<String> _mac(String id, String body) async =>
      b64uEncode(await platform.hmac(id, Uint8List.fromList(utf8.encode('$_recordLabel\u0000$body'))));

  Future<void> _write(_Record r) async {
    final id = linkEscrowId(r.browserId);
    final body = jsonEncode(r.toJson());
    await platform.put(id, jsonEncode({'body': body, 'mac': await _mac(id, body)}), r.expiresAt);
  }

  /// The record if present and intact (sealed by the Keystore, MAC checks
  /// out, names [browserId]); anything else is deleted and null returned.
  Future<_Record?> _read(String browserId) async {
    final id = linkEscrowId(browserId);
    final raw = await platform.get(id);
    if (raw == null) return null;
    final r = await _parse(id, raw);
    if (r == null || r.browserId != browserId) {
      await platform.delete(id);
      return null;
    }
    return r;
  }

  Future<_Record?> _parse(String id, String? raw) async {
    if (raw == null) return null;
    try {
      final outer = jsonDecode(raw) as Map;
      final body = outer['body'] as String;
      final mac = b64uDecode(outer['mac'], 32);
      if (!constantTimeEquals(mac, b64uDecode(await _mac(id, body), 32))) return null;
      return _Record.tryFromJson(jsonDecode(body));
    } on LinkEscrowGone {
      return null;
    } catch (_) {
      return null;
    }
  }

  bool _expired(int? at) => at != null && at <= _now;

  LinkEscrowInfo _info(_Record r) => LinkEscrowInfo(
        browserId: r.browserId,
        created: r.created,
        expiresAt: r.expiresAt,
        failures: r.failures,
        remembered: r.tickets.where((t) => !_expired(t.expiresAt)).length,
      );

  void _publish(String browserId, _Record? r) {
    final m = Map.of(browsers.value);
    if (r == null) {
      m.remove(browserId);
    } else {
      m[browserId] = _info(r);
    }
    browsers.value = Map.unmodifiable(m);
  }

  /// Reads all records: drops expired or damaged ones and those of browsers
  /// that are no longer paired ([paired], when given).
  Future<void> load({Set<String>? paired}) async {
    final m = <String, LinkEscrowInfo>{};
    final Map<String, String?> all;
    try {
      all = await platform.all();
    } catch (_) {
      return;
    }
    for (final e in all.entries) {
      final r = await _parse(e.key, e.value);
      if (r == null || linkEscrowId(r.browserId) != e.key || _expired(r.expiresAt) ||
          (paired != null && !paired.contains(r.browserId))) {
        await platform.delete(e.key);
        continue;
      }
      m[r.browserId] = _info(r);
    }
    browsers.value = Map.unmodifiable(m);
  }

  // ---- turning it on and off ----

  /// Turns "Use while locked" on for [browserId]: seals [dbKey] under [pin]
  /// and a new Keystore key, and proves the copy opens. [lifetime] null:
  /// never expires. Replaces an earlier copy (new PIN). Wipes [dbKey].
  /// Returns where the key lives ("strongbox", "tee", "software").
  Future<String?> enable({
    required String browserId,
    required String browserName,
    required String pin,
    required Uint8List dbKey,
    Duration? lifetime,
  }) =>
      _one(browserId, () async {
        final problem = linkPinProblem(pin);
        if (problem != null) throw ArgumentError(problem);
        final id = linkEscrowId(browserId);
        Uint8List? a, kek, check;
        try {
          await platform.delete(id); // a new PIN means a new Keystore key, too
          final salt = linkRandomBytes(32);
          a = await _argon2(pin, salt, kdf);
          final h = await platform.hmac(id, _cat([utf8.encode(_pinLabel), a]), create: true);
          final aad = _cat([utf8.encode(_escrowLabel), utf8.encode(browserId)]);
          kek = await _hkdf(_cat([h, a]), salt, aad);
          final copy = await _seal(kek, dbKey, aad);
          check = await _open(kek, copy, aad);
          if (check == null || !constantTimeEquals(check, dbKey)) {
            throw StateError('The protected copy did not open; nothing was changed');
          }
          final now = _now;
          final r = _Record(
            browserId: browserId,
            created: now,
            expiresAt: lifetime == null ? null : now + lifetime.inMilliseconds,
            salt: salt,
            copy: copy,
            kdf: kdf,
          );
          await _write(r);
          _publish(browserId, r);
          await log.add(browserName, 'Use while locked turned on');
          return await platform.keyLevel(id);
        } catch (_) {
          await platform.delete(id);
          _publish(browserId, null);
          rethrow;
        } finally {
          _wipe(a);
          _wipe(kek);
          _wipe(check);
          _wipe(dbKey);
        }
      });

  /// Turns it off for [browserId]: deletes the copy, its tickets and its
  /// Keystore key ([why] goes to the access log).
  Future<void> disable(String browserId, {String? browserName, String why = 'Use while locked turned off'}) =>
      _one(browserId, () async {
        final had = browsers.value.containsKey(browserId);
        await platform.delete(linkEscrowId(browserId));
        _publish(browserId, null);
        if (had && browserName != null) await log.add(browserName, why);
      });

  /// Deletes every copy ("Stop browser access while locked").
  Future<void> disableAll() async {
    await platform.deleteAll();
    if (browsers.value.isNotEmpty) await log.add('All browsers', 'Use while locked turned off');
    browsers.value = const {};
  }

  /// Forgets "remember on this browser" for [browserId] (the PIN is asked again).
  Future<void> forgetRemembered(String browserId) => _one(browserId, () async {
        final r = await _read(browserId);
        if (r == null) return _publish(browserId, null);
        final next = r.copyWith(tickets: const []);
        await _write(next);
        _publish(browserId, next);
      });

  // ---- LinkLockedAccess ----

  @override
  bool allows(String browserId) {
    final i = browsers.value[browserId];
    if (i == null) return false;
    if (_expired(i.expiresAt)) {
      unawaited(disable(browserId, why: 'Expired'));
      return false;
    }
    return true;
  }

  @override
  bool get any => browsers.value.keys.any(allows);

  @override
  int attemptsLeft(String browserId) =>
      linkEscrowMaxFailures - (browsers.value[browserId]?.failures ?? linkEscrowMaxFailures);

  @override
  Future<LinkUnlockResult> unlock(
    String browserId,
    String browserName, {
    String? pin,
    Uint8List? ticket,
    int remember = 0,
  }) =>
      _one(browserId, () async {
        final r = await _read(browserId);
        if (r == null) {
          _publish(browserId, null);
          return const LinkUnlockRefused('not_enabled', fatal: true);
        }
        if (_expired(r.expiresAt)) {
          await platform.delete(linkEscrowId(browserId));
          _publish(browserId, null);
          await log.add(browserName, 'Use while locked expired');
          return const LinkUnlockRefused('expired', fatal: true);
        }
        final aadEscrow = _cat([utf8.encode(_escrowLabel), utf8.encode(browserId)]);
        final aadTicket = _cat([utf8.encode(_ticketLabel), utf8.encode(browserId)]);
        final id = linkEscrowId(browserId);

        if (ticket != null) {
          final live = r.tickets.where((t) => !_expired(t.expiresAt)).toList();
          for (final t in live) {
            Uint8List? kek;
            try {
              final h = await platform.hmac(id, _cat([utf8.encode(_ticketLabel), ticket]));
              kek = await _hkdf(_cat([h, ticket]), t.salt, aadTicket);
              final key = await _open(kek, t.copy, aadTicket);
              if (key != null) {
                if (live.length != r.tickets.length) await _write(r.copyWith(tickets: live));
                await log.add(browserName, 'Connected while locked (remembered)');
                return LinkUnlocked(sourceFor(key), ticketExpires: t.expiresAt, accessExpires: r.expiresAt);
              }
            } on LinkEscrowGone {
              await platform.delete(id);
              _publish(browserId, null);
              return const LinkUnlockRefused('not_enabled', fatal: true);
            } finally {
              _wipe(kek);
            }
          }
          // Not ours (forgotten, expired, or from an earlier copy): the
          // browser drops it and asks for the PIN. Not a PIN attempt.
          return LinkUnlockRefused('bad_ticket', left: linkEscrowMaxFailures - r.failures);
        }

        if (pin == null || pin.isEmpty || pin.length > 64) {
          return LinkUnlockRefused('bad_request', left: linkEscrowMaxFailures - r.failures);
        }
        final now = _now;
        final wait = (r.lastAttempt ?? 0) + linkEscrowBackoff(r.failures).inMilliseconds - now;
        if (r.failures > 0 && wait > 0) {
          return LinkUnlockRefused('try_later', left: linkEscrowMaxFailures - r.failures, waitMs: wait);
        }
        // Count the attempt before trying it, so killing the app mid-way
        // cannot give free guesses; a right PIN resets it below.
        final counted = r.copyWith(failures: r.failures + 1, lastAttempt: now);
        await _write(counted);
        _publish(browserId, counted);

        Uint8List? a, kek, key;
        try {
          a = await _argon2(pin, r.salt, r.kdf);
          final Uint8List h;
          try {
            h = await platform.hmac(id, _cat([utf8.encode(_pinLabel), a]));
          } on LinkEscrowGone {
            await platform.delete(id);
            _publish(browserId, null);
            return const LinkUnlockRefused('not_enabled', fatal: true);
          }
          kek = await _hkdf(_cat([h, a]), r.salt, aadEscrow);
          key = await _open(kek, r.copy, aadEscrow);
        } finally {
          _wipe(a);
          _wipe(kek);
        }

        if (key == null) {
          final failures = counted.failures;
          if (failures >= linkEscrowMaxFailures) {
            await platform.delete(id);
            _publish(browserId, null);
            await log.add(browserName, 'Too many wrong PINs: Use while locked turned off');
            unawaited(notify('Browser access while locked turned off',
                '$browserName entered a wrong PIN $linkEscrowMaxFailures times. Turn it on again in Browser link.'));
            return const LinkUnlockRefused('pin_locked', fatal: true);
          }
          await log.add(browserName, 'Wrong PIN');
          unawaited(notify('Wrong PIN from $browserName',
              '${linkEscrowMaxFailures - failures} tries left before browser access while locked turns off'));
          return LinkUnlockRefused('wrong_pin',
              left: linkEscrowMaxFailures - failures, waitMs: linkEscrowBackoff(failures).inMilliseconds);
        }

        // Right PIN.
        var next = counted.copyWith(failures: 0);
        Uint8List? newTicket;
        int? ticketExpires;
        if (remember != 0) {
          final want = remember < 0 ? null : now + remember * 1000;
          // Never longer than the access itself.
          ticketExpires = r.expiresAt == null ? want : (want == null || want > r.expiresAt! ? r.expiresAt : want);
          newTicket = linkRandomBytes(32);
          final salt = linkRandomBytes(32);
          final h = await platform.hmac(id, _cat([utf8.encode(_ticketLabel), newTicket]));
          final tkek = await _hkdf(_cat([h, newTicket]), salt, aadTicket);
          final copy = await _seal(tkek, key, aadTicket);
          _wipe(tkek);
          final keep = [
            ...r.tickets.where((t) => !_expired(t.expiresAt)),
            _Ticket(salt, copy, now, ticketExpires),
          ];
          next = next.copyWith(tickets: keep.sublist(keep.length > linkEscrowMaxTickets ? keep.length - linkEscrowMaxTickets : 0));
        }
        await _write(next);
        _publish(browserId, next);
        await log.add(browserName, newTicket == null ? 'Connected while locked (PIN)' : 'Connected while locked (PIN, remembered)');
        return LinkUnlocked(
          sourceFor(key),
          ticket: newTicket,
          ticketExpires: ticketExpires,
          accessExpires: r.expiresAt,
        );
      });

  @override
  void accessed(String browserId, String browserName, String what) {
    unawaited(log.add(browserName, what));
    unawaited(notify('$browserName used $what', 'While Vauleto was locked'));
  }
}
