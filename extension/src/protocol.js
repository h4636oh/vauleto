// Vauleto Link protocol, browser side. Shared by popup.js and the Node tests.
// See ../PROTOCOL.md for the specification. Uses only WebCrypto
// (X25519, HKDF-SHA256, HMAC-SHA256, AES-256-GCM) and WebSocket.

export const PROTOCOL_VERSION = 1;
export const DEFAULT_PORT = 47123;
export const QR_PREFIX = 'vauleto-pair';
const LABEL = 'vauleto-link v1';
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

/** label || 0x00 || extLong || extEph || extNonce || phoneEph || phoneNonce */
export function buildTranscript({ extLong, extEph, extNonce, phoneEph, phoneNonce }) {
  return concat(te.encode(LABEL), new Uint8Array([0]), extLong, extEph, extNonce, phoneEph, phoneNonce);
}

/**
 * HKDF-SHA256(ikm = dh1 || dh2, salt = pairing secret, info = transcript), 128 bytes:
 * e2p key | p2e key | ext confirm MAC key | phone confirm MAC key.
 */
export async function deriveSessionKeys(dh1, dh2, secret, transcript) {
  const ikm = await subtle.importKey('raw', concat(dh1, dh2), 'HKDF', false, ['deriveBits']);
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

/** A new pairing record (kept in storage.local). Contains no vault data. */
export async function createPairing(browserName) {
  const kp = await subtle.generateKey({ name: 'X25519' }, true, ['deriveBits']);
  const pub = new Uint8Array(await subtle.exportKey('raw', kp.publicKey));
  const jwk = await subtle.exportKey('jwk', kp.privateKey);
  return {
    v: PROTOCOL_VERSION,
    extPrivJwk: jwk,
    extPub: b64uEncode(pub),
    secret: b64uEncode(randomBytes(KEY_LEN)),
    name: String(browserName || 'Browser').slice(0, 40),
    created: Date.now(),
  };
}

export function pairingQrText(p) {
  return `${QR_PREFIX}:${PROTOCOL_VERSION}:${p.extPub}:${p.secret}:${encodeURIComponent(p.name)}`;
}

async function importPairingKey(p) {
  return subtle.importKey('jwk', p.extPrivJwk, { name: 'X25519' }, false, ['deriveBits']);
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
  let s = String(input || '').trim().replace(/^wss?:\/\//i, '').replace(/\/v1\/?$/, '').replace(/\/$/, '');
  const m = /^(\[[0-9a-fA-F:.]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?$/.exec(s);
  if (!m) throw new LinkError('address', 'Enter the address shown on your phone, e.g. 192.168.1.23:47123');
  const port = m[2] ? Number(m[2]) : DEFAULT_PORT;
  if (port < 1 || port > 65535) throw new LinkError('address', 'Bad port');
  return { url: `ws://${m[1]}:${port}/v1`, address: `${m[1]}:${port}` };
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
 * Connects to the phone and runs the handshake. Resolves once the user has
 * approved the connection on the phone.
 * @param {object} o
 * @param {string} o.url ws URL from addressToUrl
 * @param {object} o.pairing record from createPairing
 * @param {(s:string)=>void} [o.onStatus] 'connecting' | 'awaiting_approval'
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
  const priv = await importPairingKey(o.pairing);
  const extLong = b64uDecode(o.pairing.extPub, KEY_LEN);
  const secret = b64uDecode(o.pairing.secret, KEY_LEN);

  let ws;
  try {
    ws = new WS(o.url);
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
    const phoneEph = b64uDecode(hello2.e, KEY_LEN);
    const phoneNonce = b64uDecode(hello2.n, NONCE_LEN);
    const phoneMac = b64uDecode(hello2.c, 32);

    const dh1 = await x25519(eph.privateKey, phoneEph);
    const dh2 = await x25519(priv, phoneEph);
    const transcript = buildTranscript({ extLong, extEph: eph.publicKey, extNonce, phoneEph, phoneNonce });
    const keys = await deriveSessionKeys(dh1, dh2, secret, transcript);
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
    let msg = await readEncrypted(10000);
    if (msg.type === 'pending') {
      status('awaiting_approval');
      msg = await readEncrypted(o.approvalTimeoutMs || 90000);
    }
    if (msg.type !== 'ready') throw new LinkError('protocol', 'unexpected message');
    return new LinkSession(ws, inbox, cipher, msg, o);
  } catch (e) {
    return fail(e instanceof LinkError ? e : new LinkError('protocol', String(e && e.message || e)));
  }
}

export class LinkSession {
  constructor(ws, inbox, cipher, ready, o) {
    this.ws = ws;
    this.cipher = cipher;
    this.phoneName = typeof ready.phone === 'string' ? ready.phone : 'Phone';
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
    ws.addEventListener('close', (ev) => this._shutdown(new LinkError('closed', `connection closed (${ev.code})`)));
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
