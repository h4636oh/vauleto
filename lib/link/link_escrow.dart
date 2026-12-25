// Browser link "Use while locked": a paired browser may read the vault while
// Vauleto is locked, with a PIN typed in the extension. Specification:
// extension/PROTOCOL.md section 9.
//
// For each browser that has it on, the phone keeps one more copy of the
// database key ("link copy"), sealed so that opening it needs BOTH
//   (a) this phone's secure hardware: an HMAC-SHA256 Android Keystore "PIN
//       key" per browser that needs no user authentication but can never
//       leave the Keystore (StrongBox if present, else the TEE;
//       LinkEscrowStore.kt), and
//   (b) the PIN, stretched with Argon2id (per-browser random salt).
//
//   a    = Argon2id(PIN, salt)                    (64 MiB, 3 passes, 32 bytes)
//   h    = KeystoreHMAC(PIN key gen g, "vauleto-link pin v1" || a)
//   KEK  = HKDF-SHA256(ikm = h || a, salt, info = "vauleto-link escrow v1" || browser id)
//   copy = AES-256-GCM(KEK, dbKey, aad = "vauleto-link escrow v1" || browser id)
//
// Every PIN guess therefore costs an Argon2id run AND a use of this phone's
// Keystore key; a copy of the app's files is useless elsewhere. The PIN is
// never stored.
//
// Limiting guesses (5 wrong PINs → the copy and its keys are deleted):
// - The count lives in the sealed, MAC'd record, with a growing delay.
// - Android 12+: the PIN key is created with a use limit
//   (setMaxUsageCount(linkEscrowMaxFailures + 1)): one use to seal, then at
//   most 5 PIN tries. Android's Keystore enforces and keeps that count, out
//   of reach of this app's files, so restoring an older record (lower count)
//   buys no guesses; the count of used tries is also read back from the
//   Keystore (KeyInfo) and wins over the record's. A right PIN re-seals the
//   copy under a new PIN key (next generation in its alias, fresh limit) and
//   deletes the old one, so an old record names a key that no longer exists.
// - Each record carries a sequence number; the highest written is kept apart
//   (sealed) and an older record is refused (catches file-level restores).
// - Time (expiry, delays) comes from a clock that cannot be set back: the
//   wall clock, but never less than the last time seen plus the uptime since
//   (elapsedRealtime, boot count).
//
// "Remember on this browser" tickets work the same way with a random 256-bit
// ticket in place of the PIN (no Argon2id, no use limit: nothing to guess),
// under a separate "aux" Keystore key that also MACs the records.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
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

/// Keystore use limit of a PIN key: one use to seal, then the PIN tries.
const int linkEscrowPinKeyUses = linkEscrowMaxFailures + 1;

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

/// The PIN rule, as shown in the setup page.
const linkPinRule = 'At least 8 characters with a letter, or at least 10 digits';

/// Why [pin] is not acceptable for a new copy, or null: at least 8
/// characters including a letter, or (digits only) at least 10 digits; at
/// most 64; no repeated or straight runs like 1111111111 or 0123456789.
String? linkPinProblem(String pin) {
  if (pin.length > 64) return 'Use at most 64 characters';
  if (pin.trim() != pin) return 'No spaces at the start or end';
  final digitsOnly = RegExp(r'^\d+$').hasMatch(pin);
  if (digitsOnly) {
    if (pin.length < 10) return 'Use at least 10 digits, or 8+ characters with a letter';
    final d = pin.codeUnits;
    final same = d.every((c) => c == d.first);
    var up = true, down = true;
    for (var i = 1; i < d.length; i++) {
      if (d[i] != d[i - 1] + 1) up = false;
      if (d[i] != d[i - 1] - 1) down = false;
    }
    if (same || up || down) return 'Too easy to guess';
    return null;
  }
  if (pin.length < 8) return 'Use at least 8 characters (with a letter), or 10+ digits';
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(pin)) return 'Add a letter, or use 10+ digits only';
  if (pin.runes.toSet().length == 1) return 'Too easy to guess';
  return null;
}

/// 0 not allowed · 1 fair (the minimum) · 2 strong (12+ mixed, 14+ digits).
int linkPinStrength(String pin) {
  if (linkPinProblem(pin) != null) return 0;
  final digitsOnly = RegExp(r'^\d+$').hasMatch(pin);
  return pin.length >= (digitsOnly ? 14 : 12) ? 2 : 1;
}

// ------------------------------------------------------------- platform --

/// Which of a browser's Keystore keys (LinkEscrowStore.kt): the use-limited
/// PIN key (by generation; 0 is [legacy]), the unlimited [aux] key (record
/// MAC, tickets), or the single key of records made before both existed.
enum LinkEscrowKey { pin, aux, legacy }

/// A PIN key as the Keystore describes it.
class LinkEscrowKeyInfo {
  const LinkEscrowKeyInfo(this.level, this.remaining);

  /// "strongbox", "tee" or "software".
  final String? level;

  /// Uses left: -1 no limit; null: the phone cannot limit uses (Android 11
  /// or older).
  final int? remaining;

  bool get limited => remaining != null && remaining! >= 0;
}

/// Time since boot (cannot be set) and the boot count (null if unknown).
class LinkUptime {
  const LinkUptime(this.elapsed, this.boot);
  final int elapsed;
  final int? boot;
}

/// The hardware half (LinkEscrowStore.kt). Replaced in tests.
abstract class LinkEscrowPlatform {
  /// HMAC-SHA256 with one of the browser's Keystore keys (created when
  /// [create]; PIN keys with [maxUses] where the phone supports it).
  /// Throws [LinkEscrowGone] when the key does not exist (or was used up,
  /// or the screen lock was removed: then the copy is already deleted).
  Future<Uint8List> hmac(String id, Uint8List data,
      {LinkEscrowKey key = LinkEscrowKey.legacy, int gen = 0, bool create = false, int? maxUses});

  /// The PIN key of generation [gen], or null when it does not exist.
  Future<LinkEscrowKeyInfo?> keyInfo(String id, int gen);

  /// Creates the key that dies with the screen lock; false if unsupported.
  Future<bool> guard(String id);

  /// Deletes all PIN keys of [id] but generation [keep].
  Future<void> prune(String id, int keep);

  Future<void> put(String id, String data, int? expiresAt);
  Future<String?> get(String id);
  Future<Map<String, String?>> all();

  /// Deletes the record and all its Keystore keys (and its high-water mark).
  Future<void> delete(String id);
  Future<void> deleteAll();

  /// Null when not available.
  Future<LinkUptime?> uptime();

  /// Small sealed values kept apart from the records ([key]: [a-z0-9_]).
  Future<String?> getMeta(String key);
  Future<void> putMeta(String key, String? data);
}

class LinkEscrowGone implements Exception {
  const LinkEscrowGone();
}

class MethodChannelLinkEscrowPlatform implements LinkEscrowPlatform {
  const MethodChannelLinkEscrowPlatform();
  static const channel = MethodChannel('com.h4636oh.vauleto/link_escrow');

  @override
  Future<Uint8List> hmac(String id, Uint8List data,
      {LinkEscrowKey key = LinkEscrowKey.legacy, int gen = 0, bool create = false, int? maxUses}) async {
    try {
      return (await channel.invokeMethod<Uint8List>('hmac', {
        'id': id,
        'data': data,
        'key': key.name,
        'gen': gen,
        'create': create,
        'maxUses': maxUses,
      }))!;
    } on PlatformException catch (e) {
      if (e.code == 'gone') throw const LinkEscrowGone();
      rethrow;
    }
  }

  @override
  Future<LinkEscrowKeyInfo?> keyInfo(String id, int gen) async {
    final m = await channel.invokeMapMethod<String, Object?>('keyInfo', {'id': id, 'gen': gen});
    if (m?['exists'] != true) return null;
    return LinkEscrowKeyInfo(m!['level'] as String?, (m['remaining'] as num?)?.toInt());
  }

  @override
  Future<bool> guard(String id) async => await channel.invokeMethod<String>('guard', {'id': id}) == 'ok';

  @override
  Future<void> prune(String id, int keep) => channel.invokeMethod('prune', {'id': id, 'keep': keep});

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

  @override
  Future<LinkUptime?> uptime() async {
    final m = await channel.invokeMapMethod<String, Object?>('uptime');
    final el = (m?['elapsed'] as num?)?.toInt();
    return el == null ? null : LinkUptime(el, (m!['boot'] as num?)?.toInt());
  }

  @override
  Future<String?> getMeta(String key) => channel.invokeMethod<String>('getMeta', {'key': key});

  @override
  Future<void> putMeta(String key, String? data) => channel.invokeMethod('putMeta', {'key': key, 'data': data});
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

const _keep = Object();

class _Record {
  _Record({
    required this.version,
    required this.browserId,
    required this.created,
    required this.expiresAt,
    required this.salt,
    required this.copy,
    required this.kdf,
    this.failures = 0,
    this.lastAttempt,
    this.lastElapsed,
    this.lastBoot,
    this.tickets = const [],
    this.gen = 0,
    this.seq = 0,
    this.hwBase,
    this.level,
    this.weak,
  });

  /// 1: one legacy Keystore key for everything; 2: use-limited PIN key
  /// (generation [gen]) and an aux key.
  final int version;
  final String browserId;
  final int created;
  final int? expiresAt;
  final Uint8List salt;
  final Uint8List copy;
  final EscrowKdf kdf;
  final int failures;

  /// Trusted time, uptime and boot of the last PIN try (for the delay).
  final int? lastAttempt;
  final int? lastElapsed;
  final int? lastBoot;
  final List<_Ticket> tickets;
  final int gen;

  /// Grows with every write; older records are refused.
  final int seq;

  /// Uses the PIN key had left right after sealing (null: no use limit).
  final int? hwBase;

  /// Where the PIN key lives ("strongbox", "tee", "software").
  final String? level;

  /// The PIN breaks today's rules (null: not known, set before them).
  final bool? weak;

  LinkEscrowKey get pinKey => version >= 2 ? LinkEscrowKey.pin : LinkEscrowKey.legacy;
  LinkEscrowKey get auxKey => version >= 2 ? LinkEscrowKey.aux : LinkEscrowKey.legacy;

  _Record copyWith({
    int? version,
    Uint8List? copy,
    int? failures,
    Object? lastAttempt = _keep,
    Object? lastElapsed = _keep,
    Object? lastBoot = _keep,
    List<_Ticket>? tickets,
    int? gen,
    int? seq,
    Object? hwBase = _keep,
    Object? level = _keep,
    bool? weak,
  }) =>
      _Record(
        version: version ?? this.version,
        browserId: browserId,
        created: created,
        expiresAt: expiresAt,
        salt: salt,
        copy: copy ?? this.copy,
        kdf: kdf,
        failures: failures ?? this.failures,
        lastAttempt: identical(lastAttempt, _keep) ? this.lastAttempt : lastAttempt as int?,
        lastElapsed: identical(lastElapsed, _keep) ? this.lastElapsed : lastElapsed as int?,
        lastBoot: identical(lastBoot, _keep) ? this.lastBoot : lastBoot as int?,
        tickets: tickets ?? this.tickets,
        gen: gen ?? this.gen,
        seq: seq ?? this.seq,
        hwBase: identical(hwBase, _keep) ? this.hwBase : hwBase as int?,
        level: identical(level, _keep) ? this.level : level as String?,
        weak: weak ?? this.weak,
      );

  Map<String, Object?> toJson() => {
        'v': version,
        'id': browserId,
        'at': created,
        'exp': expiresAt,
        'salt': b64uEncode(salt),
        'copy': b64uEncode(copy),
        'kdf': kdf.toJson(),
        'fail': failures,
        'last': lastAttempt,
        if (version >= 2) ...{
          'lastEl': lastElapsed,
          'lastBoot': lastBoot,
          'gen': gen,
          'seq': seq,
          'hw': hwBase,
          'lvl': level,
          'weak': weak,
        },
        'tickets': [for (final t in tickets) t.toJson()],
      };

  static _Record? tryFromJson(Object? j) {
    if (j is! Map || (j['v'] != 1 && j['v'] != 2)) return null;
    try {
      final v = j['v'] as int;
      return _Record(
        version: v,
        browserId: j['id'] as String,
        created: j['at'] as int,
        expiresAt: j['exp'] as int?,
        salt: b64uDecode(j['salt'], 32),
        copy: b64uDecode(j['copy']),
        kdf: EscrowKdf.fromJson(j['kdf']),
        failures: j['fail'] as int,
        lastAttempt: j['last'] as int?,
        lastElapsed: j['lastEl'] as int?,
        lastBoot: j['lastBoot'] as int?,
        tickets: [for (final t in (j['tickets'] as List? ?? const [])) ?_Ticket.tryFromJson(t)],
        gen: v >= 2 ? j['gen'] as int : 0,
        seq: (j['seq'] as int?) ?? 0,
        hwBase: j['hw'] as int?,
        level: j['lvl'] as String?,
        weak: j['weak'] as bool?,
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
    this.level,
    this.hardwareLimit = false,
    this.weakPin,
  });
  final String browserId;
  final int created;

  /// Null: never expires.
  final int? expiresAt;
  final int failures;

  /// Live "remember on this browser" tickets.
  final int remembered;

  /// Where the PIN key lives ("strongbox", "tee", "software"; null unknown).
  final String? level;

  /// The 5-try limit is also enforced by the Keystore (Android 12+).
  final bool hardwareLimit;

  /// True: the PIN breaks today's rules; null: set before them, not known.
  final bool? weakPin;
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

/// The lowest the true time can be, given the last trusted reading
/// ([lastTrusted] at uptime [lastElapsed], boot [lastBoot]), and now: the
/// wall clock [wall], uptime [up]. Setting the clock back cannot move it
/// back; within one boot it keeps counting with the uptime, and after a
/// reboot it adds at least the time since that boot.
@visibleForTesting
int linkTrustedNow({
  required int wall,
  LinkUptime? up,
  int? lastTrusted,
  int? lastElapsed,
  int? lastBoot,
}) {
  if (lastTrusted == null) return wall;
  var floor = lastTrusted;
  if (up != null && lastElapsed != null) {
    final rebooted = (up.boot != null && lastBoot != null && up.boot != lastBoot) || up.elapsed < lastElapsed;
    floor = rebooted ? lastTrusted + up.elapsed : lastTrusted + (up.elapsed - lastElapsed);
  }
  return math.max(wall, floor);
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
    this.pinProblem = linkPinProblem,
  })  : platform = platform ?? const MethodChannelLinkEscrowPlatform(),
        clock = clock ?? DateTime.now,
        log = log ?? LinkAccessLog(),
        sourceFor = sourceFor ?? KeyedVaultLinkDataSource.new;

  static final LinkEscrow instance = LinkEscrow();

  final LinkEscrowPlatform platform;
  final EscrowKdf kdf;

  /// The wall clock; see [_time] for the one that cannot be set back.
  final DateTime Function() clock;
  final LinkAccessLog log;

  /// Builds the data source a locked-mode session reads through. It owns
  /// [dbKey] and must wipe it when the session ends.
  final LinkDataSource Function(Uint8List dbKey) sourceFor;

  /// Posts `title` / `text` as a notification (generic on the lock screen).
  final Future<void> Function(String title, String text) notify;

  /// The rule a new PIN must meet ([linkPinProblem]). PINs set under older,
  /// weaker rules keep working (and are flagged).
  final String? Function(String pin) pinProblem;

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

  /// How far the trusted clock is ahead of the wall clock (last reading).
  int _skew = 0;

  /// Trusted time for synchronous checks ([allows]); [_time] is the real one.
  int get _now => clock().millisecondsSinceEpoch + _skew;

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

  /// Now, by a clock that setting the phone's clock back cannot move back
  /// ([linkTrustedNow]); remembers the reading for next time.
  Future<({int now, LinkUptime? up})> _time() async {
    final wall = clock().millisecondsSinceEpoch;
    LinkUptime? up;
    try {
      up = await platform.uptime();
    } catch (_) {}
    Map? last;
    try {
      final raw = await platform.getMeta('clock');
      if (raw != null) last = jsonDecode(raw) as Map;
    } catch (_) {}
    final now = linkTrustedNow(
      wall: wall,
      up: up,
      lastTrusted: (last?['t'] as num?)?.toInt(),
      lastElapsed: (last?['el'] as num?)?.toInt(),
      lastBoot: (last?['boot'] as num?)?.toInt(),
    );
    try {
      await platform.putMeta('clock', jsonEncode({'t': now, 'el': up?.elapsed, 'boot': up?.boot}));
    } catch (_) {}
    _skew = math.max(0, now - wall);
    return (now: now, up: up);
  }

  // ---- records ----

  Future<String> _mac(String id, LinkEscrowKey key, String body, {bool create = false}) async => b64uEncode(
      await platform.hmac(id, Uint8List.fromList(utf8.encode('$_recordLabel\u0000$body')), key: key, create: create));

  /// Highest sequence number written for [id] (kept apart from the record).
  Future<int> _hi(String id) async {
    try {
      return int.tryParse(await platform.getMeta('hi_$id') ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Writes [r] with the next sequence number; returns what was written.
  Future<_Record> _write(_Record r) async {
    final id = linkEscrowId(r.browserId);
    final v2 = r.version >= 2;
    final next = v2 ? r.copyWith(seq: math.max(r.seq, await _hi(id)) + 1) : r;
    final body = jsonEncode(next.toJson());
    await platform.put(id, jsonEncode({'body': body, 'mac': await _mac(id, next.auxKey, body, create: v2)}),
        next.expiresAt);
    // After the record: a crash in between leaves the mark behind, not ahead.
    if (v2) await platform.putMeta('hi_$id', '${next.seq}');
    return next;
  }

  /// The record if present and intact (sealed by the Keystore, MAC checks
  /// out, names [browserId], not older than the last one written); anything
  /// else is deleted and null returned.
  Future<_Record?> _read(String browserId, {String? browserName}) async {
    final id = linkEscrowId(browserId);
    final raw = await platform.get(id);
    if (raw == null) return null;
    final r = await _parse(id, raw);
    if (r == null || r.browserId != browserId || await _rolledBack(id, r, browserName ?? 'A browser')) {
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
      final r = _Record.tryFromJson(jsonDecode(body));
      if (r == null) return null;
      if (!constantTimeEquals(mac, b64uDecode(await _mac(id, r.auxKey, body), 32))) return null;
      return r;
    } on LinkEscrowGone {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// An older record than the last one written: someone restored files.
  Future<bool> _rolledBack(String id, _Record r, String browserName) async {
    if (r.version < 2 || r.seq >= await _hi(id)) return false;
    await log.add(browserName, 'An older copy was restored: Use while locked turned off');
    unawaited(notify('Browser access while locked turned off',
        'Its stored copy was replaced with an older one. Turn it on again in Browser link.'));
    return true;
  }

  /// Wrong PINs in a row: the record's count, or what the Keystore says was
  /// used of the PIN key's limit, whichever is more (restoring an older
  /// record cannot lower it). Null when the PIN key is gone.
  Future<int?> _failures(String id, _Record r) async {
    if (r.version < 2) return r.failures;
    final LinkEscrowKeyInfo? ki;
    try {
      ki = await platform.keyInfo(id, r.gen);
    } catch (_) {
      return r.failures;
    }
    if (ki == null) return null;
    final base = r.hwBase, left = ki.remaining;
    if (base == null || left == null || left < 0) return r.failures;
    return math.max(r.failures, base - left);
  }

  bool _expiredAt(int? at, int now) => at != null && at <= now;
  bool _expired(int? at) => _expiredAt(at, _now);

  LinkEscrowInfo _info(_Record r, [int? failures]) => LinkEscrowInfo(
        browserId: r.browserId,
        created: r.created,
        expiresAt: r.expiresAt,
        failures: failures ?? r.failures,
        remembered: r.tickets.where((t) => !_expired(t.expiresAt)).length,
        level: r.level,
        hardwareLimit: r.version >= 2 && r.hwBase != null,
        weakPin: r.weak,
      );

  void _publish(String browserId, _Record? r, [int? failures]) {
    final m = Map.of(browsers.value);
    if (r == null) {
      m.remove(browserId);
    } else {
      m[browserId] = _info(r, failures);
    }
    browsers.value = Map.unmodifiable(m);
  }

  /// Reads all records: drops expired, damaged or restored ones, those whose
  /// PIN key is gone and those of browsers that are no longer paired
  /// ([paired], when given).
  Future<void> load({Set<String>? paired}) async {
    final m = <String, LinkEscrowInfo>{};
    final Map<String, String?> all;
    try {
      all = await platform.all();
    } catch (_) {
      return;
    }
    final now = (await _time()).now;
    for (final e in all.entries) {
      final r = await _parse(e.key, e.value);
      if (r == null ||
          linkEscrowId(r.browserId) != e.key ||
          _expiredAt(r.expiresAt, now) ||
          (paired != null && !paired.contains(r.browserId)) ||
          await _rolledBack(e.key, r, 'A browser')) {
        await platform.delete(e.key);
        continue;
      }
      final failures = await _failures(e.key, r);
      if (failures == null || failures >= linkEscrowMaxFailures) {
        await platform.delete(e.key);
        continue;
      }
      if (r.version >= 2) {
        try {
          await platform.prune(e.key, r.gen); // keys left by an interrupted re-seal
        } catch (_) {}
      }
      m[r.browserId] = _info(r, failures);
    }
    browsers.value = Map.unmodifiable(m);
  }

  // ---- turning it on and off ----

  /// Turns "Use while locked" on for [browserId]: seals [dbKey] under [pin]
  /// and a new use-limited Keystore key, and proves the copy opens.
  /// [lifetime] null: never expires. Replaces an earlier copy (new PIN).
  /// Wipes [dbKey]. Returns what was set up (where the key lives, whether
  /// the try limit is enforced by the Keystore).
  Future<LinkEscrowInfo> enable({
    required String browserId,
    required String browserName,
    required String pin,
    required Uint8List dbKey,
    Duration? lifetime,
  }) =>
      _one(browserId, () async {
        final problem = pinProblem(pin);
        if (problem != null) {
          _wipe(dbKey);
          throw ArgumentError(problem);
        }
        final id = linkEscrowId(browserId);
        Uint8List? a, kek, check;
        try {
          await platform.delete(id); // a new PIN means new Keystore keys, too
          final now = (await _time()).now;
          final salt = linkRandomBytes(32);
          a = await _argon2(pin, salt, kdf);
          final h = await platform.hmac(id, _cat([utf8.encode(_pinLabel), a]),
              key: LinkEscrowKey.pin, gen: 1, create: true, maxUses: linkEscrowPinKeyUses);
          final aad = _cat([utf8.encode(_escrowLabel), utf8.encode(browserId)]);
          kek = await _hkdf(_cat([h, a]), salt, aad);
          final copy = await _seal(kek, dbKey, aad);
          check = await _open(kek, copy, aad);
          if (check == null || !constantTimeEquals(check, dbKey)) {
            throw StateError('The protected copy did not open; nothing was changed');
          }
          final ki = await platform.keyInfo(id, 1);
          try {
            await platform.guard(id);
          } catch (_) {}
          final r = await _write(_Record(
            version: 2,
            browserId: browserId,
            created: now,
            expiresAt: lifetime == null ? null : now + lifetime.inMilliseconds,
            salt: salt,
            copy: copy,
            kdf: kdf,
            gen: 1,
            hwBase: ki != null && ki.limited ? ki.remaining : null,
            level: ki?.level,
            weak: false,
          ));
          _publish(browserId, r);
          await log.add(browserName, 'Use while locked turned on');
          return _info(r);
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
  /// Keystore keys ([why] goes to the access log).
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
        final next = await _write(r.copyWith(tickets: const []));
        _publish(browserId, next, browsers.value[browserId]?.failures);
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

  Future<LinkUnlockRefused> _gone(String id, String browserId) async {
    await platform.delete(id);
    _publish(browserId, null);
    return const LinkUnlockRefused('not_enabled', fatal: true);
  }

  Future<LinkUnlockRefused> _locked(String id, String browserId, String browserName) async {
    await platform.delete(id);
    _publish(browserId, null);
    await log.add(browserName, 'Too many wrong PINs: Use while locked turned off');
    unawaited(notify('Browser access while locked turned off',
        '$browserName entered a wrong PIN $linkEscrowMaxFailures times. Turn it on again in Browser link.'));
    return const LinkUnlockRefused('pin_locked', fatal: true);
  }

  /// Milliseconds until the next PIN try is allowed. Within one boot by the
  /// uptime (the clock cannot shorten it), else by the trusted clock.
  int _wait(_Record r, int failures, int now, LinkUptime? up) {
    if (failures <= 0) return 0;
    final b = linkEscrowBackoff(failures).inMilliseconds;
    final el = r.lastElapsed;
    final sameBoot = up != null &&
        el != null &&
        up.elapsed >= el &&
        (up.boot == null || r.lastBoot == null || up.boot == r.lastBoot);
    if (sameBoot) return el + b - up.elapsed;
    return (r.lastAttempt ?? 0) + b - now;
  }

  /// After a right PIN: the same copy under a new PIN key (next generation,
  /// fresh use limit), so the used-up tries do not carry over and older
  /// records name a key that no longer exists. Null if that failed (the old
  /// key stays).
  Future<_Record?> _reseal(String id, _Record r, Uint8List a, Uint8List dbKey, List<int> aad) async {
    final gen = r.gen + 1;
    Uint8List? kek, check;
    try {
      final h = await platform.hmac(id, _cat([utf8.encode(_pinLabel), a]),
          key: LinkEscrowKey.pin, gen: gen, create: true, maxUses: linkEscrowPinKeyUses);
      kek = await _hkdf(_cat([h, a]), r.salt, aad);
      final copy = await _seal(kek, dbKey, aad);
      check = await _open(kek, copy, aad);
      if (check == null || !constantTimeEquals(check, dbKey)) throw StateError('re-seal');
      final ki = await platform.keyInfo(id, gen);
      if (r.version < 2) {
        try {
          await platform.guard(id);
        } catch (_) {}
      }
      return r.copyWith(
        version: 2,
        gen: gen,
        copy: copy,
        hwBase: ki != null && ki.limited ? ki.remaining : null,
        level: ki?.level,
        // Tickets of a legacy record hang off the legacy key, deleted next.
        tickets: r.version < 2 ? const [] : null,
      );
    } catch (_) {
      try {
        await platform.prune(id, r.gen);
      } catch (_) {}
      return null;
    } finally {
      _wipe(kek);
      _wipe(check);
    }
  }

  @override
  Future<LinkUnlockResult> unlock(
    String browserId,
    String browserName, {
    String? pin,
    Uint8List? ticket,
    int remember = 0,
  }) =>
      _one(browserId, () async {
        final r = await _read(browserId, browserName: browserName);
        if (r == null) {
          _publish(browserId, null);
          return const LinkUnlockRefused('not_enabled', fatal: true);
        }
        final t = await _time();
        final now = t.now;
        if (_expiredAt(r.expiresAt, now)) {
          await platform.delete(linkEscrowId(browserId));
          _publish(browserId, null);
          await log.add(browserName, 'Use while locked expired');
          return const LinkUnlockRefused('expired', fatal: true);
        }
        final aadEscrow = _cat([utf8.encode(_escrowLabel), utf8.encode(browserId)]);
        final aadTicket = _cat([utf8.encode(_ticketLabel), utf8.encode(browserId)]);
        final id = linkEscrowId(browserId);

        if (ticket != null) {
          final live = r.tickets.where((x) => !_expiredAt(x.expiresAt, now)).toList();
          if (live.isNotEmpty) {
            final Uint8List h;
            try {
              h = await platform.hmac(id, _cat([utf8.encode(_ticketLabel), ticket]), key: r.auxKey);
            } on LinkEscrowGone {
              return _gone(id, browserId);
            }
            for (final x in live) {
              Uint8List? kek;
              try {
                kek = await _hkdf(_cat([h, ticket]), x.salt, aadTicket);
                final key = await _open(kek, x.copy, aadTicket);
                if (key != null) {
                  if (live.length != r.tickets.length) await _write(r.copyWith(tickets: live));
                  await log.add(browserName, 'Connected while locked (remembered)');
                  return LinkUnlocked(sourceFor(key), ticketExpires: x.expiresAt, accessExpires: r.expiresAt);
                }
              } finally {
                _wipe(kek);
              }
            }
          }
          // Not ours (forgotten, expired, or from an earlier copy): the
          // browser drops it and asks for the PIN. Not a PIN attempt.
          return LinkUnlockRefused('bad_ticket', left: linkEscrowMaxFailures - r.failures);
        }

        final failures = await _failures(id, r);
        if (failures == null) return _gone(id, browserId);
        if (failures >= linkEscrowMaxFailures) return _locked(id, browserId, browserName);
        if (pin == null || pin.isEmpty || pin.length > 64) {
          return LinkUnlockRefused('bad_request', left: linkEscrowMaxFailures - failures);
        }
        final wait = _wait(r, failures, now, t.up);
        if (wait > 0) {
          _publish(browserId, r, failures);
          return LinkUnlockRefused('try_later', left: linkEscrowMaxFailures - failures, waitMs: wait);
        }
        // Count the attempt before trying it, so killing the app mid-way
        // cannot give free guesses; a right PIN resets it below. (The
        // Keystore's own use count backs this up on Android 12+.)
        final counted = await _write(r.copyWith(
          failures: failures + 1,
          lastAttempt: now,
          lastElapsed: t.up?.elapsed,
          lastBoot: t.up?.boot,
        ));
        _publish(browserId, counted);

        Uint8List? a, kek, key;
        try {
          a = await _argon2(pin, r.salt, r.kdf);
          final Uint8List h;
          try {
            h = await platform.hmac(id, _cat([utf8.encode(_pinLabel), a]), key: r.pinKey, gen: r.gen);
          } on LinkEscrowGone {
            return await _gone(id, browserId);
          }
          kek = await _hkdf(_cat([h, a]), r.salt, aadEscrow);
          key = await _open(kek, r.copy, aadEscrow);
          _wipe(kek);

          if (key == null) {
            final n = counted.failures;
            if (n >= linkEscrowMaxFailures) return await _locked(id, browserId, browserName);
            await log.add(browserName, 'Wrong PIN');
            unawaited(notify('Wrong PIN from $browserName',
                '${linkEscrowMaxFailures - n} tries left before browser access while locked turns off'));
            return LinkUnlockRefused('wrong_pin',
                left: linkEscrowMaxFailures - n, waitMs: linkEscrowBackoff(n).inMilliseconds);
          }

          // Right PIN: a fresh PIN key (and the record moves to version 2).
          final resealed = await _reseal(id, counted, a, key, aadEscrow);
          var next = (resealed ?? counted).copyWith(failures: 0, weak: pinProblem(pin) != null);
          Uint8List? newTicket;
          int? ticketExpires;
          if (remember != 0) {
            final want = remember < 0 ? null : now + remember * 1000;
            // Never longer than the access itself.
            ticketExpires =
                r.expiresAt == null ? want : (want == null || want > r.expiresAt! ? r.expiresAt : want);
            newTicket = linkRandomBytes(32);
            final salt = linkRandomBytes(32);
            final th = await platform.hmac(id, _cat([utf8.encode(_ticketLabel), newTicket]),
                key: next.auxKey, create: next.version >= 2);
            final tkek = await _hkdf(_cat([th, newTicket]), salt, aadTicket);
            final copy = await _seal(tkek, key, aadTicket);
            _wipe(tkek);
            final keep = [
              ...next.tickets.where((x) => !_expiredAt(x.expiresAt, now)),
              _Ticket(salt, copy, now, ticketExpires),
            ];
            next = next.copyWith(
                tickets: keep.sublist(keep.length > linkEscrowMaxTickets ? keep.length - linkEscrowMaxTickets : 0));
          }
          next = await _write(next);
          if (resealed != null) {
            try {
              await platform.prune(id, next.gen); // the old PIN key (or the legacy one)
            } catch (_) {}
          }
          _publish(browserId, next);
          await log.add(
              browserName, newTicket == null ? 'Connected while locked (PIN)' : 'Connected while locked (PIN, remembered)');
          final source = sourceFor(key);
          key = null; // owned by the source now
          return LinkUnlocked(
            source,
            ticket: newTicket,
            ticketExpires: ticketExpires,
            accessExpires: r.expiresAt,
          );
        } finally {
          _wipe(a);
          _wipe(kek);
          _wipe(key);
        }
      });

  @override
  void accessed(String browserId, String browserName, String what) {
    unawaited(log.add(browserName, what));
    unawaited(notify('$browserName used $what', 'While Vauleto was locked'));
  }
}
