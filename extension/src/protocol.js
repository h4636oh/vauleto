// Vauleto Link protocol, browser side. Shared by popup.js and the Node tests.
// See ../PROTOCOL.md for the specification. Uses only WebCrypto
// (X25519, HKDF-SHA256, HMAC-SHA256, AES-256-GCM) and WebSocket.

/** 2: the phone has a static key (pinned by the extension) and discovery tags are per request. */
export const PROTOCOL_VERSION = 2;
export const DEFAULT_PORT = 47123;
/** The phone tries these ports in order (then any free port). */
export const PORTS = [47123, 47124, 47125, 47126, 47127];
export const QR_PREFIX = 'vauleto-pair';
const LABEL = 'vauleto-link v2';
const KEY_LEN = 32;
const NONCE_LEN = 32;
const MAX_INBOUND = 8 * 1024 * 1024;
/** Largest scan accepted (the phone refuses bigger ones with `too_large`). */
export const MAX_FILE_BYTES = 25 * 1024 * 1024;
const FILE_IDLE_MS = 20000;

const subtle = globalThis.crypto.subtle;
const te = new TextEncoder();
const td = new TextDecoder('utf-8', { fatal: true });

export class LinkError extends Error {
  /** @param {string} code machine-readable reason, see PROTOCOL.md */
  constructor(code, message) {
    super(message || code);
    this.code = code;
  }
}

// ---------------------------------------------------------------- bytes ----

export function b64uEncode(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function b64uDecode(str, expectedLength) {
  if (typeof str !== 'string' || !/^[A-Za-z0-9_-]*$/.test(str)) {
    throw new LinkError('protocol', 'bad base64url');
  }
  let s = str.replace(/-/g, '+').replace(/_/g, '/');
  while (s.length % 4) s += '=';
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  if (expectedLength !== undefined && out.length !== expectedLength) {
    throw new LinkError('protocol', 'bad length');
  }
  return out;
}

export function concat(...parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out;
}

export function randomBytes(n) {
  return globalThis.crypto.getRandomValues(new Uint8Array(n));
}

/** Constant-time comparison of equal-length byte arrays. */
export function ctEqual(a, b) {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i];
  return d === 0;
}

// --------------------------------------------------------------- crypto ----

export async function generateX25519() {
  const kp = await subtle.generateKey({ name: 'X25519' }, true, ['deriveBits']);
  const pub = new Uint8Array(await subtle.exportKey('raw', kp.publicKey));
  return { privateKey: kp.privateKey, publicKey: pub };
}

/** X25519(priv, peerPub); rejects the all-zero output of low-order points. */
export async function x25519(privateKey, peerPublic) {
  const peer = await subtle.importKey('raw', peerPublic, { name: 'X25519' }, true, []);
  const bits = new Uint8Array(await subtle.deriveBits({ name: 'X25519', public: peer }, privateKey, 256));
  if (bits.every((b) => b === 0)) throw new LinkError('protocol', 'low-order key');
  return bits;
}

/** label || 0x00 || extLong || extEph || extNonce || phoneStatic || phoneEph || phoneNonce */
export function buildTranscript({ extLong, extEph, extNonce, phoneStatic, phoneEph, phoneNonce }) {
  return concat(te.encode(LABEL), new Uint8Array([0]), extLong, extEph, extNonce, phoneStatic, phoneEph, phoneNonce);
}

/**
 * HKDF-SHA256(ikm = dh1 || dh2 || dh3, salt = pairing secret, info = transcript), 128 bytes:
 * e2p key | p2e key | ext confirm MAC key | phone confirm MAC key.
 * dh1 = X25519(eExt, ePhone), dh2 = X25519(extLong, ePhone), dh3 = X25519(eExt, phoneStatic).
 */
export async function deriveSessionKeys(dh1, dh2, dh3, secret, transcript) {
  const ikm = await subtle.importKey('raw', concat(dh1, dh2, dh3), 'HKDF', false, ['deriveBits']);
  const okm = new Uint8Array(
    await subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: secret, info: transcript }, ikm, 128 * 8),
  );
  return {
    e2p: okm.slice(0, 32),
    p2e: okm.slice(32, 64),
    macExt: okm.slice(64, 96),
    macPhone: okm.slice(96, 128),
  };
}

export async function hmacSha256(key, data) {
  const k = await subtle.importKey('raw', key, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await subtle.sign('HMAC', k, data));
}

export const confirmExt = (keys, transcript) => hmacSha256(keys.macExt, concat(te.encode('ext'), transcript));
export const confirmPhone = (keys, transcript) => hmacSha256(keys.macPhone, concat(te.encode('phone'), transcript));
/** "Use while locked" (PROTOCOL.md section 9): ties the unlock message to this handshake. */
export const unlockBinding = (keys, transcript) =>
  hmacSha256(keys.macExt, concat(te.encode('vauleto-link unlock v1'), transcript));

/**
 * AES-256-GCM framing with one key per direction. Frame = 8-byte big-endian
 * counter || ciphertext || 16-byte tag; nonce = 4 zero bytes || counter; the
 * counter is also the AAD. Each side's counter starts at 0 and must increase
 * by exactly one: replays, drops and reordering are fatal.
 */
export class FrameCipher {
  constructor(sendKey, recvKey) {
    this._sendRaw = sendKey;
    this._recvRaw = recvKey;
    this.sendCounter = 0;
    this.recvCounter = 0;
  }
  async _keys() {
    if (!this._send) {
      this._send = await subtle.importKey('raw', this._sendRaw, 'AES-GCM', false, ['encrypt']);
      this._recv = await subtle.importKey('raw', this._recvRaw, 'AES-GCM', false, ['decrypt']);
    }
  }
  static header(counter) {
    const h = new Uint8Array(8);
    new DataView(h.buffer).setBigUint64(0, BigInt(counter));
    return h;
  }
  static nonce(header) {
    return concat(new Uint8Array(4), header);
  }
  async seal(obj) {
    await this._keys();
    const header = FrameCipher.header(this.sendCounter++);
    const ct = new Uint8Array(
      await subtle.encrypt({ name: 'AES-GCM', iv: FrameCipher.nonce(header), additionalData: header }, this._send,
        te.encode(JSON.stringify(obj))),
    );
    return concat(header, ct);
  }
  async open(frame) {
    await this._keys();
    if (!(frame instanceof Uint8Array) || frame.length < 8 + 16) throw new LinkError('protocol', 'short frame');
    const header = frame.subarray(0, 8);
    const counter = new DataView(header.buffer, header.byteOffset, 8).getBigUint64(0);
    if (counter !== BigInt(this.recvCounter)) throw new LinkError('replay', 'unexpected counter');
    let pt;
    try {
      pt = await subtle.decrypt({ name: 'AES-GCM', iv: FrameCipher.nonce(header), additionalData: header }, this._recv,
        frame.subarray(8));
    } catch {
      throw new LinkError('protocol', 'decrypt failed');
    }
    this.recvCounter++;
    const msg = JSON.parse(td.decode(pt));
    if (!msg || typeof msg !== 'object' || typeof msg.type !== 'string') throw new LinkError('protocol', 'bad message');
    return msg;
  }
}

// -------------------------------------------------------------- pairing ----

/**
 * A new pairing record. Contains no vault data. `extPriv` is a
 * non-extractable CryptoKey: the popup keeps it in IndexedDB (structured
 * clone keeps it non-extractable) and the rest in storage.local.
 */
export async function createPairing(browserName) {
  const kp = await subtle.generateKey({ name: 'X25519' }, false, ['deriveBits']);
  const pub = new Uint8Array(await subtle.exportKey('raw', kp.publicKey));
  return {
    v: PROTOCOL_VERSION,
    extPriv: kp.privateKey,
    extPub: b64uEncode(pub),
    secret: b64uEncode(randomBytes(KEY_LEN)),
    name: String(browserName || 'Browser').slice(0, 40),
    created: Date.now(),
  };
}

export function pairingQrText(p) {
  return `${QR_PREFIX}:${PROTOCOL_VERSION}:${p.extPub}:${p.secret}:${encodeURIComponent(p.name)}`;
}

/** Whether [p] can connect to a current phone (older pairings must be paired again). */
export function isCurrentPairing(p) {
  return Boolean(p && p.v === PROTOCOL_VERSION && p.extPriv && typeof p.extPub === 'string' && typeof p.secret === 'string');
}

async function pairingKey(p) {
  if (p.extPriv) return p.extPriv;
  // Records from tests or older builds that still hold a JWK.
  if (p.extPrivJwk) return subtle.importKey('jwk', p.extPrivJwk, { name: 'X25519' }, false, ['deriveBits']);
  throw new LinkError('repair', 'This pairing has no key; pair again');
}

/** Unix seconds on the phone's clock, as far as we know it (`clockOffset` from `ready.now`). */
export function phoneSeconds(pairing, now = Date.now()) {
  const off = Number.isSafeInteger(pairing?.clockOffset) ? pairing.clockOffset : 0;
  return Math.floor((now + off) / 1000);
}

/** "Firefox on Linux"-style name from the user agent. */
export function guessBrowserName(ua = globalThis.navigator?.userAgent || '') {
  const browser = /Edg\//.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /Firefox\//.test(ua) ? 'Firefox'
    : /Chrome\//.test(ua) ? 'Chrome' : 'Browser';
  const os = /Windows/.test(ua) ? 'Windows' : /Mac OS X/.test(ua) ? 'macOS' : /CrOS/.test(ua) ? 'ChromeOS'
    : /Linux/.test(ua) ? 'Linux' : '';
  return os ? `${browser} on ${os}` : browser;
}

/**
 * "192.168.1.23:47123" / "192.168.1.23" / "ws://host:port/v1" -> ws URL.
 * Only plain hosts (IPv4, [IPv6] or DNS names); throws LinkError('address').
 */
export function addressToUrl(input) {
  let s = String(input || '').trim().replace(/^wss?:\/\//i, '').replace(/\/v[12]\/?$/, '').replace(/\/$/, '');
  const m = /^(\[[0-9a-fA-F:.]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?$/.exec(s);
  if (!m) throw new LinkError('address', 'Enter the address shown on your phone, e.g. 192.168.1.23:47123');
  const port = m[2] ? Number(m[2]) : DEFAULT_PORT;
  if (port < 1 || port > 65535) throw new LinkError('address', 'Bad port');
  return { url: `ws://${m[1]}:${port}/v2`, address: `${m[1]}:${port}` };
}

// ------------------------------------------------------------ discovery ----
// Browsers cannot see their own LAN address or send UDP, so the extension
// finds the phone by racing several ways at once (PROTOCOL.md section 2):
//   1. the phone's last addresses (instant reconnect);
//   2. its mDNS name, `<label>-<random>.local`, resolved by the OS;
//   3. live-subnet detection: the .1 gateway of each likely subnet refuses
//      the probe within milliseconds when that subnet is ours (an absent
//      subnet times out), then only that /24 is swept, all at once;
//   4. the old rounds over common subnets, as a slow fallback.
// The phone answers only a probe that carries this pairing's tag, and only
// a reply with the right proof counts.

const PROBE_TAG_LEN = 16;
const PROBE_NONCE_LEN = 16;

/** Home router and hotspot subnets, most common first. */
export const COMMON_SUBNETS = [
  '192.168.1', '192.168.0', '192.168.29', '192.168.31', '192.168.43', '192.168.68', '192.168.86', '192.168.88',
  '192.168.100', '192.168.178', '10.0.0', '10.0.1', '10.1.1', '172.20.10',
];
/** Probed in every round (after known addresses); the rest rotate. */
const EVERY_ROUND_SUBNETS = 2;
/** Candidates from the rotating part per round (about 8 s at 64 x 450 ms). */
const ROTATING_PER_ROUND = 1100;

/** Timings of the fast search (ms). Exported for tests and documentation. */
export const FAST = {
  knownTimeoutMs: 2500,
  mdnsTimeoutMs: 3000,
  mdnsEveryMs: 1000,
  gatewayTimeoutMs: 1500,
  /** A gateway probe that FAILS (not times out) quicker than this marks a live subnet. */
  liveMs: 1200,
  /** Wait this long after the first live gateway for faster ones before sweeping. */
  liveGraceMs: 60,
  maxLiveSubnets: 4,
  /** Sweep only subnets that failed within max(3 x fastest, fastest + 50 ms); the rest go to the fallback rounds. */
  liveSpreadMs: 50,
  /** More fast failures than this means the signal says nothing (e.g. a firewall rejects all). */
  maxFastFailures: 12,
  sweepTimeoutMs: 1000,
  fallbackAfterMs: 2500,
  /** In-flight probes per kind (the known/mDNS ones are few and never wait). Chrome allows 256 sockets. */
  gatewayConcurrency: 96,
  concurrency: 112,
};

const macKeys = new Map();
const labelCache = new Map();

/** HMAC with the pairing secret; the imported key is cached (thousands of probes per search). */
async function secretMac(secretB64u, data) {
  let k = macKeys.get(secretB64u);
  if (!k) {
    k = await subtle.importKey('raw', b64uDecode(secretB64u, KEY_LEN), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    macKeys.set(secretB64u, k);
  }
  return new Uint8Array(await subtle.sign('HMAC', k, data));
}

function u64(n) {
  const b = new Uint8Array(8);
  new DataView(b.buffer).setBigUint64(0, BigInt(n));
  return b;
}

/**
 * The fresh discovery tag for one request: b64u(HMAC-SHA256(S, "vauleto-link probe v2" || nonce ||
 * u64be(t))[0..16]), nonce 16 random bytes, t Unix seconds. The phone accepts each nonce once.
 */
export async function probeTag(pairing, nonce, t) {
  const mac = await secretMac(pairing.secret, concat(te.encode('vauleto-link probe v2'), nonce, u64(t)));
  return b64uEncode(mac.subarray(0, PROBE_TAG_LEN));
}

/** Query string that opens the phone's door: `k=<tag>&n=<nonce>&t=<seconds>`, fresh each time. */
export async function tagQuery(pairing, nonce = randomBytes(PROBE_NONCE_LEN)) {
  const t = phoneSeconds(pairing);
  return `k=${await probeTag(pairing, nonce, t)}&n=${b64uEncode(nonce)}&t=${t}`;
}

/** HMAC-SHA256(S, "vauleto-link probe reply v1" || nonce): the phone's answer. */
export async function probeProof(secret, nonce) {
  return hmacSha256(secret, concat(te.encode('vauleto-link probe reply v1'), nonce));
}

/** HMAC-SHA256(S, "vauleto-link probe addr v1" || nonce || h): vouches for the address the phone reports. */
export async function probeAddressProof(secret, nonce, hostPort) {
  return hmacSha256(secret, concat(te.encode('vauleto-link probe addr v1'), nonce, te.encode(hostPort)));
}

/** The mDNS label changes every hour. */
export const MDNS_PERIOD_SECONDS = 3600;

/**
 * hex(HMAC-SHA256(S, "vauleto-link mdns v2" || u64be(period))[0..8]): the phone's mDNS label for this
 * pairing in this hour (period = phone Unix seconds / 3600 unless given).
 */
export async function mdnsLabel(pairing, period = Math.floor(phoneSeconds(pairing) / MDNS_PERIOD_SECONDS)) {
  const key = `${pairing.secret}/${period}`;
  let label = labelCache.get(key);
  if (!label) {
    const mac = await secretMac(pairing.secret, concat(te.encode('vauleto-link mdns v2'), u64(period)));
    label = [...mac.subarray(0, 8)].map((b) => b.toString(16).padStart(2, '0')).join('');
    if (labelCache.size > 64) labelCache.clear();
    labelCache.set(key, label);
  }
  return label;
}

/**
 * `<label>-<6 random [a-z0-9]>.local`. A fresh suffix per lookup defeats
 * negative caches (Firefox keeps failed lookups for 60 s, and so may the OS)
 * while the phone answers any suffix of its label.
 */
export function mdnsHostname(label) {
  const abc = 'abcdefghijklmnopqrstuvwxyz0123456789';
  const r = randomBytes(6);
  return `${label}-${[...r].map((b) => abc[b % 36]).join('')}.local`;
}

function splitAddress(address) {
  const m = /^(\[[0-9a-fA-F:.]+\]|[A-Za-z0-9.-]+):(\d{1,5})$/.exec(String(address));
  return m ? { host: m[1], port: Number(m[2]) } : null;
}

const IPV4_PORT = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}):(\d{1,5})$/;

/** A private (or loopback) IPv4 "a.b.c.d:port", or null. */
function privateIpv4(hostPort) {
  const m = IPV4_PORT.exec(String(hostPort || ''));
  if (!m) return null;
  const [a, b, c, d, port] = m.slice(1).map(Number);
  if ([a, b, c, d].some((x) => x > 255) || port < 1 || port > 65535) return null;
  const priv = a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || a === 127;
  return priv ? hostPort : null;
}

/**
 * One probe: {hit, ip?, ms, timedOut}. hit only for a valid proof; ip is
 * the "a.b.c.d:port" the phone reported, only if its own proof checks out.
 * @param {string} address "host:port"
 * @param {object} pairing
 * @param {{timeoutMs?:number, signal?:AbortSignal, fetchImpl?:Function}} [o]
 */
export async function probeOnce(address, pairing, o = {}) {
  const t0 = Date.now();
  const miss = (timedOut = false) => ({ hit: false, ms: Date.now() - t0, timedOut });
  if (o.signal?.aborted || !splitAddress(address)) return miss();
  const nonce = randomBytes(PROBE_NONCE_LEN);
  const query = await tagQuery(pairing, nonce);
  const ctl = new AbortController();
  const onAbort = () => ctl.abort();
  o.signal?.addEventListener('abort', onAbort);
  let timedOut = false;
  const timer = setTimeout(() => { timedOut = true; ctl.abort(); }, o.timeoutMs || 450);
  try {
    const res = await (o.fetchImpl || globalThis.fetch)(`http://${address}/v2/probe?${query}`, {
      signal: ctl.signal, cache: 'no-store', credentials: 'omit', redirect: 'error', referrerPolicy: 'no-referrer',
    });
    if (res.status !== 200) return miss();
    const text = await res.text();
    if (text.length > 1024) return miss();
    const body = JSON.parse(text);
    if (!body || body.v !== PROTOCOL_VERSION) return miss();
    const secret = b64uDecode(pairing.secret, KEY_LEN);
    if (!ctEqual(b64uDecode(body.p, 32), await probeProof(secret, nonce))) return miss();
    let ip;
    if (typeof body.h === 'string' && typeof body.hp === 'string' && privateIpv4(body.h)) {
      try {
        if (ctEqual(b64uDecode(body.hp, 32), await probeAddressProof(secret, nonce, body.h))) ip = body.h;
      } catch { /* no usable address */ }
    }
    return { hit: true, ip, ms: Date.now() - t0, timedOut: false };
  } catch {
    return miss(timedOut);
  } finally {
    clearTimeout(timer);
    o.signal?.removeEventListener('abort', onAbort);
  }
}

/**
 * Asks "host:port" whether it is the phone holding this pairing. Resolves
 * true only for a valid proof; false for silence, errors, timeouts and any
 * other server.
 */
export async function probe(address, pairing, o = {}) {
  return (await probeOnce(address, pairing, o)).hit;
}

/** Host numbers in the order we try them: .1 (hotspot phones are the gateway), then 2..254. */
function hostOrder() {
  const out = [1];
  for (let i = 2; i <= 254; i++) out.push(i);
  return out;
}

/**
 * The candidates of one fallback round, best first, as {address, timeoutMs}:
 * known addresses (all ports, longer timeout) → the whole /24 of each known
 * address and of [extraPrefixes] (live subnets) → the most common home
 * subnets → a rotating slice of the other common subnets and the
 * 192.168.x.1 hotspot gateways.
 * @param {string[]} known "host:port", most recent first
 * @param {number} round 0, 1, 2… (selects the rotating slice)
 * @param {string[]} [extraPrefixes] "a.b.c" subnets to sweep early
 */
export function discoveryRound(known = [], round = 0, extraPrefixes = []) {
  const out = [];
  const seen = new Set();
  const add = (host, port, timeoutMs) => {
    const address = `${host}:${port}`;
    if (seen.has(address)) return;
    seen.add(address);
    out.push({ address, timeoutMs });
  };
  const parsed = known.map(splitAddress).filter(Boolean);
  for (const { host, port } of parsed) add(host, port, 2500);
  for (const { host } of parsed) for (const p of PORTS) add(host, p, 1500);
  const prefixes = new Map(); // "a.b.c" -> port
  for (const { host, port } of parsed) {
    const m = /^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}$/.exec(host);
    if (m && !prefixes.has(m[1])) prefixes.set(m[1], port);
  }
  for (const p of extraPrefixes) if (!prefixes.has(p)) prefixes.set(p, DEFAULT_PORT);
  for (const s of COMMON_SUBNETS.slice(0, EVERY_ROUND_SUBNETS)) if (!prefixes.has(s)) prefixes.set(s, DEFAULT_PORT);
  for (const [prefix, port] of prefixes) for (const n of hostOrder()) add(`${prefix}.${n}`, port, 450);

  const rotating = [];
  for (const s of COMMON_SUBNETS.slice(EVERY_ROUND_SUBNETS)) {
    if (prefixes.has(s)) continue;
    for (const n of hostOrder()) rotating.push(`${s}.${n}`);
  }
  for (let z = 0; z <= 255; z++) if (!prefixes.has(`192.168.${z}`)) rotating.push(`192.168.${z}.1`);
  const unique = [...new Set(rotating)].filter((h) => !seen.has(`${h}:${DEFAULT_PORT}`));
  const start = (round * ROTATING_PER_ROUND) % Math.max(unique.length, 1);
  for (let i = 0; i < Math.min(ROTATING_PER_ROUND, unique.length); i++) {
    add(unique[(start + i) % unique.length], DEFAULT_PORT, 450);
  }
  return out;
}

/**
 * Gateways whose reaction tells which subnet this computer is on, as
 * {prefix, address}: .1 of the known /24s and of the common subnets, .254 of
 * the common subnets, and .1 of every 192.168.x (hotspots and odd routers).
 * The phone itself answers here when it IS the gateway (hotspot).
 */
export function gatewayCandidates(known = []) {
  const out = [];
  const seen = new Set();
  const add = (prefix, n, port = DEFAULT_PORT) => {
    const address = `${prefix}.${n}:${port}`;
    if (seen.has(address)) return;
    seen.add(address);
    out.push({ prefix, address, port });
  };
  for (const a of known) {
    const m = /^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}:(\d{1,5})$/.exec(a);
    if (m) add(m[1], 1, Number(m[2]));
  }
  for (const s of COMMON_SUBNETS) add(s, 1);
  for (const s of COMMON_SUBNETS) add(s, 254);
  for (let z = 0; z <= 255; z++) add(`192.168.${z}`, 1);
  for (const s of ['10.0.2', '10.10.10', '10.1.10', '10.0.10', '172.16.0', '172.16.1', '10.42.0', '10.49.0']) add(s, 1);
  return out;
}

/**
 * Runs probes with an in-flight limit per group ({group: limit}); within the
 * queue, lower priority numbers go first. A group without a limit never waits.
 */
class ProbePool {
  constructor(limits, signal) {
    this.limits = limits;
    this.signal = signal;
    this.active = {};
    this.queue = []; // {prio, seq, group, task, resolve}
    this.seq = 0;
    this.total = 0;
    this.maxTotal = 0;
  }
  run(group, prio, task) {
    return new Promise((resolve) => {
      this.queue.push({ prio, seq: this.seq++, group, task, resolve });
      this.queue.sort((a, b) => a.prio - b.prio || a.seq - b.seq);
      this._pump();
    });
  }
  _pump() {
    for (let i = 0; i < this.queue.length;) {
      const job = this.queue[i];
      if (this.signal.aborted) {
        this.queue.splice(i, 1);
        job.resolve(null);
        continue;
      }
      const limit = this.limits[job.group] ?? Infinity;
      if ((this.active[job.group] || 0) >= limit) { i++; continue; }
      this.queue.splice(i, 1);
      this.active[job.group] = (this.active[job.group] || 0) + 1;
      this.total++;
      this.maxTotal = Math.max(this.maxTotal, this.total);
      Promise.resolve().then(job.task).then(job.resolve, () => job.resolve(null)).finally(() => {
        this.active[job.group]--;
        this.total--;
        this._pump();
      });
    }
  }
  /** Drops queued jobs (aborted search). */
  clear() {
    for (const job of this.queue.splice(0)) job.resolve(null);
  }
}

const delay = (ms, signal) => new Promise((resolve) => {
  if (signal?.aborted) return resolve();
  const done = () => { clearTimeout(t); signal?.removeEventListener('abort', done); resolve(); };
  const t = setTimeout(done, ms);
  signal?.addEventListener('abort', done);
});

/**
 * Probes [candidates] in order, at most [concurrency] at a time. Resolves the
 * first address whose probe succeeds (and cancels the rest), or null.
 * @param {{pairing:object, candidates:(string|{address:string,timeoutMs?:number})[], concurrency?:number,
 *   timeoutMs?:number, signal?:AbortSignal, fetchImpl?:Function}} o
 */
export async function discover(o) {
  const list = o.candidates.map((c) => (typeof c === 'string' ? { address: c } : c));
  const ctl = new AbortController();
  const onAbort = () => ctl.abort();
  if (o.signal?.aborted) return null;
  o.signal?.addEventListener('abort', onAbort);
  let next = 0;
  let found = null;
  const worker = async () => {
    while (!found && !ctl.signal.aborted && next < list.length) {
      const c = list[next++];
      const hit = await probe(c.address, o.pairing, {
        signal: ctl.signal, timeoutMs: c.timeoutMs || o.timeoutMs || 450, fetchImpl: o.fetchImpl,
      });
      if (hit && !found) {
        found = c.address;
        ctl.abort();
      }
    }
  };
  try {
    await Promise.all(Array.from({ length: Math.max(1, Math.min(o.concurrency || 64, list.length)) }, worker));
  } finally {
    o.signal?.removeEventListener('abort', onAbort);
  }
  return found;
}

/**
 * Looks for the phone until found or [signal] aborts (then null). Races the
 * known addresses, the mDNS name and the live-subnet sweep, with the old
 * rounds as a fallback. Resolves "host:port" to connect to: for an mDNS hit
 * the IPv4 address the phone vouched for (else the name).
 * @param {object} o
 * @param {object} o.pairing
 * @param {string[]} [o.known] "host:port", most recent first
 * @param {AbortSignal} [o.signal]
 * @param {(string|{address:string,timeoutMs?:number})[]} [o.candidates] replaces the fallback rounds (tests);
 *   also turns mdns/subnets off unless they are set explicitly
 * @param {boolean} [o.mdns] look up the mDNS name (default on)
 * @param {boolean} [o.subnets] gateway timing + live-subnet sweep (default on)
 * @param {{prefix:string,address:string}[]} [o.gateways] replaces gatewayCandidates() (tests)
 * @param {(info:{lane:string,address:string,ip?:string,ms:number})=>void} [o.onFound]
 * @param {(prefix:string, ms:number)=>void} [o.onLiveSubnet]
 * @param {(n:number)=>void} [o.onRound] fallback round n started
 * @param {number} [o.pauseMs] between fallback rounds
 * @param {Partial<typeof FAST>} [o.timing]
 * @param {Function} [o.fetchImpl]
 */
export async function findPhone(o) {
  const T = { ...FAST, ...(o.timing || {}) };
  const testList = Array.isArray(o.candidates);
  const useMdns = o.mdns ?? !testList;
  const useSubnets = o.subnets ?? !testList;
  const known = (o.known || []).filter((a) => splitAddress(a));
  const t0 = Date.now();
  const ctl = new AbortController();
  const onOuterAbort = () => ctl.abort();
  if (o.signal?.aborted) return null;
  o.signal?.addEventListener('abort', onOuterAbort);
  const signal = ctl.signal;
  const pool = new ProbePool({ gateway: T.gatewayConcurrency, bulk: o.concurrency || T.concurrency }, signal);
  let label = await mdnsLabel(o.pairing); // first lookup without delay; then per hour
  let result = null;
  let resolveDone;
  const done = new Promise((r) => (resolveDone = r));
  const finish = (lane, address, ip) => {
    if (result) return;
    const target = splitAddress(address)?.host.endsWith('.local') && ip ? ip : address;
    result = target;
    o.onFound?.({ lane, address, ip, ms: Date.now() - t0 });
    ctl.abort();
    resolveDone();
  };
  signal.addEventListener('abort', () => { pool.clear(); resolveDone(); });

  const GROUP = { known: 'fast', mdns: 'fast', gateway: 'gateway', subnet: 'bulk', fallback: 'bulk' };
  const tryAddress = async (lane, prio, address, timeoutMs) => {
    const r = await pool.run(GROUP[lane], prio, () => probeOnce(address, o.pairing, { signal, timeoutMs, fetchImpl: o.fetchImpl }));
    if (r?.hit) finish(lane, address, r.ip);
    return r;
  };

  // 1. Known addresses: their own port first, then the others.
  const knownLane = async () => {
    const jobs = known.map((a) => tryAddress('known', 0, a, T.knownTimeoutMs));
    for (const a of known) {
      const { host } = splitAddress(a);
      for (const p of PORTS) if (!known.includes(`${host}:${p}`)) jobs.push(tryAddress('known', 1, `${host}:${p}`, 1500));
    }
    await Promise.all(jobs);
  };

  // 2. mDNS: a fresh name every mdnsEveryMs, all ports at once (one lookup).
  const mdnsLane = async () => {
    while (!signal.aborted) {
      const host = mdnsHostname(label);
      for (const p of PORTS) tryAddress('mdns', 0, `${host}:${p}`, T.mdnsTimeoutMs);
      await delay(T.mdnsEveryMs, signal);
      label = await mdnsLabel(o.pairing);
    }
  };

  // 3. Live-subnet detection by timing, then a sweep of those /24s.
  const live = [];
  const maybe = []; // looked live but slower than the rest: fallback rounds only
  const subnetLane = async () => {
    const gws = o.gateways || gatewayCandidates(known);
    const fast = [];
    let sweeping = 0;
    let graceTimer = null;
    const sweep = (prefix, port, gatewayAddress) => {
      if (live.includes(prefix)) return;
      live.push(prefix);
      o.onLiveSubnet?.(prefix, Date.now() - t0);
      // Interleaved by host number, so several live subnets advance together.
      for (const n of hostOrder()) {
        const address = `${prefix}.${n}:${port}`;
        if (address !== gatewayAddress) tryAddress('subnet', 2 + n / 1000, address, T.sweepTimeoutMs);
      }
    };
    const pickLive = () => {
      graceTimer = null;
      if (fast.length > T.maxFastFailures) return; // everything fails fast: no signal
      fast.sort((a, b) => a.ms - b.ms);
      const cutoff = Math.max(3 * fast[0].ms, fast[0].ms + T.liveSpreadMs);
      for (const f of fast) {
        if (live.includes(f.prefix) || maybe.includes(f.prefix)) continue;
        if (sweeping >= T.maxLiveSubnets || f.ms > cutoff) {
          maybe.push(f.prefix);
          continue;
        }
        sweeping++;
        sweep(f.prefix, f.port, f.address);
      }
    };
    await Promise.all(gws.map(async (g) => {
      const r = await tryAddress('gateway', 1, g.address, T.gatewayTimeoutMs);
      if (!r || r.hit || r.timedOut || signal.aborted || r.ms > T.liveMs) return;
      fast.push({ ...g, ms: r.ms });
      if (!graceTimer) graceTimer = setTimeout(pickLive, T.liveGraceMs);
    }));
    if (graceTimer) { clearTimeout(graceTimer); pickLive(); }
  };

  // 4. The old rounds, later and at the lowest priority.
  const fallbackLane = async () => {
    if (!testList) await delay(T.fallbackAfterMs, signal);
    for (let round = 0; !signal.aborted; round++) {
      o.onRound?.(round);
      const list = testList ? o.candidates.map((c) => (typeof c === 'string' ? { address: c } : c))
        : discoveryRound(known, round, [...live, ...maybe]);
      await Promise.all(list.map((c) => tryAddress('fallback', 3, c.address, c.timeoutMs || 450)));
      if (signal.aborted) break;
      await delay(o.pauseMs ?? 1500, signal);
    }
  };

  const lanes = [knownLane()];
  if (useMdns) lanes.push(mdnsLane());
  if (useSubnets) lanes.push(subnetLane());
  lanes.push(fallbackLane());
  for (const l of lanes) l.catch(() => {});
  await done;
  o.signal?.removeEventListener('abort', onOuterAbort);
  findPhone.lastPoolMax = pool.maxTotal;
  return result;
}

// ------------------------------------------------------------- session ----

/** Reads WebSocket messages one at a time during the handshake. */
class Inbox {
  constructor(ws) {
    this.queue = [];
    this.waiters = [];
    this.closed = null;
    this.detached = false;
    ws.addEventListener('message', (ev) => this._push({ data: ev.data }));
    ws.addEventListener('close', (ev) => this._close(new LinkError('closed', `connection closed (${ev.code})`)));
    ws.addEventListener('error', () => this._close(new LinkError('unreachable', 'connection failed')));
  }
  _push(item) {
    if (this.detached) return;
    const w = this.waiters.shift();
    if (w) w.resolve(item);
    else this.queue.push(item);
  }
  _close(err) {
    if (!this.closed) this.closed = err;
    for (const w of this.waiters.splice(0)) w.reject(this.closed);
  }
  next(timeoutMs) {
    if (this.queue.length) return Promise.resolve(this.queue.shift());
    if (this.closed) return Promise.reject(this.closed);
    return new Promise((resolve, reject) => {
      const w = { resolve, reject };
      const t = setTimeout(() => {
        this.waiters = this.waiters.filter((x) => x !== w);
        reject(new LinkError('timeout', 'timed out'));
      }, timeoutMs);
      w.resolve = (v) => { clearTimeout(t); resolve(v); };
      w.reject = (e) => { clearTimeout(t); reject(e); };
      this.waiters.push(w);
    });
  }
}

function toBytes(data) {
  if (data instanceof ArrayBuffer) return new Uint8Array(data);
  if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  return null;
}

function parseText(item) {
  if (typeof item.data !== 'string' || item.data.length > 4096) throw new LinkError('protocol', 'expected text');
  const msg = JSON.parse(item.data);
  if (msg && msg.t === 'error') throw new LinkError(String(msg.code || 'error'));
  return msg;
}

/**
 * Connects to the phone and runs the handshake. Resolves once the phone is
 * ready (at once for a paired browser; after Allow when the phone asks).
 * @param {object} o
 * @param {string} o.url ws URL from addressToUrl (the discovery tag is added here)
 * @param {object} o.pairing record from createPairing (`phoneKey`: the phone's pinned static key, b64u)
 * @param {boolean} [o.requirePinned] refuse a phone whose key is not pinned yet (paired browsers: the
 *   key is pinned on the first connection after the scan)
 * @param {object} [o.tagPairing] compute the discovery tag from this pairing instead (tests)
 * @param {(s:string, why?:string)=>void} [o.onStatus] 'connecting' | 'awaiting_approval' | 'waiting' (with the phone's reason)
 *   | 'pin' (the phone is locked and asks for this browser's PIN) | 'checking_pin' | 'checking_ticket'
 * @param {(i:{left?:number,code?:string,wait?:number})=>Promise<{pin:string,remember?:number}|null>} [o.onPin]
 *   asked for the PIN when the phone is locked and this browser has "Use while locked" (section 9);
 *   resolve null to give up. `code` says why it is asked again: wrong_pin, try_later, bad_ticket.
 * @param {Uint8Array} [o.ticket] a remembered ticket, tried before asking for the PIN
 * @param {()=>void} [o.onTicketRejected] the phone did not accept [o.ticket] (forget it)
 * @param {(name:string)=>void} [o.onDevice] the phone named itself ("Pixel 8"; `device` in pending / ready),
 *   before any PIN is asked. Older phones send no name.
 * @param {(m:{label:string,value:string})=>void} [o.onPush]
 * @param {(f:{name:string,kind:string,mime:string,bytes:Uint8Array})=>void} [o.onPushFile]
 * @param {(p:{name:string,size:number,received:number})=>void} [o.onPushProgress]
 * @param {(e:LinkError)=>void} [o.onClose]
 * @param {number} [o.approvalTimeoutMs]
 * @param {Function} [o.WebSocketImpl]
 */
export async function connect(o) {
  const WS = o.WebSocketImpl || globalThis.WebSocket;
  const status = o.onStatus || (() => {});
  status('connecting');
  const priv = await pairingKey(o.pairing);
  const extLong = b64uDecode(o.pairing.extPub, KEY_LEN);
  const secret = b64uDecode(o.pairing.secret, KEY_LEN);

  // The tag gets us past the phone's door; without it the phone stays silent.
  const url = `${o.url}${o.url.includes('?') ? '&' : '?'}${await tagQuery(o.tagPairing || o.pairing)}`;
  let ws;
  try {
    ws = new WS(url);
  } catch {
    throw new LinkError('address', 'Bad address');
  }
  ws.binaryType = 'arraybuffer';
  const inbox = new Inbox(ws);
  const fail = (err) => {
    try { ws.close(); } catch { /* ignore */ }
    throw err;
  };
  try {
    await new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new LinkError('unreachable', 'timed out')), o.connectTimeoutMs || 6000);
      ws.addEventListener('open', () => { clearTimeout(t); resolve(); });
      ws.addEventListener('error', () => { clearTimeout(t); reject(new LinkError('unreachable', 'cannot reach phone')); });
      ws.addEventListener('close', () => { clearTimeout(t); reject(new LinkError('unreachable', 'cannot reach phone')); });
    });

    const eph = await generateX25519();
    const extNonce = randomBytes(NONCE_LEN);
    ws.send(JSON.stringify({ t: 'hello', v: PROTOCOL_VERSION, id: o.pairing.extPub, e: b64uEncode(eph.publicKey),
      n: b64uEncode(extNonce) }));

    const hello2 = parseText(await inbox.next(10000));
    if (hello2.t !== 'hello2') throw new LinkError('protocol', 'unexpected message');
    if (typeof hello2.s !== 'string') throw new LinkError('version', 'phone speaks an older protocol');
    const phoneStatic = b64uDecode(hello2.s, KEY_LEN);
    const phoneEph = b64uDecode(hello2.e, KEY_LEN);
    const phoneNonce = b64uDecode(hello2.n, NONCE_LEN);
    const phoneMac = b64uDecode(hello2.c, 32);

    // The phone's static key: pinned on the first connection after pairing,
    // then it must never change (someone with a photo of the QR knows S but
    // not this key, so cannot pose as the phone).
    const pinned = typeof o.pairing.phoneKey === 'string' ? b64uDecode(o.pairing.phoneKey, KEY_LEN) : null;
    if (pinned ? !ctEqual(pinned, phoneStatic) : o.requirePinned) {
      throw new LinkError('phone_changed', 'This is not the phone this browser was paired with');
    }

    const dh1 = await x25519(eph.privateKey, phoneEph);
    const dh2 = await x25519(priv, phoneEph);
    const dh3 = await x25519(eph.privateKey, phoneStatic);
    const transcript = buildTranscript({ extLong, extEph: eph.publicKey, extNonce, phoneStatic, phoneEph, phoneNonce });
    const keys = await deriveSessionKeys(dh1, dh2, dh3, secret, transcript);
    if (!ctEqual(phoneMac, await confirmPhone(keys, transcript))) {
      throw new LinkError('phone_auth_failed', 'The phone could not prove it holds this pairing');
    }
    ws.send(JSON.stringify({ t: 'confirm', c: b64uEncode(await confirmExt(keys, transcript)) }));

    const cipher = new FrameCipher(keys.e2p, keys.p2e);
    const readEncrypted = async (timeout) => {
      const item = await inbox.next(timeout);
      if (typeof item.data === 'string') parseText(item); // throws on {t:'error'}
      const bytes = toBytes(item.data);
      if (!bytes) throw new LinkError('protocol', 'expected binary');
      const msg = await cipher.open(bytes);
      if (msg.type === 'error') throw new LinkError(String(msg.code || 'error'));
      return msg;
    };
    // Paired browsers normally get `ready` at once. `pending` means the phone
    // waits for something first: `why` "approval" (Allow / Deny, the browser
    // has "Ask before connecting" on; older phones omit `why`) or a reason a
    // later phone adds (reported as-is, so new reasons need no new version).
    let msg = await readEncrypted(10000);
    const tellDevice = (m) => { const d = deviceNameOf(m); if (d) o.onDevice?.(d); };
    tellDevice(msg);
    if (msg.type === 'pending' && msg.why === 'pin' && (o.onPin || o.ticket)) {
      msg = await unlockWithPin(ws, cipher, readEncrypted, await unlockBinding(keys, transcript), msg, o, status);
    } else if (msg.type === 'pending') {
      const why = typeof msg.why === 'string' ? msg.why : 'approval';
      status(why === 'approval' ? 'awaiting_approval' : 'waiting', why);
      msg = await readEncrypted(o.approvalTimeoutMs || 90000);
    }
    if (msg.type !== 'ready') throw new LinkError('protocol', 'unexpected message');
    tellDevice(msg);
    const session = new LinkSession(ws, inbox, cipher, msg, o);
    session.phoneKey = b64uEncode(phoneStatic);
    return session;
  } catch (e) {
    return fail(e instanceof LinkError ? e : new LinkError('protocol', String(e && e.message || e)));
  }
}

/**
 * The phone is locked and this browser has "Use while locked": prove the PIN
 * (or a remembered ticket) inside the encrypted channel, bound to this
 * handshake. Resolves the phone's `ready`; throws LinkError on a final
 * refusal (pin_locked, expired, not_enabled, timeout) or 'cancelled'.
 */
async function unlockWithPin(ws, cipher, readEncrypted, bindBytes, pending, o, status) {
  const bind = b64uEncode(bindBytes);
  let ticket = o.ticket instanceof Uint8Array && o.ticket.length === 32 ? o.ticket : null;
  let info = { left: typeof pending.left === 'number' ? pending.left : undefined };
  for (;;) {
    let body;
    if (ticket) {
      status('checking_ticket');
      body = { type: 'unlock', bind, ticket: b64uEncode(ticket) };
      ticket = null;
    } else {
      if (!o.onPin) throw new LinkError('pin_required', 'The phone is locked');
      status('pin');
      const answer = await o.onPin(info);
      if (!answer || typeof answer.pin !== 'string' || !answer.pin) throw new LinkError('cancelled', 'cancelled');
      status('checking_pin');
      body = { type: 'unlock', bind, pin: answer.pin, remember: Number.isInteger(answer.remember) ? answer.remember : 0 };
    }
    ws.send(await cipher.seal(body));
    // Argon2id on the phone takes a few seconds.
    const reply = await readEncrypted(90000);
    if (reply.type === 'ready') return reply;
    if (reply.type !== 'pinError') throw new LinkError('protocol', 'unexpected message');
    if (reply.code === 'bad_ticket') o.onTicketRejected?.();
    info = {
      code: typeof reply.code === 'string' ? reply.code : 'wrong_pin',
      left: typeof reply.left === 'number' ? reply.left : undefined,
      wait: typeof reply.wait === 'number' ? reply.wait : 0,
    };
  }
}

/**
 * The phone's friendly name from an encrypted `pending` or `ready` (`device`,
 * optional; PROTOCOL.md section 3): trimmed, control characters dropped, at
 * most 40 characters. Null when absent (older phones) or empty.
 */
export function deviceNameOf(msg) {
  if (!msg || typeof msg.device !== 'string') return null;
  // eslint-disable-next-line no-control-regex
  let s = msg.device.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, ' ').replace(/\s+/g, ' ').trim();
  const chars = [...s];
  if (chars.length > 40) s = `${chars.slice(0, 39).join('').trimEnd()}…`;
  return s || null;
}

/**
 * How the popup names the phone: its device name, else "your phone"
 * ([capital]: "Your phone", for the start of a sentence).
 */
export function phoneLabel(name, capital = false) {
  if (typeof name === 'string' && name) return name;
  return capital ? 'Your phone' : 'your phone';
}

export class LinkSession {
  constructor(ws, inbox, cipher, ready, o) {
    this.ws = ws;
    this.cipher = cipher;
    this.phoneName = typeof ready.phone === 'string' ? ready.phone : 'Phone';
    /** The phone's own name ("Pixel 8"), or null from phones that do not send one. */
    this.deviceName = deviceNameOf(ready);
    /** Connected with the PIN while the phone is locked (section 9). */
    this.locked = ready.locked === true;
    /** A new remembered ticket the phone issued (store it as the user chose), or null. */
    this.ticket = typeof ready.ticket === 'string' ? b64uDecode(ready.ticket, 32) : null;
    this.ticketExpires = Number.isSafeInteger(ready.ticketExpires) ? ready.ticketExpires : null;
    this.accessExpires = Number.isSafeInteger(ready.accessExpires) ? ready.accessExpires : null;
    /** The phone's static key (b64u): pin it with the pairing (`phoneKey`). */
    this.phoneKey = null;
    /** Phone clock minus ours (ms), from `ready.now`; kept with the pairing for discovery tags. */
    this.clockOffset = Number.isSafeInteger(ready.now) ? ready.now - Date.now() : null;
    /** Why the phone ended the session ('locked', 'idle', 'revoked', …), if it said. */
    this.endReason = null;
    this.onPush = o.onPush || (() => {});
    this.onPushFile = o.onPushFile || (() => {});
    this.onPushProgress = o.onPushProgress || (() => {});
    this.features = Array.isArray(ready.features) ? ready.features : [];
    this._transfers = new Map();
    this.onClose = o.onClose || (() => {});
    this._rid = 0;
    this._pending = new Map();
    this._closed = false;
    this._chain = Promise.resolve();
    this._sendChain = Promise.resolve();
    // Messages that arrived before we attached: drain the inbox first.
    for (const item of inbox.queue.splice(0)) this._enqueue(item.data);
    inbox.waiters.length = 0;
    inbox.detached = true;
    ws.addEventListener('message', (ev) => this._enqueue(ev.data));
    // After the frames already queued (the phone's last word comes first).
    ws.addEventListener('close', (ev) => {
      this._chain = this._chain.then(() => this._shutdown(
        new LinkError(this.endReason || 'closed', `connection closed (${ev.code})`)));
    });
  }

  // Decrypt strictly in arrival order (counters must match).
  _enqueue(data) {
    this._chain = this._chain.then(() => this._handle(data)).catch((e) => this.close(e));
  }

  async _handle(data) {
    if (this._closed) return;
    const bytes = toBytes(data);
    if (!bytes || bytes.length > MAX_INBOUND) throw new LinkError('protocol', 'unexpected frame');
    const msg = await this.cipher.open(bytes);
    // The vault locked on the phone (it closes next; reconnect after unlock).
    if (msg.type === 'locked') {
      this.endReason = 'locked';
      return;
    }
    // Session-level end: idle, revoked, ….
    if (msg.type === 'error' && msg.rid === undefined) {
      this.endReason = String(msg.code || 'closed');
      return;
    }
    if (msg.type === 'push') {
      if (typeof msg.label === 'string' && typeof msg.value === 'string') this.onPush({ label: msg.label, value: msg.value });
      return;
    }
    if (msg.type === 'chunk') return this._onChunk(msg);
    if (msg.type === 'pushFile') {
      this._startTransfer(msg, {
        resolve: (f) => this.onPushFile(f),
        reject: () => {},
        onProgress: (pr) => this.onPushProgress(pr),
      });
      return;
    }
    const p = this._pending.get(msg.rid);
    if (!p) return;
    this._pending.delete(msg.rid);
    clearTimeout(p.timer);
    if (msg.type === 'error') {
      const err = new LinkError(String(msg.code || 'error'));
      if (typeof msg.max === 'number') err.max = msg.max;
      if (typeof msg.size === 'number') err.size = msg.size;
      p.reject(err);
    } else if (msg.type === 'file') {
      this._startTransfer(msg, p);
    } else {
      p.resolve(msg);
    }
  }

  // ---- file transfers: header {xfer,name,kind,mime,size,sha256,chunks}, then chunks ----

  _startTransfer(h, sink) {
    const valid = Number.isSafeInteger(h.xfer) && Number.isSafeInteger(h.size) && Number.isSafeInteger(h.chunks) &&
      h.size >= 0 && h.size <= MAX_FILE_BYTES && h.chunks >= 0 && h.chunks <= h.size + 1 &&
      typeof h.sha256 === 'string' && !this._transfers.has(h.xfer);
    if (!valid) {
      sink.reject(new LinkError('protocol', 'bad file header'));
      throw new LinkError('protocol', 'bad file header');
    }
    const t = {
      xfer: h.xfer,
      name: typeof h.name === 'string' && h.name ? h.name : 'scan',
      kind: h.kind === 'pdf' ? 'pdf' : 'image',
      mime: typeof h.mime === 'string' ? h.mime : 'application/octet-stream',
      size: h.size,
      chunks: h.chunks,
      sha256: b64uDecode(h.sha256, 32),
      buf: new Uint8Array(h.size),
      received: 0,
      next: 0,
      sink,
      timer: null,
    };
    this._transfers.set(t.xfer, t);
    this._armTransfer(t);
    sink.onProgress?.({ name: t.name, size: t.size, received: 0 });
    if (t.chunks === 0) return this._finishTransfer(t);
  }

  _armTransfer(t) {
    clearTimeout(t.timer);
    t.timer = setTimeout(() => this._failTransfer(t, new LinkError('timeout', 'file transfer stalled')), FILE_IDLE_MS);
  }

  _failTransfer(t, err) {
    clearTimeout(t.timer);
    this._transfers.delete(t.xfer);
    t.buf = null;
    t.sink.reject(err);
  }

  async _onChunk(msg) {
    const t = this._transfers.get(msg.xfer);
    if (!t) throw new LinkError('protocol', 'chunk for unknown transfer');
    if (msg.i !== t.next) throw new LinkError('protocol', 'chunk out of order');
    const part = b64uDecode(msg.data);
    if (t.received + part.length > t.size) {
      this._failTransfer(t, new LinkError('protocol', 'file longer than announced'));
      throw new LinkError('protocol', 'file longer than announced');
    }
    t.buf.set(part, t.received);
    t.received += part.length;
    t.next++;
    this._armTransfer(t);
    t.sink.onProgress?.({ name: t.name, size: t.size, received: t.received });
    if (t.next === t.chunks) await this._finishTransfer(t);
  }

  async _finishTransfer(t) {
    clearTimeout(t.timer);
    this._transfers.delete(t.xfer);
    if (t.received !== t.size) return t.sink.reject(new LinkError('protocol', 'file shorter than announced'));
    const digest = new Uint8Array(await subtle.digest('SHA-256', t.buf));
    if (!ctEqual(digest, t.sha256)) return t.sink.reject(new LinkError('protocol', 'file hash mismatch'));
    t.sink.resolve({ name: t.name, kind: t.kind, mime: t.mime, bytes: t.buf });
  }

  async _request(body, timeoutMs = 15000) {
    if (this._closed) throw new LinkError('closed', 'not connected');
    const rid = ++this._rid;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this._pending.delete(rid);
        reject(new LinkError('timeout', 'phone did not answer'));
      }, timeoutMs);
      this._pending.set(rid, { resolve, reject, timer, onProgress: body.__onProgress });
      delete body.__onProgress;
      // Seal and send strictly in order: frame counters must arrive in sequence.
      this._sendChain = this._sendChain.then(async () => {
        const frame = await this.cipher.seal({ ...body, rid });
        if (this._closed) throw new LinkError('closed', 'not connected');
        this.ws.send(frame);
      }).catch((e) => {
        const p = this._pending.get(rid);
        if (p) {
          this._pending.delete(rid);
          clearTimeout(p.timer);
          p.reject(e instanceof LinkError ? e : new LinkError('closed', 'not connected'));
        }
      });
    });
  }

  /** [{id, title, person?, tags[], primary?, fields:[{path,label}]}] — never values. */
  async list() {
    const r = await this._request({ type: 'list' });
    return Array.isArray(r.docs) ? r.docs : [];
  }

  /** {label, value} for one field. */
  /**
   * Downloads one scan: {name, kind:'image'|'pdf', mime, bytes:Uint8Array}.
   * The bytes are checked against the announced size and SHA-256.
   * @param {(p:{name:string,size:number,received:number})=>void} [onProgress]
   */
  async getFile(id, fileId, onProgress) {
    return this._request({ type: 'getFile', id, file: fileId, __onProgress: onProgress }, 30000);
  }

  async get(id, path) {
    const r = await this._request({ type: 'get', id, path });
    return { label: String(r.label ?? ''), value: String(r.value ?? '') };
  }

  async ping() {
    await this._request({ type: 'ping' }, 5000);
  }

  _shutdown(err) {
    if (this._closed) return;
    this._closed = true;
    for (const t of [...this._transfers.values()]) this._failTransfer(t, err);
    for (const p of this._pending.values()) {
      clearTimeout(p.timer);
      p.reject(err);
    }
    this._pending.clear();
    this.onClose(err);
  }

  close(err) {
    try { this.ws.close(1000); } catch { /* ignore */ }
    this._shutdown(err instanceof LinkError ? err : new LinkError('closed', 'closed'));
  }

  get closed() {
    return this._closed;
  }
}
