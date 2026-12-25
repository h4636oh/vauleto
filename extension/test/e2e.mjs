// End-to-end test of the browser side of Vauleto Link against the real Dart
// LinkServer. Driven by test/link_e2e_test.dart, which starts the server and
// runs: node extension/test/e2e.mjs <port>
//
// Line protocol on stdio with the Dart test:
//   node -> dart  "PAIR <qr text>"   register this pairing on the phone
//   node -> dart  "ASK <extPub>"     turn on "Ask before connecting" for that pairing (and mark it used)
//   node -> dart  "NOASK <extPub>"   turn it off (it is on by default for a scanned browser)
//   node -> dart  "IMPOSTOR"         dart starts a second server that knows every pairing secret
//                                    but not the phone's static key; answers "IMPOSTOR <port>"
//   node -> dart  "PAIRS_DONE"       dart answers "GO" once all are stored
//   node -> dart  "WAITPUSH"         dart calls pushValue('OTP','424242'), answers "PUSHED"
//   node -> dart  "WAITPUSHFILE"     dart calls pushFile(photo), answers "PUSHED"
//   node -> dart  "FILE <name> <size> <sha256 hex>"  dart checks bytes against its fixtures
//   node -> dart  "E2E PASS" / "E2E FAIL ..." then exits 0 / 1
import { createServer } from 'node:http';
import { connect as tcpConnect } from 'node:net';
import { createInterface } from 'node:readline';
import {
  LinkError, PROTOCOL_VERSION, addressToUrl, b64uDecode, b64uEncode, buildTranscript, confirmExt, confirmPhone,
  connect, createPairing, deriveSessionKeys, deviceNameOf, discover, findPhone, generateX25519, isCurrentPairing,
  pairingQrText, phoneLabel, probe, probeOnce, probeTag, randomBytes, tagQuery, x25519,
} from '../src/protocol.js';

const port = Number(process.argv[2]);
const phone = `127.0.0.1:${port}`;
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
const hexHash = async (bytes) => Buffer.from(await crypto.subtle.digest('SHA-256', bytes)).toString('hex');
const reportFile = async (f) => console.log(`FILE ${f.name.replace(/\s/g, '_')} ${f.bytes.length} ${await hexHash(f.bytes)}`);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Sends raw bytes to the phone's port; resolves everything it answers before closing. */
function rawRequest(text) {
  return new Promise((resolve) => {
    const chunks = [];
    const sock = tcpConnect(port, '127.0.0.1', () => sock.write(text));
    sock.on('data', (d) => chunks.push(d));
    sock.on('error', () => {});
    sock.on('close', () => resolve(Buffer.concat(chunks)));
    setTimeout(() => sock.destroy(), 3000);
  });
}
const httpGet = (path, headers = '') => rawRequest(`GET ${path} HTTP/1.1\r\nHost: x\r\n${headers}\r\n`);

async function strangerChecks(good, unknown) {
  const now = Math.floor(Date.now() / 1000);
  // A fresh, valid query each time (each nonce works once).
  const fresh = () => tagQuery(good);
  const parts = async (t = now) => {
    const nonce = randomBytes(16);
    return { k: await probeTag(good, nonce, t), n: b64uEncode(nonce), t };
  };
  const p1 = await parts(), p2 = await parts();
  const n = b64uEncode(randomBytes(16));
  const unknownNonce = randomBytes(16);
  // What protocol 1 sent: a static tag, HMAC(S, "vauleto-link probe v1")[0..16].
  const k = await crypto.subtle.importKey('raw', b64uDecode(good.secret, 32), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const v1Tag = b64uEncode(new Uint8Array(await crypto.subtle.sign('HMAC', k, new TextEncoder().encode('vauleto-link probe v1'))).subarray(0, 16));
  const silent = [
    ['/', 'plain GET /'],
    ['/v2', 'GET /v2 without a tag'],
    [`/v2/probe?n=${n}&t=${now}`, 'probe without a tag'],
    [`/v2/probe?k=${b64uEncode(randomBytes(16))}&n=${n}&t=${now}`, 'probe with a random tag'],
    [`/v2/probe?k=${await probeTag(unknown, unknownNonce, now)}&n=${b64uEncode(unknownNonce)}&t=${now}`,
      'probe with the tag of a pairing the phone never scanned'],
    [`/v2/probe?k=${p1.k}&t=${now}`, 'probe with the right tag but no nonce'],
    [`/v2/probe?k=${p1.k}&n=${p1.n}`, 'probe with the right tag but no time'],
    [`/v2/probe?k=${p1.k}&n=${b64uEncode(randomBytes(16))}&t=${now}`, 'probe whose tag belongs to another nonce'],
    [`/v2/probe?${await fresh()}`, 'right tag from a web page origin', 'Origin: https://evil.example\r\n'],
    [`/v1/probe?${await fresh()}`, 'right tag on another path'],
    [`/v1/probe?k=${v1Tag}&n=${n}`, 'protocol 1 static tag'],
  ];
  for (const [path, what, headers] of silent) {
    const got = await httpGet(path, headers);
    assert(got.length === 0, `${what}: no answer at all (connection dropped, 0 bytes)`);
  }
  const post = await rawRequest(`POST /v2/probe?k=${p2.k}&n=${p2.n}&t=${p2.t} HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n`);
  assert(post.length === 0, 'POST with the right tag: no answer');
  const wsNoTag = await new Promise((r) => {
    const ws = new WebSocket(`ws://${phone}/v2`);
    ws.onopen = () => { ws.close(); r('open'); };
    ws.onerror = () => r('error');
  });
  assert(wsNoTag === 'error', 'WebSocket without a tag is dropped');
}

async function main() {
  step = 'pairing';
  const good = await createPairing('E2E Browser');
  const denied = await createPairing('Denied Browser');
  const asking = await createPairing('Asking Browser');
  const unknown = await createPairing('Never Paired');

  step = 'silent before pairing';
  assert(await discover({ pairing: good, candidates: [phone] }) === null, 'phone does not answer before it scanned the code');
  await strangerChecks(good, unknown);

  console.log(`PAIR ${pairingQrText(good)}`);
  console.log(`PAIR ${pairingQrText(denied)}`);
  console.log(`PAIR ${pairingQrText(asking)}`);
  assert(isCurrentPairing(good) && good.v === PROTOCOL_VERSION && !('extPrivJwk' in good) && good.extPriv.extractable === false,
    'pairing key is a non-extractable CryptoKey');
  assert(pairingQrText(good).startsWith(`vauleto-pair:${PROTOCOL_VERSION}:`), 'QR carries the protocol version');
  console.log(`ASK ${denied.extPub}`);
  console.log(`ASK ${asking.extPub}`);
  console.log('PAIRS_DONE');
  assert((await nextLine()) === 'GO', 'phone stored the pairings');

  step = 'stranger probes';
  await strangerChecks(good, unknown);
  const q = await tagQuery(good);
  const ok200 = await httpGet(`/v2/probe?${q}`, 'Origin: chrome-extension://abcdefghijklmnopabcdefghijklmnop\r\n');
  const head = ok200.toString('latin1');
  assert(/^HTTP\/1\.1 200/.test(head) && /access-control-allow-origin: chrome-extension:\/\/abcdefghijklmnop/i.test(head),
    'right tag + nonce from an extension origin: 200 with CORS for that origin');
  assert(!/vauleto|dart/i.test(head.split('\r\n\r\n')[0]), 'reply headers carry no product banner');
  const replayed = await httpGet(`/v2/probe?${q}`, 'Origin: chrome-extension://abcdefghijklmnopabcdefghijklmnop\r\n');
  assert(replayed.length === 0, 'the same tag again (a recorded probe replayed): no answer');
  const skewed = await probeOnce(phone, { ...good, clockOffset: 30 * 60 * 1000 });
  assert(skewed.hit, 'a browser clock 30 minutes off still finds the phone');

  step = 'discovery';
  // A decoy HTTP server that answers every probe with a made-up proof.
  let decoyHits = 0;
  const decoy = createServer((req, res) => {
    decoyHits++;
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ v: PROTOCOL_VERSION, p: b64uEncode(randomBytes(32)) }));
  });
  await new Promise((r) => decoy.listen(0, '127.0.0.1', r));
  const decoyAddr = `127.0.0.1:${decoy.address().port}`;
  assert(!(await probe(decoyAddr, good)), 'a server without the pairing secret cannot pass the probe');
  const detail = await probeOnce(phone, good);
  assert(detail.hit && detail.ip === phone, `probe reply vouches for the phone's address (${detail.ip})`);
  assert(!(await probeOnce(phone, unknown)).hit, 'an unpaired browser gets no reply');
  const candidates = [
    '127.0.0.2:' + port, // nothing listening (refused)
    '127.0.0.1:1', // refused
    '192.0.2.1:' + port, // TEST-NET, times out
    decoyAddr, // answers, wrong proof
    ...Array.from({ length: 40 }, (_, i) => `127.0.0.${3 + i}:${port}`),
    phone,
    '127.0.0.99:' + port,
  ];
  const t0 = Date.now();
  const found = await discover({ pairing: good, candidates, concurrency: 8, timeoutMs: 400 });
  assert(found === phone, `discovery found the phone among ${candidates.length} candidates in ${Date.now() - t0} ms, nothing typed`);
  assert(decoyHits >= 2, 'decoy was probed and rejected');
  assert(await discover({ pairing: unknown, candidates: [phone, decoyAddr] }) === null, 'unpaired browser finds nothing');
  const ctl = new AbortController();
  setTimeout(() => ctl.abort(), 1200);
  assert(await findPhone({ pairing: unknown, candidates: [phone], signal: ctl.signal, pauseMs: 200 }) === null,
    'search loop stops when cancelled');
  decoy.close();
  const { url } = addressToUrl(found);

  step = 'connect';
  const tConnect = Date.now();
  const statuses = [];
  const pushes = [];
  let closedWith = null;
  const pushedFiles = [];
  const devices = [];
  const session = await connect({
    url, pairing: good,
    onDevice: (d) => devices.push(d),
    onStatus: (s) => statuses.push(s),
    onPush: (p) => pushes.push(p),
    onPushFile: (f) => pushedFiles.push(f),
    onClose: (e) => (closedWith = e),
  });
  assert(!statuses.includes('awaiting_approval') && !statuses.includes('waiting'),
    `auto-pair: freshly paired browser connected (handshake ${Date.now() - tConnect} ms) with no Allow tap (statuses: ${statuses.join(',')})`);
  assert(typeof session.phoneKey === 'string' && b64uDecode(session.phoneKey, 32).length === 32,
    'the phone presented its static key (pinned with the pairing from now on)');
  good.phoneKey = session.phoneKey;
  good.state = 'paired';
  assert(Number.isSafeInteger(session.clockOffset) && Math.abs(session.clockOffset) < 5000, 'ready carries the phone clock');
  // Now that it has connected once, tags must be within an hour of the phone's clock.
  for (const [d, what] of [[-2 * 3600, 'made 2 hours ago'], [2 * 3600, 'for 2 hours ahead']]) {
    const nonce = randomBytes(16);
    const t = Math.floor(Date.now() / 1000) + d;
    const got = await httpGet(`/v2/probe?k=${await probeTag(good, nonce, t)}&n=${b64uEncode(nonce)}&t=${t}`);
    assert(got.length === 0, `probe with a valid tag ${what}: no answer`);
  }
  assert(session.phoneName === 'Vauleto Test Phone', 'ready message names the phone');
  // This server has no device name (an older phone, or none known): the
  // extension falls back to "your phone".
  assert(session.deviceName === null && devices.length === 0 && phoneLabel(session.deviceName) === 'your phone'
    && phoneLabel(null, true) === 'Your phone', 'no device name from the phone: "your phone"');
  assert(deviceNameOf({ device: '  Pixel\n 8 ' }) === 'Pixel 8' && deviceNameOf({ device: 7 }) === null
    && deviceNameOf({ device: '   ' }) === null && [...deviceNameOf({ device: 'x'.repeat(60) })].length === 40,
  'device names are cleaned (whitespace, control characters, 40 characters at most)');

  step = 'list';
  const docs = await session.list();
  assert(docs.length === 3, 'list returns all documents');
  assert(session.features.includes('files'), 'phone announces file support');
  const passport = docs.find((d) => d.title === 'Passport');
  assert(passport && passport.person === 'Asha' && passport.tags.includes('IDs'), 'title, person and tags listed');
  assert(passport.fields.map((f) => f.label).join('|') === 'Number|Expiry|Emails [1]|Emails [2]', 'field labels listed in order');
  assert(passport.primary === 'Passport > Number', 'primary field path listed');
  const raw = JSON.stringify(docs);
  assert(!raw.includes('P1234567') && !raw.includes('hunter2') && !raw.includes('a@example.com'), 'list carries no values');
  assert(raw.length < 4000 && !raw.includes('base64') && !raw.includes('"data"'), `list carries no file bytes (${raw.length} chars)`);
  const scans = passport.files;
  assert(scans.length === 2 && scans[0].kind === 'image' && scans[0].mime === 'image/jpeg' && scans[0].name === 'Passport 1.jpg' &&
    scans[1].kind === 'pdf' && scans[1].name === 'Passport scan.pdf', 'attachments listed with id, name, kind, mime');
  assert(scans.every((f) => Number.isInteger(f.size) && f.size > 0), `attachment sizes listed (${scans.map((f) => f.size)})`);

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

  step = 'files';
  const photo = await session.getFile(passport.id, scans[0].id);
  assert(photo.bytes.length === scans[0].size && photo.bytes[0] === 0xff && photo.bytes[1] === 0xd8, 'photo fetched (JPEG, listed size)');
  await reportFile(photo);
  const pdf = await session.getFile(passport.id, scans[1].id);
  assert(new TextDecoder().decode(pdf.bytes.subarray(0, 5)) === '%PDF-' && pdf.kind === 'pdf', 'PDF fetched');
  await reportFile(pdf);
  const archive = docs.find((d) => d.title === 'Archive');
  const big = archive.files.find((f) => f.kind === 'pdf');
  const progress = [];
  const [bigFile] = await Promise.all([
    session.getFile(archive.id, big.id, (p) => progress.push(p.received)),
    session.ping(), // other requests keep flowing during a transfer
  ]);
  assert(bigFile.bytes.length === 3 * 1024 * 1024 && progress.length >= 24 && progress.at(-1) === bigFile.bytes.length,
    `3 MiB file reassembled from ${progress.length - 1} chunks with progress`);
  await reportFile(bigFile);
  const huge = archive.files.find((f) => f.kind === 'image');
  try {
    await session.getFile(archive.id, huge.id);
    throw new Error('huge file was sent');
  } catch (e) {
    assert(e.code === 'too_large' && e.max === 4 * 1024 * 1024 && e.size === huge.size, 'oversized file refused with too_large');
  }
  await expectError(session.getFile(passport.id, scans[0].id), 'rate_limited', 'file fetches rate limited separately');
  await expectError(session.getFile(passport.id, 'nope'), 'rate_limited', 'still limited (bucket empty)');
  console.log('WAITPUSHFILE');
  assert((await nextLine()) === 'PUSHED', 'phone pushed a file');
  for (let i = 0; i < 100 && pushedFiles.length === 0; i++) await sleep(50);
  assert(pushedFiles.length === 1 && pushedFiles[0].kind === 'image', `pushed file received (${pushedFiles[0]?.name})`);
  await reportFile(pushedFiles[0]);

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

  step = 'ask before connecting is the default';
  {
    const st = [];
    const again = await connect({ url, pairing: good, requirePinned: true, onStatus: (x) => st.push(x) });
    assert(st.includes('awaiting_approval') && again.phoneKey === good.phoneKey,
      'a scanned browser asks before connecting by default (only its first connection after the scan did not)');
    again.close();
    console.log(`NOASK ${good.extPub}`);
    await sleep(200);
  }

  step = 'phone identity';
  await expectError(connect({ url, pairing: { ...good, phoneKey: b64uEncode(randomBytes(32)) } }), 'phone_changed',
    'a phone with another static key than the pinned one is refused');
  await expectError(connect({ url, pairing: { ...good, phoneKey: undefined }, requirePinned: true }), 'phone_changed',
    'a paired browser without a pinned key accepts no phone');
  console.log('IMPOSTOR');
  const impostorLine = await nextLine();
  assert(impostorLine.startsWith('IMPOSTOR '), 'impostor phone started');
  const impostorAddr = `127.0.0.1:${impostorLine.split(' ')[1]}`;
  assert(await probe(impostorAddr, good), 'the impostor (it knows the pairing secret, e.g. from a photo of the QR) passes the probe');
  await expectError(connect({ url: addressToUrl(impostorAddr).url, pairing: good, requirePinned: true }), 'phone_changed',
    'but cannot pose as the phone: its static key is not the pinned one');
  await expectError(fakeStaticHello(good, impostorAddr), 'phone_auth_failed',
    'nor by sending the real phone\'s static key (it cannot compute DH with it)');

  step = 'frame limits';
  {
    // Before the handshake: a big frame closes the socket at once.
    const ws = new WebSocket(`ws://${phone}/v2?${await tagQuery(good)}`);
    await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
    const closed = new Promise((r) => ws.addEventListener('close', (e) => r(e.code)));
    ws.send('x'.repeat(100 * 1024));
    const code = await Promise.race([closed, sleep(3000).then(() => 'open')]);
    assert(code !== 'open', `100 KiB frame before the handshake: connection closed (${code})`);
    // After it: a large request (far above the pre-handshake limit) is fine.
    const s5 = await connect({ url, pairing: good, requirePinned: true });
    const big = await s5._request({ type: 'ping', pad: 'p'.repeat(300 * 1024) });
    assert(big.type === 'pong', 'a 300 KiB request after the handshake is accepted');
    s5.close();
  }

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

  step = 'reconnect';
  {
    const t0 = Date.now();
    let lane = null;
    const again = await findPhone({ pairing: good, known: [phone], mdns: false, subnets: false, onFound: (i) => (lane = i.lane) });
    const st = [];
    const s3 = await connect({ url: addressToUrl(again).url, pairing: good, onStatus: (x) => st.push(x) });
    const ms = Date.now() - t0;
    assert(again === phone && lane === 'known' && !st.includes('awaiting_approval') && ms < 1000,
      `reconnect via the remembered address: found and connected in ${ms} ms, no prompt`);
    s3.close();
  }

  step = 'ask before connecting';
  {
    const st = [];
    const s4 = await connect({ url, pairing: asking, onStatus: (x) => st.push(x) });
    assert(st.includes('awaiting_approval'), '"Ask before connecting" on: the phone asked (Allow) before ready');
    assert((await s4.list()).length === 3, 'allowed browser can list');
    s4.close();
  }

  step = 'negative handshakes';
  await expectError(connect({ url, pairing: unknown }), 'unreachable', 'unpaired browser cannot even open a socket');
  await expectError(mismatchedHello(good, denied), 'unknown_browser', 'tag of one browser with the key of another rejected');
  await expectError(connect({ url, pairing: { ...good, secret: b64uEncode(randomBytes(32)) }, tagPairing: good }),
    'phone_auth_failed',
    'wrong pairing secret rejected by the extension');
  await expectError(connect({ url, pairing: denied }), 'denied', '"Ask before connecting" + Deny: denial reported');
  await expectError(maliciousConfirm(good), 'bad_confirm', 'confirm made with a wrong secret rejected by the phone');
  await expectError(connect({ url: addressToUrl('127.0.0.1:1').url, pairing: good }), 'unreachable', 'unreachable address');

  console.log('E2E PASS');
}

// A client that knows the extension key but not the pairing secret, and
// ignores the phone's (failing) confirmation to see if the phone lets it in.
async function maliciousConfirm(pairing) {
  const ws = new WebSocket(`ws://${phone}/v2?${await tagQuery(pairing)}`);
  ws.binaryType = 'arraybuffer';
  const msgs = [];
  let closed = false;
  ws.addEventListener('message', (e) => msgs.push(e.data));
  ws.addEventListener('close', () => (closed = true));
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  const priv = pairing.extPriv;
  const eph = await generateX25519();
  const extNonce = randomBytes(32);
  ws.send(JSON.stringify({ t: 'hello', v: PROTOCOL_VERSION, id: pairing.extPub, e: b64uEncode(eph.publicKey), n: b64uEncode(extNonce) }));
  while (!msgs.length) await sleep(10);
  const h = JSON.parse(msgs.shift());
  const phoneEph = b64uDecode(h.e, 32);
  const phoneStatic = b64uDecode(h.s, 32);
  const transcript = buildTranscript({ extLong: b64uDecode(pairing.extPub), extEph: eph.publicKey, extNonce, phoneStatic, phoneEph,
    phoneNonce: b64uDecode(h.n, 32) });
  const keys = await deriveSessionKeys(await x25519(eph.privateKey, phoneEph), await x25519(priv, phoneEph),
    await x25519(eph.privateKey, phoneStatic), randomBytes(32), transcript);
  ws.send(JSON.stringify({ t: 'confirm', c: b64uEncode(await confirmExt(keys, transcript)) }));
  for (let i = 0; i < 100 && !msgs.length && !closed; i++) await sleep(20);
  const reply = msgs.length && typeof msgs[0] === 'string' ? JSON.parse(msgs[0]) : null;
  ws.close();
  if (reply && reply.t === 'error') throw new LinkError(reply.code);
  throw new Error(`phone answered ${JSON.stringify(reply)}`);
}

// Opens the door with one pairing's tag, then says hello as another browser.
async function mismatchedHello(tagOf, helloAs) {
  const ws = new WebSocket(`ws://${phone}/v2?${await tagQuery(tagOf)}`);
  const msgs = [];
  ws.addEventListener('message', (e) => msgs.push(e.data));
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  const eph = await generateX25519();
  ws.send(JSON.stringify({ t: 'hello', v: PROTOCOL_VERSION, id: helloAs.extPub, e: b64uEncode(eph.publicKey), n: b64uEncode(randomBytes(32)) }));
  for (let i = 0; i < 100 && !msgs.length; i++) await sleep(20);
  ws.close();
  const reply = msgs.length ? JSON.parse(msgs[0]) : null;
  if (reply && reply.t === 'error') throw new LinkError(reply.code);
  throw new Error(`phone answered ${JSON.stringify(reply)}`);
}

// The impostor's view: it knows S (and so the keys of dh1/dh2) and the real
// phone's static public key, but not its private key. Checks that the
// extension's confirmPhone check fails when the impostor claims that key:
// here we play the extension side against the impostor and compute what the
// impostor could, to show its confirmation cannot match.
async function fakeStaticHello(pairing, impostorAddr) {
  const ws = new WebSocket(`ws://${impostorAddr}/v2?${await tagQuery(pairing)}`);
  const msgs = [];
  ws.addEventListener('message', (e) => msgs.push(e.data));
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  const eph = await generateX25519();
  const extNonce = randomBytes(32);
  ws.send(JSON.stringify({ t: 'hello', v: PROTOCOL_VERSION, id: pairing.extPub, e: b64uEncode(eph.publicKey), n: b64uEncode(extNonce) }));
  for (let i = 0; i < 100 && !msgs.length; i++) await sleep(20);
  ws.close();
  const h = JSON.parse(msgs[0]);
  // Swap in the pinned (real) static key, as an impostor would have to.
  const phoneStatic = b64uDecode(pairing.phoneKey, 32);
  const phoneEph = b64uDecode(h.e, 32);
  const transcript = buildTranscript({ extLong: b64uDecode(pairing.extPub), extEph: eph.publicKey, extNonce, phoneStatic, phoneEph,
    phoneNonce: b64uDecode(h.n, 32) });
  const keys = await deriveSessionKeys(await x25519(eph.privateKey, phoneEph), await x25519(pairing.extPriv, phoneEph),
    await x25519(eph.privateKey, phoneStatic), b64uDecode(pairing.secret, 32), transcript);
  if (b64uEncode(await confirmPhone(keys, transcript)) !== h.c) throw new LinkError('phone_auth_failed');
  throw new Error('impostor produced a valid confirmation');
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
