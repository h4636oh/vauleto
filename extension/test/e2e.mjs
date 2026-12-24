// End-to-end test of the browser side of Vauleto Link against the real Dart
// LinkServer. Driven by test/link_e2e_test.dart, which starts the server and
// runs: node extension/test/e2e.mjs <port>
//
// Line protocol on stdio with the Dart test:
//   node -> dart  "PAIR <qr text>"   register this pairing on the phone
//   node -> dart  "PAIRS_DONE"       dart answers "GO" once all are stored
//   node -> dart  "WAITPUSH"         dart calls pushValue('OTP','424242'), answers "PUSHED"
//   node -> dart  "E2E PASS" / "E2E FAIL ..." then exits 0 / 1
import { createInterface } from 'node:readline';
import {
  LinkError, addressToUrl, b64uDecode, b64uEncode, buildTranscript, confirmExt, connect, createPairing,
  deriveSessionKeys, generateX25519, pairingQrText, randomBytes, x25519,
} from '../src/protocol.js';

const port = Number(process.argv[2]);
const { url } = addressToUrl(`127.0.0.1:${port}`);
const rl = createInterface({ input: process.stdin });
const lines = [];
const waiters = [];
rl.on('line', (l) => (waiters.length ? waiters.shift()(l) : lines.push(l)));
const nextLine = () => new Promise((r) => (lines.length ? r(lines.shift()) : waiters.push(r)));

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

async function main() {
  step = 'pairing';
  const good = await createPairing('E2E Browser');
  const denied = await createPairing('Denied Browser');
  const unknown = await createPairing('Never Paired');
  console.log(`PAIR ${pairingQrText(good)}`);
  console.log(`PAIR ${pairingQrText(denied)}`);
  console.log('PAIRS_DONE');
  assert((await nextLine()) === 'GO', 'phone stored the pairings');

  step = 'connect';
  const statuses = [];
  const pushes = [];
  let closedWith = null;
  const session = await connect({
    url, pairing: good,
    onStatus: (s) => statuses.push(s),
    onPush: (p) => pushes.push(p),
    onClose: (e) => (closedWith = e),
  });
  assert(statuses.includes('awaiting_approval'), 'waited for approval on the phone');
  assert(session.phoneName === 'Vauleto Test Phone', 'ready message names the phone');

  step = 'list';
  const docs = await session.list();
  assert(docs.length === 2, 'list returns both documents');
  const passport = docs.find((d) => d.title === 'Passport');
  assert(passport && passport.person === 'Asha' && passport.tags.includes('IDs'), 'title, person and tags listed');
  assert(passport.fields.map((f) => f.label).join('|') === 'Number|Expiry|Emails [1]|Emails [2]', 'field labels listed in order');
  assert(passport.primary === 'Passport > Number', 'primary field path listed');
  const raw = JSON.stringify(docs);
  assert(!raw.includes('P1234567') && !raw.includes('hunter2') && !raw.includes('a@example.com'), 'list carries no values');

  step = 'get';
  const v = await session.get(passport.id, passport.primary);
  assert(v.value === 'P1234567' && v.label === 'Number', 'get returns the value');
  const wifi = docs.find((d) => d.title === 'Wi-Fi');
  const w = await session.get(wifi.id, wifi.fields[0].path);
  assert(w.value === 'hunter2-secret', 'get works for a root-level value');
  await expectError(session.get(passport.id, 'Passport > Nope'), 'not_found', 'unknown path');
  await session.ping();
  ok('ping');

  step = 'push';
  console.log('WAITPUSH');
  assert((await nextLine()) === 'PUSHED', 'phone reports a connected browser for push');
  for (let i = 0; i < 50 && pushes.length === 0; i++) await sleep(50);
  assert(pushes.length === 1 && pushes[0].label === 'OTP' && pushes[0].value === '424242', 'push received');

  step = 'rate limit';
  const results = await Promise.allSettled(Array.from({ length: 6 }, () => session.get(passport.id, passport.primary)));
  const limited = results.filter((r) => r.status === 'rejected' && r.reason.code === 'rate_limited').length;
  const served = results.filter((r) => r.status === 'fulfilled').length;
  assert(limited >= 1 && served >= 1, `gets are rate limited (${served} served, ${limited} refused)`);

  step = 'replay';
  let lastFrame = null;
  const realSend = session.ws.send.bind(session.ws);
  session.ws.send = (f) => {
    lastFrame = f;
    realSend(f);
  };
  await session.ping();
  realSend(lastFrame); // replay the exact same encrypted frame
  for (let i = 0; i < 60 && !closedWith; i++) await sleep(50);
  assert(closedWith !== null, 'phone closes the connection on a replayed frame');

  step = 'tampered frame';
  {
    const s2 = await connect({ url, pairing: good });
    let closed = false;
    s2.onClose = () => (closed = true);
    const frame = await s2.cipher.seal({ type: 'ping', rid: 99 });
    frame[frame.length - 1] ^= 1;
    s2.ws.send(frame);
    for (let i = 0; i < 60 && !closed; i++) await sleep(50);
    assert(closed, 'phone closes the connection on a tampered frame');
  }

  step = 'negative handshakes';
  await expectError(connect({ url, pairing: unknown }), 'unknown_browser', 'unpaired browser key rejected');
  await expectError(connect({ url, pairing: { ...good, secret: b64uEncode(randomBytes(32)) } }), 'phone_auth_failed',
    'wrong pairing secret rejected by the extension');
  await expectError(connect({ url, pairing: denied }), 'denied', 'user denial reported');
  await expectError(maliciousConfirm(good), 'bad_confirm', 'confirm made with a wrong secret rejected by the phone');
  await expectError(connect({ url: addressToUrl('127.0.0.1:1').url, pairing: good }), 'unreachable', 'unreachable address');

  console.log('E2E PASS');
}

// A client that knows the extension key but not the pairing secret, and
// ignores the phone's (failing) confirmation to see if the phone lets it in.
async function maliciousConfirm(pairing) {
  const ws = new WebSocket(url);
  ws.binaryType = 'arraybuffer';
  const msgs = [];
  let closed = false;
  ws.addEventListener('message', (e) => msgs.push(e.data));
  ws.addEventListener('close', () => (closed = true));
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  const priv = await crypto.subtle.importKey('jwk', pairing.extPrivJwk, { name: 'X25519' }, false, ['deriveBits']);
  const eph = await generateX25519();
  const extNonce = randomBytes(32);
  ws.send(JSON.stringify({ t: 'hello', v: 1, id: pairing.extPub, e: b64uEncode(eph.publicKey), n: b64uEncode(extNonce) }));
  while (!msgs.length) await sleep(10);
  const h = JSON.parse(msgs.shift());
  const phoneEph = b64uDecode(h.e, 32);
  const transcript = buildTranscript({ extLong: b64uDecode(pairing.extPub), extEph: eph.publicKey, extNonce, phoneEph,
    phoneNonce: b64uDecode(h.n, 32) });
  const keys = await deriveSessionKeys(await x25519(eph.privateKey, phoneEph), await x25519(priv, phoneEph),
    randomBytes(32), transcript);
  ws.send(JSON.stringify({ t: 'confirm', c: b64uEncode(await confirmExt(keys, transcript)) }));
  for (let i = 0; i < 100 && !msgs.length && !closed; i++) await sleep(20);
  const reply = msgs.length && typeof msgs[0] === 'string' ? JSON.parse(msgs[0]) : null;
  ws.close();
  if (reply && reply.t === 'error') throw new LinkError(reply.code);
  throw new Error(`phone answered ${JSON.stringify(reply)}`);
}

const timer = setTimeout(() => {
  console.log(`E2E FAIL timeout at step ${step}`);
  process.exit(1);
}, 60000);

main().then(() => {
  clearTimeout(timer);
  rl.close();
  process.exit(0);
}, (e) => {
  console.log(`E2E FAIL at step ${step}: ${e && e.stack || e}`);
  process.exit(1);
});
