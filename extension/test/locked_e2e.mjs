// End-to-end test of "phone locked" behaviour against the real Dart
// LinkServer: the locked notice + automatic reconnect after unlock, and
// "Use while locked" (PIN, wrong PINs, tickets, binding, revocation).
// Driven by test/link_locked_e2e_test.dart: node extension/test/locked_e2e.mjs <port>
//
// Line protocol (node -> dart, dart answers one line):
//   PAIR <qr text>               store a pairing (no answer)
//   PAIRS_DONE                   -> GO
//   LOCK                         vault locks            -> LOCKED <running 0|1>
//   UNLOCK                       vault unlocks (server restarted on the same port if it stopped) -> UNLOCKED
//   ENABLE <extPub> <pin>        "Use while locked" on  -> ENABLED
//   FORGET <extPub>              forget its tickets     -> FORGOT
//   DISABLE <extPub>             turn it off            -> DISABLED
//   ADVANCE <ms>                 move the escrow clock  -> ADVANCED
//   then "LOCKED E2E PASS" / "LOCKED E2E FAIL ..."
import { createInterface } from 'node:readline';
import {
  FrameCipher, LinkError, b64uDecode, b64uEncode, buildTranscript, confirmExt, confirmPhone, connect, createPairing,
  PROTOCOL_VERSION, deriveSessionKeys, discover, generateX25519, pairingQrText, randomBytes, tagQuery, x25519,
} from '../src/protocol.js';

const port = Number(process.argv[2]);
const phone = `127.0.0.1:${port}`;
const url = `ws://${phone}/v2`;
const rl = createInterface({ input: process.stdin });
const lines = [];
const waiters = [];
rl.on('line', (l) => (waiters.length ? waiters.shift()(l) : lines.push(l)));
const nextLine = () => new Promise((r) => (lines.length ? r(lines.shift()) : waiters.push(r)));
const ask = async (cmd) => { console.log(cmd); return nextLine(); };

let step = 'start';
const ok = (msg) => console.log(`  ok  ${msg}`);
function assert(cond, msg) {
  if (!cond) throw new Error(`assertion failed: ${msg}`);
  ok(msg);
}
async function expectError(promise, code, msg) {
  try {
    await promise;
  } catch (e) {
    if (e instanceof LinkError && e.code === code) return ok(`${msg} (${code})`);
    throw new Error(`${msg}: expected ${code}, got ${e && (e.code || e.message)}`);
  }
  throw new Error(`${msg}: expected ${code}, but it succeeded`);
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const found = (pairing) => discover({ pairing, candidates: [phone] });

/** Connects and resolves {session, closed: Promise<LinkError>}. */
async function open(pairing, extra = {}) {
  let closedResolve;
  const closed = new Promise((r) => (closedResolve = r));
  const session = await connect({ url, pairing, onClose: (e) => closedResolve(e), ...extra });
  return { session, closed };
}

/** A hand-made handshake up to the phone's `pending`, to send a forged unlock. */
async function rawUntilPending(pairing) {
  const ws = new WebSocket(`${url}?${await tagQuery(pairing)}`);
  ws.binaryType = 'arraybuffer';
  const queue = [];
  const wait = [];
  ws.onmessage = (ev) => (wait.length ? wait.shift()(ev.data) : queue.push(ev.data));
  let closed = false;
  ws.onclose = () => { closed = true; while (wait.length) wait.shift()(null); };
  const next = () => new Promise((r) => (queue.length ? r(queue.shift()) : closed ? r(null) : wait.push(r)));
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  const eph = await generateX25519();
  const extNonce = randomBytes(32);
  ws.send(JSON.stringify({ t: 'hello', v: PROTOCOL_VERSION, id: pairing.extPub, e: b64uEncode(eph.publicKey),
    n: b64uEncode(extNonce) }));
  const h2 = JSON.parse(await next());
  const phoneStatic = b64uDecode(h2.s, 32);
  const phoneEph = b64uDecode(h2.e, 32);
  const phoneNonce = b64uDecode(h2.n, 32);
  const priv = pairing.extPriv;
  const t = buildTranscript({ extLong: b64uDecode(pairing.extPub, 32), extEph: eph.publicKey, extNonce, phoneStatic, phoneEph,
    phoneNonce });
  const keys = await deriveSessionKeys(await x25519(eph.privateKey, phoneEph), await x25519(priv, phoneEph),
    await x25519(eph.privateKey, phoneStatic), b64uDecode(pairing.secret, 32), t);
  if (b64uEncode(await confirmPhone(keys, t)) !== h2.c) throw new Error('phone confirm');
  ws.send(JSON.stringify({ t: 'confirm', c: b64uEncode(await confirmExt(keys, t)) }));
  const cipher = new FrameCipher(keys.e2p, keys.p2e);
  const pending = await cipher.open(new Uint8Array(await next()));
  return { ws, cipher, pending, next, isClosed: () => closed };
}

async function main() {
  const good = await createPairing('Locked Browser');
  const other = await createPairing('Other Browser');
  console.log(`PAIR ${pairingQrText(good)}`);
  console.log(`PAIR ${pairingQrText(other)}`);
  assert((await ask('PAIRS_DONE')) === 'GO', 'phone stored the pairings');

  // ---- 1. Without "Use while locked": locked notice, silence, auto-reconnect.
  step = 'locked notice';
  let { session, closed } = await open(good);
  assert(!session.locked, 'unlocked phone: connected without a PIN');
  assert((await session.list()).length > 0, 'listed documents');
  assert((await ask('LOCK')) === 'LOCKED 0', 'vault locked: the server stopped (no browser has Use while locked)');
  const why = await closed;
  assert(why.code === 'locked', `the extension learns the phone locked (onClose code "${why.code}")`);
  assert(await found(good) === null, 'locked phone is silent (no probe answer)');

  step = 'auto-reconnect';
  // What the popup does after "locked": keep searching quietly.
  const t0 = Date.now();
  const search = (async () => {
    for (;;) {
      const hit = await found(good);
      if (hit) return hit;
      await sleep(200);
    }
  })();
  await sleep(600);
  assert((await ask('UNLOCK')) === 'UNLOCKED', 'vault unlocked again');
  const hit = await search;
  ({ session, closed } = await open(good));
  assert(hit && !session.locked, `found and reconnected by itself after unlock (${Date.now() - t0} ms)`);
  session.close();

  // ---- 2. "Use while locked".
  step = 'enable';
  assert((await ask(`ENABLE ${good.extPub} 493817`)) === 'ENABLED', 'Use while locked on for one browser');
  assert((await ask('LOCK')) === 'LOCKED 1', 'vault locked: server keeps running for that browser');
  assert(await found(other) === null, 'a paired browser WITHOUT the feature gets no answer while locked');
  assert(await found(good) !== null, 'the browser with the feature finds the phone');
  await expectError(connect({ url, pairing: good, approvalTimeoutMs: 1500 }), 'timeout',
    'an extension that cannot ask for a PIN just waits (older extensions)');

  step = 'forged unlock';
  const raw = await rawUntilPending(good);
  assert(raw.pending.type === 'pending' && raw.pending.why === 'pin' && raw.pending.left === 5,
    'phone asks for the PIN: pending why=pin, 5 tries left');
  assert(raw.pending.device === 'Pixel 8', 'pending names the phone (device "Pixel 8"), encrypted');
  raw.ws.send(await raw.cipher.seal({ type: 'unlock', bind: b64uEncode(randomBytes(32)), pin: '493817' }));
  await raw.next();
  assert(raw.isClosed(), 'an unlock not bound to this handshake closes the connection');

  step = 'wrong then right PIN';
  const asked = [];
  const devices = [];
  ({ session, closed } = await open(good, {
    onDevice: (d) => devices.push([d, asked.length]),
    onPin: async (info) => {
      asked.push(info);
      if (asked.length === 1) return { pin: '111112' };
      if (info.wait) await ask(`ADVANCE ${info.wait}`);
      return { pin: '493817', remember: 3600 };
    },
  }));
  assert(asked.length === 2 && asked[1].code === 'wrong_pin' && asked[1].left === 4,
    'wrong PIN reported with 4 tries left, then asked again');
  assert(asked[1].wait > 0, `wrong PIN gives a delay (${asked[1].wait} ms)`);
  assert(session.locked && session.ticket instanceof Uint8Array, 'right PIN: ready (locked) with a remember ticket');
  assert(devices.length >= 1 && devices[0][0] === 'Pixel 8' && devices[0][1] === 0 && session.deviceName === 'Pixel 8',
    'the phone named itself before the PIN was asked, and again in ready');
  const docs = await session.list();
  const passport = docs.find((d) => d.title === 'Passport');
  assert(passport, 'listed documents while locked');
  const { value } = await session.get(passport.id, 'Passport > Number');
  assert(value === 'P1234567', 'got a value while locked');
  const scan = passport.files[0];
  const f = await session.getFile(passport.id, scan.id);
  assert(f.bytes.length === scan.size, 'got a scan while locked');
  const ticket = session.ticket;
  session.close();
  await closed;

  step = 'ticket';
  ({ session, closed } = await open(good, { ticket, onPin: async () => { throw new Error('PIN asked despite ticket'); } }));
  assert(session.locked, 'remembered ticket reconnects without the PIN');
  session.close();
  let rejected = 0;
  ({ session, closed } = await open(good, {
    ticket: randomBytes(32), onTicketRejected: () => rejected++, onPin: async () => ({ pin: '493817' }),
  }));
  assert(rejected === 1 && session.locked && session.ticket === null, 'an unknown ticket is rejected, PIN works, no new ticket unasked');
  session.close();
  assert((await ask(`FORGET ${good.extPub}`)) === 'FORGOT', 'phone forgot remembered browsers');
  rejected = 0;
  await expectError(connect({ url, pairing: good, ticket, onTicketRejected: () => rejected++, onPin: async () => null }),
    'cancelled', 'revoked ticket no longer works (PIN asked; cancelled)');
  assert(rejected === 1, 'revoked ticket reported as rejected');

  step = 'revoke while connected';
  ({ session, closed } = await open(good, { onPin: async () => ({ pin: '493817' }) }));
  assert((await ask(`DISABLE ${good.extPub}`)) === 'DISABLED', 'turned off on the phone');
  const end = await closed;
  assert(end.code === 'revoked', `open locked connection ends (${end.code})`);
  await sleep(300);
  assert(await found(good) === null, 'and the phone is silent to it now');

  step = 'five wrong PINs';
  assert((await ask('UNLOCK')) === 'UNLOCKED', 'unlocked');
  assert((await ask(`ENABLE ${other.extPub} 827364`)) === 'ENABLED', 'Use while locked on for the other browser');
  assert((await ask('LOCK')) === 'LOCKED 1', 'locked');
  let tries = 0;
  await expectError(connect({
    url, pairing: other,
    onPin: async (info) => {
      if (info.wait) await ask(`ADVANCE ${info.wait}`);
      tries++;
      return { pin: '000111' };
    },
  }), 'pin_locked', 'fifth wrong PIN ends it');
  assert(tries === 5, 'exactly five PINs were tried');
  await sleep(300);
  assert(await found(other) === null, 'after five wrong PINs the phone is silent to that browser');

  console.log('LOCKED E2E PASS');
}

main().then(() => process.exit(0), (e) => {
  console.log(`LOCKED E2E FAIL at ${step}: ${e && e.stack || e}`);
  process.exit(1);
});
