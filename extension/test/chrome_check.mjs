// Loads the unpacked extension into headless Chrome over CDP
// (Extensions.loadUnpacked; branded Chrome ignores --load-extension), opens
// popup.html as a tab and checks for console errors. It then clicks
// "Pair with phone", screenshots the page and decodes the QR with zbarimg.
// Discovery probes are pointed at a test candidate list (window.vauletoTestDiscovery,
// with the mDNS and subnet lanes off) so pairing never scans the real network.
//
//   node extension/test/chrome_check.mjs            static checks only
//   node extension/test/chrome_check.mjs <port>     also drives the popup against
//       a running LinkServer on 127.0.0.1:<port>, with the same stdio line
//       protocol as e2e.mjs (PAIR / PAIRS_DONE->GO / WAITPUSH->PUSHED). Nothing
//       is typed: the popup finds the phone among decoy candidates by itself,
//       and after a reload reconnects through its remembered address.
//       test/link_e2e_test.dart runs this when VAULETO_CHROME_E2E=1.
//
// Env: CHROME=/path/to/chrome (default google-chrome-stable);
//      VAULETO_SHOTS=<dir> saves light/dark screenshots of each view.
import { spawn, execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const extDir = resolve(dirname(fileURLToPath(import.meta.url)), '..');
// argv[2]: "<port>" (127.0.0.1) or "<host>:<port>".
const target = process.argv[2] ? (process.argv[2].includes(':') ? process.argv[2] : `127.0.0.1:${process.argv[2]}`) : null;
const port = target;
const chromeBin = process.env.CHROME || 'google-chrome-stable';
const profile = mkdtempSync(join(tmpdir(), 'vauleto-chrome-'));
const shotsDir = process.env.VAULETO_SHOTS || null;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const rl = createInterface({ input: process.stdin });
const lines = [];
const lineWaiters = [];
rl.on('line', (l) => (lineWaiters.length ? lineWaiters.shift()(l) : lines.push(l)));
const nextLine = () => new Promise((r) => (lines.length ? r(lines.shift()) : lineWaiters.push(r)));

const chrome = spawn(chromeBin, [
  '--headless=new', '--remote-debugging-pipe', '--enable-unsafe-extension-debugging',
  `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check', '--disable-gpu',
  '--window-size=420,700', 'about:blank',
], { stdio: ['ignore', 'ignore', 'pipe', 'pipe', 'pipe'] });
chrome.stderr.on('data', () => {});
const toChrome = chrome.stdio[3];
const fromChrome = chrome.stdio[4];

let nextId = 1;
const pending = new Map();
const listeners = [];
let buf = Buffer.alloc(0);
fromChrome.on('data', (d) => {
  buf = Buffer.concat([buf, d]);
  let i;
  while ((i = buf.indexOf(0)) >= 0) {
    const msg = JSON.parse(buf.subarray(0, i).toString('utf8'));
    buf = buf.subarray(i + 1);
    if (msg.id && pending.has(msg.id)) {
      const p = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? p.reject(new Error(`${p.method}: ${JSON.stringify(msg.error)}`)) : p.resolve(msg.result);
    } else {
      for (const l of listeners) l(msg);
    }
  }
});
function send(method, params = {}, sessionId) {
  const id = nextId++;
  toChrome.write(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }) + '\0');
  return new Promise((res, rej) => pending.set(id, { resolve: res, reject: rej, method }));
}

const problems = [];
const logs = [];
listeners.push((m) => {
  if (m.method === 'Runtime.exceptionThrown') problems.push(`exception: ${m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text}`);
  if (m.method === 'Runtime.consoleAPICalled') {
    const text = m.params.args.map((a) => a.value ?? a.description).join(' ');
    logs.push(`${m.params.type}: ${text}`);
    if (m.params.type === 'error') problems.push(`console.error: ${text}`);
  }
  if (m.method === 'Log.entryAdded') {
    const e = m.params.entry;
    logs.push(`log ${e.level}: ${e.text}`);
    // Failed discovery probes (nobody there) are expected network noise.
    const probeNoise = e.source === 'network' && /\/v1\/probe\?/.test(e.url || '');
    if (e.level === 'error' && !probeNoise) problems.push(`log: ${e.text} ${e.url || ''}`);
  }
});

let step = 'start';
function ok(msg) { console.log(`  ok  ${msg}`); }
function assert(c, msg) { if (!c) throw new Error(`assertion failed: ${msg}`); ok(msg); }

async function main() {
  step = 'load extension';
  const { id } = await send('Extensions.loadUnpacked', { path: extDir });
  assert(/^[a-p]{32}$/.test(id), `Chrome loaded the unpacked extension (id ${id})`);

  step = 'open popup';
  const { targetId } = await send('Target.createTarget', { url: `chrome-extension://${id}/popup.html` });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const s = (method, params) => send(method, params, sessionId);
  await s('Runtime.enable');
  await s('Log.enable');
  await s('Page.enable');
  await s('Page.reload'); // capture console output from the start
  await sleep(1500);
  globalThis.snap = async (name) => {
    if (!shotsDir) return;
    for (const scheme of ['light', 'dark']) {
      await s('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await sleep(150);
      const shot = await s('Page.captureScreenshot', { format: 'png', clip: { x: 0, y: 0, width: 360, height: 590, scale: 1 } });
      writeFileSync(join(shotsDir, `${name}-${scheme}.png`), Buffer.from(shot.data, 'base64'));
    }
    await s('Emulation.setEmulatedMedia', { features: [] });
  };
  const evaluate = async (expr) => (await s('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result.value;
  const waitFor = async (expr, ms = 10000) => {
    for (let t = 0; t < ms; t += 100) {
      if (await evaluate(expr)) return true;
      await sleep(100);
    }
    throw new Error(`timed out waiting for ${expr}`);
  };

  assert((await evaluate('document.querySelector("main").innerText')).includes('Copy from your phone'), 'popup shows the welcome view');
  assert(await evaluate('typeof chrome.storage.local.get === "function"'), 'storage API available');
  await evaluate('document.fonts.ready');
  assert(await evaluate('document.fonts.check("16px Outfit") && [...document.fonts].some(f => f.family.replace(/"/g, "") === "Outfit" && f.status === "loaded")'),
    'bundled Outfit font loaded');
  const look = await evaluate(`(() => { const b = getComputedStyle(document.body); const p = getComputedStyle(document.querySelector('button.primary'));
    return { w: document.body.getBoundingClientRect().width, font: b.fontFamily, bg: b.backgroundColor, radius: p.borderRadius, pbg: p.backgroundColor }; })()`);
  assert(look.w === 360 && /^"?Outfit/.test(look.font) && look.bg === 'rgb(255, 248, 246)' && look.pbg === 'rgb(144, 75, 64)' &&
    parseFloat(look.radius) >= 22, `app look: 360 px, Outfit, app surface and primary colours, pill buttons (${JSON.stringify(look)})`);
  await s('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: 'dark' }] });
  assert(await evaluate('getComputedStyle(document.body).backgroundColor') === 'rgb(26, 17, 16)', 'follows dark mode (app dark surface)');
  await s('Emulation.setEmulatedMedia', { features: [] });
  const fontReqs = logs.filter((l) => /fonts\.(googleapis|gstatic)/.test(l));
  assert(fontReqs.length === 0, 'no remote font requests');
  await snap('1-welcome');

  step = 'pair';
  // Decoys: refused, refused, unroutable (times out), then the phone if any.
  const candidates = port !== null
    ? [`127.0.0.2:${target.split(':').pop()}`, '127.0.0.1:1', `192.0.2.1:${target.split(':').pop()}`, target]
    : ['127.0.0.1:9'];
  await evaluate(`window.vauletoTestDiscovery = ${JSON.stringify({ candidates, mdns: false, subnets: false })}`);
  await evaluate('document.querySelector("button.primary").click()');
  await waitFor('!!document.querySelector(".qr-card svg path")');
  ok('QR code rendered');
  await snap('2-pairing');
  const stored = await evaluate('chrome.storage.local.get("pairing").then(r => r.pairing && { state: r.pairing.state, kty: r.pairing.extPrivJwk.kty, crv: r.pairing.extPrivJwk.crv, name: r.pairing.name })');
  assert(stored && stored.state === 'pending' && stored.crv === 'X25519', `pairing stored (${JSON.stringify(stored)})`);

  const rect = await evaluate('(() => { const r = document.querySelector(".qr-card").getBoundingClientRect(); return {x:r.x,y:r.y,w:r.width,h:r.height}; })()');
  const shot = await s('Page.captureScreenshot', { format: 'png', clip: { x: rect.x - 20, y: rect.y - 20, width: rect.w + 40, height: rect.h + 40, scale: 2 } });
  const png = join(profile, 'qr.png');
  writeFileSync(png, Buffer.from(shot.data, 'base64'));
  const qrText = execFileSync('zbarimg', ['--raw', '-q', png]).toString('utf8').trim();
  assert(qrText.startsWith('vauleto-pair:1:'), 'QR from the real popup decodes with zbarimg');
  const pairingText = await evaluate('document.querySelector("main").innerText');
  assert(pairingText.includes('Looking for your phone') && !/type|address the phone shows/i.test(pairingText.split('Can’t find')[0]),
    'pairing view searches by itself and asks for no address');
  assert(await evaluate('!document.querySelector("details.help").open'), 'manual address is tucked away under "Can’t find your phone?"');

  globalThis.reloadPopup = async () => { await s('Page.reload'); await sleep(500); };
  if (port !== null) await drive(evaluate, waitFor, qrText);

  await sleep(300);
  if (problems.length) throw new Error(`console problems:\n${problems.join('\n')}`);
  ok('no console errors or exceptions');
  console.log('CHROME PASS');
}

async function drive(evaluate, waitFor, qrText) {
  step = 'discover from popup';
  await sleep(2500); // a few probe rounds while the phone does not know us yet
  assert((await evaluate('document.getElementById("status").innerText')) === 'Not paired yet' &&
    (await evaluate('document.querySelector("main").innerText')).includes('Looking for your phone'),
  'still looking while the phone has not scanned the code');
  console.log(`PAIR ${qrText}`);
  console.log('PAIRS_DONE');
  assert((await nextLine()) === 'GO', 'phone scanned the code');
  const t0 = Date.now();
  let sawAllow = false;
  for (let t = 0; t < 20000; t += 50) {
    if (await evaluate('!!document.querySelector("ul.docs li.doc")')) break;
    if ((await evaluate('document.getElementById("connect-text")?.textContent || ""')).includes('Allow')) sawAllow = true;
    await sleep(50);
  }
  await waitFor('!!document.querySelector("ul.docs li.doc")', 100);
  ok(`auto-pair: popup found the phone and connected ${Date.now() - t0} ms after the scan, nothing typed`);
  assert(!sawAllow, 'no "Allow" step on either side after the scan');
  assert(await evaluate('[...document.querySelectorAll("input[type=text]")].every(i => i.value === "")'),
    'address field never used');
  assert((await evaluate('document.getElementById("status").innerText')).startsWith('Connected to'), 'popup connected and listed documents');
  const titles = await evaluate('[...document.querySelectorAll(".doc-title")].map(e => e.textContent)');
  assert(titles.includes('Passport'), `documents shown: ${titles.join(', ')}`);
  await snap('3-docs');

  step = 'search and copy';
  await evaluate(`(() => { const s = document.querySelector('input[type=search]'); s.value = 'asha'; s.dispatchEvent(new Event('input')); })()`);
  assert((await evaluate('document.querySelectorAll("li.doc").length')) === 1, 'search filters by person');
  assert(await evaluate('document.querySelectorAll(".field").length === 4'), 'single match expands to its fields');
  await evaluate('document.querySelector(".field").click()');
  await waitFor('!document.getElementById("toast").hidden');
  const toastText = await evaluate('document.getElementById("toast").textContent');
  assert(/^Copied Number|^Could not write/.test(toastText), `field fetched; toast: "${toastText}"`);

  step = 'scans';
  const dl = join(profile, 'downloads');
  mkdirSync(dl, { recursive: true });
  await send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: dl, eventsEnabled: true });
  const waitForDownload = async (name, size) => {
    const file = join(dl, name);
    for (let t = 0; t < 15000; t += 100) {
      if (existsSync(file) && statSync(file).size === size) return readFileSync(file);
      await sleep(100);
    }
    throw new Error(`download ${name} did not arrive`);
  };
  const reportFile = (name, bytes) => console.log(`FILE ${name.replace(/\s/g, '_')} ${bytes.length} ${createHash('sha256').update(bytes).digest('hex')}`);
  const fileNames = await evaluate('[...document.querySelectorAll("li.file .file-name")].map(e => e.textContent)');
  assert(fileNames.join('|') === 'Passport 1.jpg|Passport scan.pdf', `scans listed under the document: ${fileNames.join(', ')}`);
  const clickFileAction = (name, label) => evaluate(`(() => { const row = [...document.querySelectorAll('li.file')]
    .find(r => r.querySelector('.file-name').textContent === ${JSON.stringify(name)});
    [...row.querySelectorAll('button')].find(b => b.textContent === ${JSON.stringify(label)}).click(); })()`);
  await evaluate('document.getElementById("toast").hidden = true');
  await clickFileAction('Passport scan.pdf', 'Download');
  const pdfBytes = await waitForDownload('Passport scan.pdf', 136);
  reportFile('Passport scan.pdf', pdfBytes);
  ok('PDF downloaded through a blob: link (no downloads permission)');
  assert(await evaluate('document.getElementById("toast").textContent') === 'Downloaded Passport scan.pdf', 'download toast');

  await send('Browser.grantPermissions', { permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite'],
    origin: await evaluate('location.origin') }).catch(() => {});
  await evaluate('document.getElementById("toast").hidden = true');
  await clickFileAction('Passport 1.jpg', 'Copy');
  await waitFor('!document.getElementById("toast").hidden', 15000);
  const copyToast = await evaluate('document.getElementById("toast").textContent');
  if (copyToast.startsWith('Copied')) {
    const png = await evaluate(`navigator.clipboard.read().then(async items => {
      const b = await items[0].getType('image/png'); const u = new Uint8Array(await b.arrayBuffer());
      const bmp = await createImageBitmap(b); return { size: u.length, sig: [...u.slice(1, 4)].map(c => String.fromCharCode(c)).join(''), w: bmp.width, h: bmp.height };
    }).catch(e => 'unreadable: ' + e.message)`);
    if (typeof png === 'object') assert(png.sig === 'PNG' && png.w === 64 && png.h === 40, `image copied as PNG 64x40 (JPEG converted), read back from clipboard`);
    else ok(`image copy reported success; reading it back failed (${png})`);
  } else {
    assert(copyToast.startsWith('Could not copy the image, downloaded'), `image copy fell back to download: "${copyToast}"`);
    await waitForDownload('Passport 1.jpg', 694);
  }

  step = 'push';
  await evaluate('document.getElementById("toast").hidden = true');
  console.log('WAITPUSH');
  assert((await nextLine()) === 'PUSHED', 'phone pushed a value');
  await sleep(300);
  await snap('4-expanded-toast');
  await waitFor('!document.getElementById("toast").hidden && document.getElementById("toast").textContent.includes("OTP")');
  ok(`push shown: "${await evaluate('document.getElementById("toast").textContent')}"`);
  console.log('WAITPUSHFILE');
  assert((await nextLine()) === 'PUSHED', 'phone pushed a scan');
  await waitFor('!document.getElementById("incoming").hidden && document.getElementById("incoming").textContent.includes("Pushed.jpg")');
  ok('pushed scan offered in the popup');
  await snap('5-pushed-scan');
  await evaluate(`[...document.querySelectorAll('#incoming button')].find(b => b.textContent === 'Download').click()`);
  reportFile('Pushed.jpg', await waitForDownload('Pushed.jpg', 694));
  ok('pushed scan downloaded');
  step = 'reconnect';
  await reloadPopup();
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  assert(await evaluate('window.vauletoTestDiscovery === undefined'), 'reopened popup reconnected by itself (real discovery, no test list)');
  const lf = await evaluate('window.vauletoLastFound');
  assert(lf && lf.lane === 'known' && lf.ms < 1000, `reconnect via the remembered address in ${lf && lf.ms} ms (lane ${lf && lf.lane}), no prompt`);
  const stored = await evaluate('chrome.storage.local.get("addresses").then(r => r.addresses)');
  assert(Array.isArray(stored) && stored[0] === target, `address remembered: ${JSON.stringify(stored)}`);

  step = 'ask before connecting';
  const extPub = await evaluate('chrome.storage.local.get("pairing").then(r => r.pairing.extPub)');
  console.log(`ASK ${extPub}`);
  await sleep(300);
  await reloadPopup();
  await waitFor('(document.getElementById("connect-text")?.textContent || "").includes("Allow")', 10000);
  ok('"Ask before connecting" on the phone brings the Allow step back');
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  ok('connected after Allow');

  step = 'phone locks';
  const ask = async (cmd) => { console.log(cmd); return nextLine(); };
  assert((await ask('LOCK')) === 'LOCKED 0', 'vault locked on the phone (no Use while locked)');
  await waitFor('document.getElementById("status").innerText === "Phone locked"', 10000);
  assert((await evaluate('document.querySelector("main").innerText')).includes('Unlock Vauleto on your phone'),
    'popup says the phone is locked (not a generic disconnect)');
  await snap('6-phone-locked');
  await sleep(1500);
  assert((await ask('UNLOCK')) === 'UNLOCKED', 'vault unlocked on the phone');
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  ok('popup reconnected by itself after the phone unlocked');

  step = 'use while locked';
  assert((await ask(`ENABLE ${extPub} 493817`)) === 'ENABLED', 'Use while locked on for this browser');
  assert((await ask('LOCK')) === 'LOCKED 1', 'vault locked, server keeps serving this browser');
  await waitFor('!!document.querySelector(".pin-input")', 15000);
  ok('popup shows the PIN pad when the phone is locked');
  await snap('7-pin-pad');
  const typePin = (pin) => evaluate(`(() => { for (const c of ${JSON.stringify(pin)}) [...document.querySelectorAll('.keypad .key')]
    .find(b => b.textContent === c).click(); })()`);
  await typePin('111112');
  assert(await evaluate('document.querySelector(".pin-input").value') === '111112', 'keypad types into the PIN field');
  await evaluate('document.querySelector(".pin-form button[type=submit]").click()');
  await waitFor('!!document.querySelector(".pin-form .error:not([hidden])")', 15000);
  const wrong = await evaluate('document.querySelector(".pin-form .error").textContent');
  assert(wrong === 'Wrong PIN. 4 tries left.', `wrong PIN shown: "${wrong}"`);
  assert(await evaluate('document.querySelector(".pin-form button[type=submit]").disabled'), 'Unlock waits out the delay');
  await snap('8-wrong-pin');
  await evaluate('document.querySelector(".pin-input").value = "493817"');
  await evaluate('document.querySelector("select.remember").value = "day"');
  await waitFor('!document.querySelector(".pin-form button[type=submit]").disabled', 10000);
  await evaluate('document.querySelector(".pin-form button[type=submit]").click()');
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  assert((await evaluate('document.getElementById("status").innerText')).includes('is locked'), 'connected while the phone is locked');
  const t = await evaluate('chrome.storage.local.get("ticket").then(r => r.ticket)');
  assert(t && typeof t.iv === 'string' && typeof t.data === 'string' && t.exp > Date.now(), 'remembered ticket stored encrypted, with expiry');
  const keyInfo = await evaluate(`new Promise(res => { const r = indexedDB.open('vauleto', 1); r.onsuccess = () => {
    const g = r.result.transaction('keys').objectStore('keys').get('ticket'); g.onsuccess = () => res({ extractable: g.result.extractable, alg: g.result.algorithm.name }); }; })`);
  assert(keyInfo.extractable === false && keyInfo.alg === 'AES-GCM', 'ticket key is a non-extractable AES-GCM key in IndexedDB');
  await reloadPopup();
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  ok('reopened popup used the remembered ticket: no PIN asked');

  const leaked = await evaluate('chrome.storage.local.get(null).then(r => JSON.stringify(r))');
  assert(!leaked.includes('P1234567') && !leaked.includes('424242') && !leaked.includes('493817') && leaked.length < 2000,
    'no values, file bytes or PIN in extension storage');
}

const timer = setTimeout(() => { console.log(`CHROME FAIL timeout at step ${step}`); cleanup(1); }, 150000);
function cleanup(code) {
  clearTimeout(timer);
  try { chrome.kill('SIGKILL'); } catch { /* ignore */ }
  try { rmSync(profile, { recursive: true, force: true }); } catch { /* ignore */ }
  rl.close();
  process.exit(code);
}
chrome.on('error', (e) => { console.log(`CHROME SKIP cannot start ${chromeBin}: ${e.message}`); cleanup(2); });
main().then(() => cleanup(0), (e) => {
  console.log(`CHROME FAIL at step ${step}: ${e.message}`);
  if (logs.length) console.log(logs.join('\n'));
  cleanup(1);
});
