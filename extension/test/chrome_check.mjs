// Loads the unpacked extension into headless Chrome over CDP
// (Extensions.loadUnpacked; branded Chrome ignores --load-extension), opens
// popup.html as a tab and checks for console errors, the look (incl. the
// themed scrollbars) and the pop-out window (opens once, is reused, the tab
// defers to it, "Open as window" switches the toolbar button). It then clicks
// "Pair with phone", screenshots the page and decodes the QR with zbarimg.
// Discovery probes are pointed at a test candidate list (window.vauletoTestDiscovery,
// with the mDNS and subnet lanes off) so pairing never scans the real network.
//
//   node extension/test/chrome_check.mjs            static checks only
//   node extension/test/chrome_check.mjs <port>     also drives the popup against
//       a running LinkServer on 127.0.0.1:<port>, with the same stdio line
//       protocol as e2e.mjs (PAIR / PAIRS_DONE->GO / WAITPUSH->PUSHED). Nothing
//       is typed: the popup finds the phone among decoy candidates by itself,
//       and after a reload reconnects through its remembered address. The PIN
//       is typed on the keyboard (no on-screen keypad), and at the end the
//       whole thing moves to the pop-out window: connect, copy, scans.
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
    const probeNoise = e.source === 'network' && /\/v2\/probe\?/.test(e.url || '');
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
  extId = id;
  const { targetId } = await send('Target.createTarget', { url: `chrome-extension://${id}/popup.html` });
  const { s, evaluate, waitFor } = await attach(targetId);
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

  step = 'scrollbars';
  const bars = await evaluate(`(() => { const rules = []; const walk = (list) => { for (const r of list) { rules.push(r); if (r.cssRules) walk(r.cssRules); } };
    for (const sh of document.styleSheets) walk(sh.cssRules);
    const thumb = rules.find(r => r.selectorText && r.selectorText.includes('::-webkit-scrollbar-thumb') && !r.selectorText.includes(':hover'));
    const track = rules.find(r => r.selectorText && r.selectorText.includes('::-webkit-scrollbar-track'));
    const ff = rules.find(r => r.style && r.style.getPropertyValue('scrollbar-color'));
    const ffBlock = ff && ff.parentRule && ff.parentRule.conditionText;
    return { radius: thumb && thumb.style.borderRadius, bg: thumb && thumb.style.backgroundColor, track: track && track.style.backgroundColor,
      ffColor: ff && ff.style.getPropertyValue('scrollbar-color'), ffWidth: ff && ff.style.getPropertyValue('scrollbar-width'), ffBlock,
      mainColor: getComputedStyle(document.querySelector('main')).scrollbarColor }; })()`);
  assert(bars.radius === '999px' && /var\(--outline\)/.test(bars.bg) && bars.track === 'transparent',
    `Chrome scrollbar: rounded thumb in the outline colour on a transparent track (${JSON.stringify(bars)})`);
  assert(/var\(--outline\) transparent/.test(bars.ffColor) && bars.ffWidth === 'thin' && /not selector\(::-webkit-scrollbar\)/.test(bars.ffBlock) &&
    bars.mainColor === 'auto', 'Firefox scrollbar: thin, outline colour, only where ::-webkit-scrollbar is unknown (Chrome keeps the rounded one)');

  step = 'clipboard clear from the background';
  // The popup asks the background (clipboard_clear.js) to clear in 30 s; it
  // writes through an offscreen document, so no page needs to stay open.
  await send('Browser.grantPermissions', { permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite'],
    origin: `chrome-extension://${id}` }).catch(() => {});
  await evaluate('navigator.clipboard.writeText("vauleto-clear-test")');
  assert(await evaluate('navigator.clipboard.readText()') === 'vauleto-clear-test', 'test value on the clipboard');
  const armed = await evaluate('chrome.runtime.sendMessage({ type: "vauleto-clipboard-arm", delayMs: 1000 })');
  assert(armed?.armed === true, 'background scheduled the clear (alarm)');
  await waitFor('navigator.clipboard.readText().then(t => t === "")', 8000);
  assert(await evaluate('chrome.offscreen.hasDocument()') === false, 'clipboard cleared by the background; offscreen document closed again');

  step = 'pop-out window';
  assert(await evaluate('!document.getElementById("popout-button").hidden && document.getElementById("popout-button").getAttribute("aria-label") === "Open in window"'),
    '"Open in window" button in the popup header');
  const win = await popOut(evaluate);
  assert(await win.evaluate('document.documentElement.classList.contains("window") && document.body.getBoundingClientRect().width > 380 && document.getElementById("popout-button").hidden'),
    `window page fills its window (${await win.evaluate('innerWidth + "x" + innerHeight')}), no pop-out button there`);
  assert((await win.evaluate('document.querySelector("main").innerText')).includes('Copy from your phone'), 'window shows the same UI');
  assert(await evaluate('!!document.getElementById("in-window")'), 'the page that popped out lets go and points to the window');
  await evaluate('[...document.querySelectorAll("#in-window button")].find(b => b.textContent.includes("Show the window")).click()');
  await sleep(500);
  assert(await popupWindowCount(evaluate) === 1 && (await evaluate('chrome.storage.session.get("windowId").then(r => r.windowId)')) === win.windowId,
    'opening again focuses the same window (one window only)');
  await reloadIn(s);
  await waitFor('!!document.getElementById("in-window")');
  ok('popup opened while the window is open defers to it');
  await win.snap('w1-welcome');

  step = 'open as window setting';
  await evaluate('document.getElementById("menu-button").click()');
  const toggle = '[...document.querySelectorAll("#menu [role=menuitemcheckbox]")].find(b => b.textContent.includes("Open as window"))';
  assert(await evaluate(`${toggle}.getAttribute("aria-checked") === "false"`), '"Open as window" in the menu, off by default');
  await evaluate(`${toggle}.click()`);
  await waitFor('chrome.storage.local.get("openAsWindow").then(r => r.openAsWindow === true)');
  await waitFor('chrome.action.getPopup({}).then(p => p === "")');
  ok('"Open as window" on: toolbar button has no popup (background.js opens the window)');
  await evaluate(`${toggle}.click()`);
  await waitFor('chrome.action.getPopup({}).then(p => p.endsWith("/popup.html"))');
  ok('"Open as window" off: toolbar button opens the popup again');

  await closeWindow(evaluate, win);
  await reloadIn(s);
  await waitFor('document.querySelector("main").innerText.includes("Copy from your phone")');
  ok('window closed: the popup works on its own again');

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
  const stored = await evaluate('chrome.storage.local.get("pairing").then(r => r.pairing && { state: r.pairing.state, v: r.pairing.v, jwk: "extPrivJwk" in r.pairing, priv: "extPriv" in r.pairing, name: r.pairing.name })');
  assert(stored && stored.state === 'pending' && stored.v === 2 && !stored.jwk && !stored.priv,
    `pairing stored without the private key in storage.local (${JSON.stringify(stored)})`);
  const pk = await evaluate(`new Promise(res => { const r = indexedDB.open('vauleto', 1); r.onsuccess = () => {
    const g = r.result.transaction('keys').objectStore('keys').get('pairingKey'); g.onsuccess = () => res(g.result && { extractable: g.result.extractable, alg: g.result.algorithm.name, type: g.result.type }); }; })`);
  assert(pk && pk.extractable === false && pk.alg === 'X25519' && pk.type === 'private', `pairing key is a non-extractable X25519 CryptoKey in IndexedDB (${JSON.stringify(pk)})`);
  assert(await evaluate('getComputedStyle(document.querySelector(".qr-card svg")).filter.includes("blur")'), 'QR is blurred until clicked');
  await evaluate('document.querySelector(".qr-reveal").click()');
  await waitFor('getComputedStyle(document.querySelector(".qr-card svg")).filter === "none"');
  await sleep(250);

  const rect = await evaluate('(() => { const r = document.querySelector(".qr-card").getBoundingClientRect(); return {x:r.x,y:r.y,w:r.width,h:r.height}; })()');
  const shot = await s('Page.captureScreenshot', { format: 'png', clip: { x: rect.x - 20, y: rect.y - 20, width: rect.w + 40, height: rect.h + 40, scale: 2 } });
  const png = join(profile, 'qr.png');
  writeFileSync(png, Buffer.from(shot.data, 'base64'));
  const qrText = execFileSync('zbarimg', ['--raw', '-q', png]).toString('utf8').trim();
  assert(qrText.startsWith('vauleto-pair:2:'), 'QR from the real popup (after a click shows it) decodes with zbarimg');
  const pairingText = await evaluate('document.querySelector("main").innerText');
  assert(pairingText.includes('Looking for your phone') && !/type|address the phone shows/i.test(pairingText.split('Can’t find')[0]),
    'pairing view searches by itself and asks for no address');
  assert(await evaluate('!document.querySelector("details.help").open'), 'manual address is tucked away under "Can’t find your phone?"');

  globalThis.reloadPopup = () => reloadIn(s);
  if (port !== null) await drive(evaluate, waitFor, qrText, s);

  await sleep(300);
  if (problems.length) throw new Error(`console problems:\n${problems.join('\n')}`);
  ok('no console errors or exceptions');
  console.log('CHROME PASS');
}

async function drive(evaluate, waitFor, qrText, s) {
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
  const header = await evaluate('document.getElementById("status").innerText');
  assert(header === 'Connected to Pixel 8', `header names the phone: "${header}"`);
  assert((await evaluate('chrome.storage.local.get("pairing").then(r => r.pairing.phoneName)')) === 'Pixel 8',
    'phone name kept with the pairing');
  const titles = await evaluate('[...document.querySelectorAll(".doc-title")].map(e => e.textContent)');
  assert(titles.includes('Passport'), `documents shown: ${titles.join(', ')}`);
  await snap('3-docs');

  step = 'search and copy';
  await evaluate(`(() => { const s = document.querySelector('input[type=search]'); s.value = 'asha'; s.dispatchEvent(new Event('input')); })()`);
  assert((await evaluate('document.querySelectorAll("li.doc").length')) === 1, 'search filters by person');
  assert(await evaluate('document.querySelectorAll(".field").length === 4'), 'single match expands to its fields');
  await checkIconButtons(evaluate, 'popup', 160);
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
    row.querySelector(${JSON.stringify(`button[aria-label="${label} ${name}"]`)}).click(); })()`);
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
  await evaluate(`document.querySelector('#incoming button[data-action=download]').click()`);
  reportFile('Pushed.jpg', await waitForDownload('Pushed.jpg', 694));
  ok('pushed scan downloaded');
  step = 'reconnect';
  assert(await evaluate('chrome.storage.local.get("pairing").then(r => typeof r.pairing.phoneKey === "string" && r.pairing.state === "paired")'),
    "the phone's static key is pinned with the pairing");
  await reloadPopup();
  await waitFor('(document.getElementById("connect-text")?.textContent || "").includes("Allow")', 10000);
  ok('"Ask before connecting" is on by default after the first connection');
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  console.log(`NOASK ${await evaluate('chrome.storage.local.get("pairing").then(r => r.pairing.extPub)')}`);
  await sleep(300);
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
  await waitFor('document.getElementById("status").innerText === "Pixel 8 is locked"', 10000);
  assert((await evaluate('document.querySelector("main").innerText')).includes('Unlock Vauleto on Pixel 8'),
    'popup says the phone is locked (not a generic disconnect)');
  await snap('6-phone-locked');
  await sleep(1500);
  assert((await ask('UNLOCK')) === 'UNLOCKED', 'vault unlocked on the phone');
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  ok('popup reconnected by itself after the phone unlocked');

  step = 'use while locked';
  assert((await ask(`ENABLE ${extPub} Kiwi-4938`)) === 'ENABLED', 'Use while locked on for this browser');
  assert((await ask('LOCK')) === 'LOCKED 1', 'vault locked, server keeps serving this browser');
  await waitFor('!!document.querySelector(".pin-input")', 15000);
  ok('popup asks for the PIN when the phone is locked');
  const pinPrompt = await evaluate('document.getElementById("pin-prompt").textContent');
  assert(pinPrompt.startsWith('Enter the PIN for Pixel 8') && (await evaluate('document.querySelector("main h1").textContent')) === 'Pixel 8 is locked',
    `PIN prompt names the phone: "${pinPrompt}"`);
  await snap('7-pin');
  const pinInfo = await evaluate(`(() => { const i = document.querySelector('.pin-input'); return { type: i.type, focused: document.activeElement === i,
    ac: i.getAttribute('autocomplete'), im: i.getAttribute('inputmode'), sc: i.getAttribute('spellcheck'),
    keys: document.querySelectorAll('.keypad, .key').length, remember: !!document.querySelector('select.remember') }; })()`);
  assert(pinInfo.type === 'password' && pinInfo.focused && pinInfo.ac === 'off' && pinInfo.im === 'text' && pinInfo.sc === 'false' &&
    pinInfo.keys === 0 && pinInfo.remember, `PIN is a focused password field, no on-screen keypad, remember choice kept (${JSON.stringify(pinInfo)})`);
  await s('Input.insertText', { text: '111112' });
  assert(await evaluate('document.querySelector(".pin-input").value') === '111112', 'typing on the keyboard fills the PIN field');
  await evaluate('document.querySelector(".pin-field .reveal").click()');
  assert(await evaluate('document.querySelector(".pin-input").type === "text" && document.querySelector(".reveal").getAttribute("aria-pressed") === "true" && document.activeElement === document.querySelector(".pin-input")'),
    'show toggle reveals the PIN and keeps the focus');
  await evaluate('document.querySelector(".pin-field .reveal").click()');
  assert(await evaluate('document.querySelector(".pin-input").type === "password"'), 'and hides it again');
  await pressEnter(s);
  await waitFor('!!document.querySelector(".pin-form .error:not([hidden])")', 15000);
  ok('Enter submits the PIN');
  const wrong = await evaluate('document.querySelector(".pin-form .error").textContent');
  assert(wrong === 'Wrong PIN. 4 tries left.', `wrong PIN shown: "${wrong}"`);
  assert(await evaluate('document.querySelector(".pin-form button[type=submit]").disabled'), 'Unlock waits out the delay');
  await snap('8-wrong-pin');
  assert(await evaluate('document.activeElement === document.querySelector(".pin-input") && document.querySelector(".pin-input").value === ""'),
    'after a wrong PIN the field is empty and focused again');
  await s('Input.insertText', { text: 'Kiwi-4938' });
  await evaluate('document.querySelector("select.remember").value = "day"');
  await waitFor('!document.querySelector(".pin-form button[type=submit]").disabled', 10000);
  await evaluate('document.querySelector(".pin-input").focus()');
  await pressEnter(s);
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

  step = 'pop-out window, connected';
  await evaluate('document.getElementById("toast").hidden = true');
  const win = await popOut(evaluate);
  assert(await evaluate('!!document.getElementById("in-window") && !document.querySelector("ul.docs")'),
    'popup hands the connection over: it shows "open in its own window", no documents');
  await win.waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  assert((await win.evaluate('document.getElementById("status").innerText')).includes('is locked'),
    'window connected by itself (remembered ticket, phone still locked)');
  await win.evaluate(`(() => { const s = document.querySelector('input[type=search]'); s.value = 'asha'; s.dispatchEvent(new Event('input')); })()`);
  await win.evaluate('document.querySelector(".field").click()');
  await win.waitFor('!document.getElementById("toast").hidden');
  const wToast = await win.evaluate('document.getElementById("toast").textContent');
  assert(wToast.startsWith('Copied Number'), `copy from the window: "${wToast}"`);
  const clip = await win.evaluate('navigator.clipboard.readText().catch(e => "unreadable: " + e.message)');
  assert(clip === 'P1234567', 'the window put the value on the clipboard');
  await win.evaluate('navigator.clipboard.writeText("")');
  const wl = await win.evaluate('[...document.querySelectorAll(".field .label")].map(e => getComputedStyle(e).whiteSpace)');
  assert(wl.every((w) => w === 'normal'), 'field labels wrap in the window (nothing cut short)');
  await checkIconButtons(win.evaluate, 'window', 140);

  const dl2 = join(profile, 'downloads-window');
  mkdirSync(dl2, { recursive: true });
  await send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: dl2, eventsEnabled: true });
  await win.evaluate(`[...document.querySelectorAll('li.file')].find(r => r.textContent.includes('Passport scan.pdf'))
    .querySelector('button[data-action=download]').click()`);
  const f2 = join(dl2, 'Passport scan.pdf');
  for (let t = 0; t < 15000 && !(existsSync(f2) && statSync(f2).size === 136); t += 100) await sleep(100);
  assert(existsSync(f2) && statSync(f2).size === 136, 'scan downloaded from the window (blob: link)');

  await win.evaluate(`[...document.querySelectorAll('li.file')].find(r => r.textContent.includes('Passport 1.jpg'))
    .querySelector('button[data-action=preview]').click()`);
  await win.waitFor('[...document.querySelectorAll("li.file .file-thumb img")].some(i => i.complete && i.naturalWidth === 64)', 15000);
  ok('photo preview shown as a thumbnail in the window');
  await evaluate(`chrome.windows.update(${win.windowId}, { width: 900, height: 720 })`);
  await win.waitFor('innerWidth >= 800');
  const grid = await win.evaluate(`({ files: getComputedStyle(document.querySelector('ul.files')).display, fields: getComputedStyle(document.querySelector('ul.fields')).display,
    main: document.querySelector('ul.docs').getBoundingClientRect().width })`);
  assert(grid.files === 'grid' && grid.fields === 'grid' && grid.main > 700, `wide window: scans as tiles, fields in columns, wide list (${JSON.stringify(grid)})`);
  await win.snap('w2-docs-wide', 900, 720);

  await evaluate('[...document.querySelectorAll("#in-window button")].find(b => b.textContent.includes("Show the window")).click()');
  await sleep(500);
  assert(await popupWindowCount(evaluate) === 1, 'still one window after asking again');
  await reloadPopup();
  await waitFor('!!document.getElementById("in-window")');
  assert(await win.evaluate('!!document.querySelector("ul.docs li.doc")') && await evaluate('!document.querySelector("ul.docs")'),
    'reopened popup defers; the window keeps the only connection');
  await closeWindow(evaluate, win);
  await reloadPopup();
  await waitFor('!!document.querySelector("ul.docs li.doc")', 20000);
  ok('window closed: the popup connects on its own again');

  const leaked = await evaluate('chrome.storage.local.get(null).then(r => JSON.stringify(r))');
  assert(!leaked.includes('P1234567') && !leaked.includes('424242') && !leaked.includes('Kiwi-4938') && leaked.length < 2000,
    'no values, file bytes or PIN in extension storage');
}

/**
 * Copy / preview / download are round icon-only buttons named by aria-label
 * and tooltip; scan names keep the rest of the row on one line (at least
 * [minName] px wide, ellipsis if longer).
 */
async function checkIconButtons(evaluate, where, minName) {
  const ui = await evaluate(`(() => {
    const box = (e) => e.getBoundingClientRect();
    const buttons = [...document.querySelectorAll('li.doc .act')];
    return {
      buttons: buttons.map(b => ({ label: b.getAttribute('aria-label'), title: b.title, text: b.textContent.trim(), w: box(b).width, h: box(b).height })),
      fieldChips: [...document.querySelectorAll('li.doc .field')].map(f => ({ label: f.getAttribute('aria-label'), text: f.querySelector('.copy').textContent.trim() })),
      names: [...document.querySelectorAll('li.file .file-name, li.file .file-meta')].map(e => ({ text: e.textContent, w: box(e).width, h: box(e).height,
        lh: parseFloat(getComputedStyle(e).lineHeight), ws: getComputedStyle(e).whiteSpace, to: getComputedStyle(e).textOverflow })),
    }; })()`);
  assert(ui.buttons.length >= 3 && ui.buttons.every((b) => b.text === '' && b.label && b.title === b.label && b.w >= 36 && b.w <= 40 && b.w === b.h),
    `${where}: icon-only round buttons with tooltip and aria-label (${ui.buttons.map((b) => `${b.label} ${b.w}px`).join(', ')})`);
  const labels = ui.buttons.map((b) => b.label);
  assert(labels.includes('Copy Passport 1.jpg') && labels.includes('Download Passport 1.jpg') && labels.includes('Download Passport scan.pdf'),
    `${where}: scan buttons name their action and file`);
  assert(ui.fieldChips.every((f) => f.text === '' && /^Copy /.test(f.label)), `${where}: field rows show a copy icon only ("${ui.fieldChips[0]?.label}")`);
  assert(ui.names.every((n) => n.w >= minName && n.h < n.lh * 1.5 && n.ws === 'nowrap' && n.to === 'ellipsis'),
    `${where}: scan name and size on one line each, ${Math.round(Math.min(...ui.names.map((n) => n.w)))} px wide or more`);
}

let extId = null;

/** Attaches to a target: CDP session helpers bound to it. */
async function attach(targetId) {
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const s = (method, params) => send(method, params, sessionId);
  await s('Runtime.enable');
  await s('Log.enable');
  await s('Page.enable');
  // Headless pages have no OS focus; the clipboard only takes writes from a focused page.
  await s('Emulation.setFocusEmulationEnabled', { enabled: true });
  const evaluate = async (expr) => (await s('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result.value;
  const waitFor = async (expr, ms = 10000) => {
    for (let t = 0; t < ms; t += 100) {
      if (await evaluate(expr)) return true;
      await sleep(100);
    }
    throw new Error(`timed out waiting for ${expr}`);
  };
  return { s, evaluate, waitFor, targetId };
}

async function reloadIn(s) { await s('Page.reload'); await sleep(500); }

async function pressEnter(s) {
  const key = { key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, nativeVirtualKeyCode: 13 };
  await s('Input.dispatchKeyEvent', { type: 'keyDown', ...key, text: '\r' });
  await s('Input.dispatchKeyEvent', { type: 'keyUp', ...key });
}

const popupWindowCount = (evaluate) => evaluate('chrome.windows.getAll({ windowTypes: ["popup"] }).then(w => w.length)');

/** Clicks "Open in window" and attaches to the window's page. */
async function popOut(evaluate) {
  const before = new Set((await send('Target.getTargets')).targetInfos.map((t) => t.targetId));
  await evaluate('document.getElementById("popout-button").click()');
  let info = null;
  for (let t = 0; t < 10000 && !info; t += 100) {
    info = (await send('Target.getTargets')).targetInfos
      .find((t) => !before.has(t.targetId) && t.type === 'page' && t.url === `chrome-extension://${extId}/popup.html?window`);
    if (!info) await sleep(100);
  }
  if (!info) throw new Error('no window page opened');
  const w = await attach(info.targetId);
  await w.waitFor('document.readyState === "complete" && !!document.querySelector("main").childElementCount');
  const windowId = await w.evaluate('chrome.windows.getCurrent().then(w => w.type === "popup" ? w.id : -1)');
  assert(windowId > 0 && await popupWindowCount(evaluate) === 1, `"Open in window" opened one popup-type window (id ${windowId})`);
  assert((await evaluate('chrome.storage.session.get("windowId").then(r => r.windowId)')) === windowId, 'its id is kept (memory only) for reuse');
  w.windowId = windowId;
  w.snap = async (name, width = 420, height = 640) => {
    if (!shotsDir) return;
    for (const scheme of ['light', 'dark']) {
      await w.s('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await sleep(150);
      const shot = await w.s('Page.captureScreenshot', { format: 'png', clip: { x: 0, y: 0, width, height, scale: 1 } });
      writeFileSync(join(shotsDir, `${name}-${scheme}.png`), Buffer.from(shot.data, 'base64'));
    }
    await w.s('Emulation.setEmulatedMedia', { features: [] });
  };
  return w;
}

async function closeWindow(evaluate, win) {
  await evaluate(`chrome.windows.remove(${win.windowId})`);
  for (let t = 0; t < 5000; t += 100) {
    if (await evaluate('chrome.storage.session.get("windowId").then(r => r.windowId === undefined)')) break;
    await sleep(100);
  }
  assert(await popupWindowCount(evaluate) === 0 && await evaluate('chrome.storage.session.get("windowId").then(r => r.windowId === undefined)'),
    'window closed and forgotten');
}

const timer = setTimeout(() => { console.log(`CHROME FAIL timeout at step ${step}`); cleanup(1); }, 200000);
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
