// Vauleto Link popup. State lives in this page only; the connection ends when
// the popup closes. Only pairing data and the last address are stored.
import {
  LinkError, addressToUrl, connect, createPairing, guessBrowserName, pairingQrText,
} from './src/protocol.js';
import { encodeQr, qrPath } from './src/qr.js';

const ext = globalThis.browser ?? globalThis.chrome;
const storage = ext?.storage?.local;
const CLEAR_AFTER_MS = 30000;

const view = document.getElementById('view');
const statusEl = document.getElementById('status');
const toastEl = document.getElementById('toast');
const menuButton = document.getElementById('menu-button');
const menuEl = document.getElementById('menu');

let pairing = null; // {v, extPrivJwk, extPub, secret, name, created, state}
let lastAddress = '';
let session = null;
let docs = [];
let query = '';
const expanded = new Set();
let keepAlive = null;
let closingOnPurpose = false;

// ------------------------------------------------------------ helpers ----

/** Tiny DOM builder; text only goes in via textContent. */
function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className = v;
    else el.setAttribute(k, v === true ? '' : String(v));
  }
  for (const c of children.flat()) {
    if (c === null || c === undefined || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return el;
}

function show(...nodes) {
  view.replaceChildren(...nodes);
}

function setStatus(text, on = false) {
  statusEl.textContent = text;
  statusEl.classList.toggle('on', on);
}

let toastTimer = null;
function toast(text) {
  toastEl.textContent = text;
  toastEl.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (toastEl.hidden = true), 2200);
}

async function load() {
  if (!storage) return {};
  return storage.get(['pairing', 'lastAddress']);
}

async function save(patch) {
  if (storage) await storage.set(patch);
}

// ---------------------------------------------------------- clipboard ----
// Best effort: values are cleared after 30 s only while this popup is still
// open and has kept focus (so nothing else can have been copied since). The
// popup closes when you click into a page to paste, which ends the timer; we
// cannot read the clipboard without the extra clipboardRead permission.

let clearTimer = null;
let focusLostSinceCopy = false;
window.addEventListener('blur', () => (focusLostSinceCopy = true));
document.addEventListener('copy', () => (focusLostSinceCopy = true));

async function writeClipboard(text) {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const ta = h('textarea', { style: 'position:fixed;opacity:0;top:0;left:0' });
    ta.value = text;
    document.body.append(ta);
    ta.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch { ok = false; }
    ta.remove();
    return ok;
  }
}

function armClipboardClear() {
  focusLostSinceCopy = false;
  clearTimeout(clearTimer);
  clearTimer = setTimeout(async () => {
    if (!focusLostSinceCopy && document.hasFocus()) await writeClipboard('');
  }, CLEAR_AFTER_MS);
}

async function copySecret(value) {
  const ok = await writeClipboard(value);
  if (ok) armClipboardClear();
  return ok;
}

// -------------------------------------------------------------- scans ----
// File bytes live only in memory (and in short-lived blob: URLs).

const blobUrls = new Set();

function formatSize(n) {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${Math.round(n / 1024)} KB`;
  return `${(n / (1024 * 1024)).toFixed(n < 10 * 1024 * 1024 ? 1 : 0)} MB`;
}

function downloadFile(file) {
  const url = URL.createObjectURL(new Blob([file.bytes], { type: file.mime }));
  blobUrls.add(url);
  const a = h('a', { href: url, download: file.name, style: 'display:none' });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => { URL.revokeObjectURL(url); blobUrls.delete(url); }, 60000);
}

/** Copies an image as PNG (the one image type every browser's clipboard takes). */
async function copyImage(file) {
  if (typeof ClipboardItem === 'undefined' || !navigator.clipboard?.write) throw new Error('no image clipboard');
  let png = new Blob([file.bytes], { type: file.mime });
  if (file.mime !== 'image/png') {
    const bmp = await createImageBitmap(png);
    const canvas = new OffscreenCanvas(bmp.width, bmp.height);
    canvas.getContext('2d').drawImage(bmp, 0, 0);
    bmp.close();
    png = await canvas.convertToBlob({ type: 'image/png' });
  }
  await navigator.clipboard.write([new ClipboardItem({ 'image/png': png })]);
  armClipboardClear();
}

/** Runs [action] ('copy' | 'download') on a fetched or pushed file, with toast. */
async function fileAction(file, action) {
  if (action === 'copy' && file.kind === 'image') {
    try {
      await copyImage(file);
      toast(`Copied ${file.name} · clears in 30 s`);
      return;
    } catch {
      downloadFile(file);
      toast(`Could not copy the image, downloaded ${file.name}`);
      return;
    }
  }
  downloadFile(file);
  toast(`Downloaded ${file.name}`);
}

const FILE_ERRORS = {
  too_large: (e) => `Too large to send (limit ${formatSize(e.max || 0)})`,
  rate_limited: () => 'Too many downloads, wait a moment',
  busy: () => 'Another download is still running',
  not_found: () => 'That scan changed on the phone, refresh',
  locked: () => 'Vauleto is locked on the phone',
  unsupported: () => 'Update Vauleto on the phone to get scans',
};

async function fetchAndAct(doc, f, action, row) {
  if (!session || row.dataset.busy) return;
  row.dataset.busy = '1';
  const meta = row.querySelector('.file-meta');
  const before = meta.textContent;
  try {
    const file = await session.getFile(doc.id, f.id, ({ received, size }) => {
      meta.textContent = `Receiving ${size ? Math.floor((received / size) * 100) : 100}%`;
    });
    await fileAction(file, action);
  } catch (e) {
    toast((FILE_ERRORS[e.code] || (() => 'Could not get the scan'))(e));
  } finally {
    meta.textContent = before;
    delete row.dataset.busy;
  }
}

const ICONS = {
  image: 'M4 5h16v14H4z M4 15l4-4 4 4 3-3 5 5 M15 9.5a1.5 1.5 0 1 0 0-.01',
  pdf: 'M6 3h8l4 4v14H6z M14 3v4h4 M9 13h6 M9 17h6',
};
function fileIcon(kind) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('class', 'file-icon');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', ICONS[kind] || ICONS.pdf);
  svg.append(path);
  return svg;
}

function closeIcon() {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('class', 'close-icon');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', 'M6 6l12 12M18 6L6 18');
  svg.append(path);
  return svg;
}

function fileMeta(f) {
  const kind = f.kind === 'pdf' ? (f.pages > 1 ? `PDF · ${f.pages} pages` : 'PDF') : 'Photo';
  return `${kind} · ${formatSize(f.size || 0)}`;
}

function fileRow(doc, f) {
  const row = h('li', { class: 'file' });
  const actions = f.kind === 'image'
    ? [['Copy', 'copy'], ['Download', 'download']]
    : [['Download', 'download']];
  row.append(
    fileIcon(f.kind),
    h('span', { class: 'file-text' }, h('span', { class: 'file-name', title: f.name }, f.name),
      h('span', { class: 'file-meta' }, fileMeta(f))),
    ...actions.map(([label, action]) => h('button', {
      class: 'file-action', type: 'button', title: `${label} ${f.name}`,
      onclick: () => fetchAndAct(doc, f, action, row),
    }, label)));
  return row;
}

// Scans pushed from the phone: held in memory until dismissed or the popup closes.
const incomingEl = document.getElementById('incoming');
let pushed = null;

function renderIncoming(progress) {
  if (progress) {
    incomingEl.hidden = false;
    incomingEl.replaceChildren(h('span', { class: 'file-text' },
      h('span', { class: 'file-name' }, `Receiving ${progress.name}`),
      h('span', { class: 'file-meta' }, `${progress.size ? Math.floor((progress.received / progress.size) * 100) : 100}%`)));
    return;
  }
  if (!pushed) {
    incomingEl.hidden = true;
    incomingEl.replaceChildren();
    return;
  }
  const f = pushed;
  incomingEl.hidden = false;
  incomingEl.replaceChildren(
    fileIcon(f.kind),
    h('span', { class: 'file-text' }, h('span', { class: 'file-name', title: f.name }, f.name),
      h('span', { class: 'file-meta' }, `From phone · ${formatSize(f.bytes.length)}`)),
    ...(f.kind === 'image' ? [h('button', { class: 'file-action', type: 'button', onclick: () => fileAction(f, 'copy') }, 'Copy')] : []),
    h('button', { class: 'file-action', type: 'button', onclick: () => fileAction(f, 'download') }, 'Download'),
    h('button', { class: 'icon-button', type: 'button', 'aria-label': 'Dismiss', onclick: () => { pushed = null; renderIncoming(); } },
      closeIcon()));
}

function onPushFile(file) {
  pushed = file;
  renderIncoming();
  toast(`Phone sent ${file.name}`);
}

// --------------------------------------------------------------- menu ----

function setMenu(items) {
  menuEl.replaceChildren(...items.map(([label, fn, cls]) =>
    h('button', { type: 'button', role: 'menuitem', class: cls, onclick: (e) => { e.stopPropagation(); fn(e); } }, label)));
  menuButton.hidden = items.length === 0;
}

function closeMenu() {
  menuEl.hidden = true;
  menuButton.setAttribute('aria-expanded', 'false');
}

menuButton.addEventListener('click', (e) => {
  e.stopPropagation();
  const open = menuEl.hidden;
  menuEl.hidden = !open;
  menuButton.setAttribute('aria-expanded', String(open));
});
document.addEventListener('click', closeMenu);
document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeMenu(); });

function standardMenu() {
  const items = [];
  if (session) items.push(['Disconnect', () => { closeMenu(); disconnect(); showAddress(); }]);
  else if (pairing?.state === 'paired') items.push(['Change phone address', () => { closeMenu(); showAddress(); }]);
  let armed = false;
  items.push(['Unpair this browser', (e) => {
    if (!armed) {
      armed = true;
      e.target.textContent = 'Click again to unpair';
      return;
    }
    closeMenu();
    unpair();
  }, 'danger']);
  setMenu(items);
}

async function unpair() {
  disconnect();
  pairing = null;
  lastAddress = '';
  if (storage) await storage.remove(['pairing', 'lastAddress']);
  showWelcome();
}

// -------------------------------------------------------------- views ----

function showWelcome() {
  setStatus('');
  setMenu([]);
  const btn = h('button', { class: 'primary wide', type: 'button', onclick: startPairing }, 'Pair with phone');
  show(h('div', { class: 'stack' },
    h('h1', {}, 'Copy from your phone'),
    h('p', { class: 'muted' },
      'Pair this browser with the Vauleto app once. Then copy document fields from your phone over your own Wi-Fi, ' +
      'end-to-end encrypted. Nothing goes through the internet.'),
    btn));
  btn.focus();
}

async function startPairing(e) {
  e.target.disabled = true;
  try {
    pairing = { ...(await createPairing(guessBrowserName())), state: 'pending' };
    await save({ pairing });
    showPairing();
  } catch (err) {
    e.target.disabled = false;
    show(h('p', { class: 'error' }, `This browser cannot create the keys Vauleto needs (X25519). Update the browser. (${err.message})`));
  }
}

function qrSvg(text) {
  const qr = encodeQr(text);
  const n = qr.size + 8;
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', `0 0 ${n} ${n}`);
  svg.setAttribute('role', 'img');
  svg.setAttribute('aria-label', 'Pairing QR code');
  const bg = document.createElementNS(ns, 'rect');
  bg.setAttribute('width', n);
  bg.setAttribute('height', n);
  bg.setAttribute('fill', '#fff');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', qrPath(qr, 4));
  path.setAttribute('fill', '#000');
  svg.append(bg, path);
  return svg;
}

function addressForm(buttonLabel, error) {
  const input = h('input', {
    type: 'text', placeholder: '192.168.1.23:47123', value: lastAddress, 'aria-label': 'Phone address',
    autocomplete: 'off', spellcheck: 'false', inputmode: 'url',
  });
  const err = h('p', { class: 'error', hidden: !error }, error || '');
  const go = () => {
    try {
      addressToUrl(input.value);
    } catch (e) {
      err.textContent = e.message;
      err.hidden = false;
      input.focus();
      return;
    }
    startConnect(input.value);
  };
  input.addEventListener('keydown', (e) => { if (e.key === 'Enter') go(); });
  const form = h('div', {},
    h('div', { class: 'row' }, input, h('button', { class: 'primary', type: 'button', onclick: go }, buttonLabel)),
    err);
  return { form, input };
}

function showPairing() {
  setStatus('Not paired yet');
  standardMenu();
  const { form, input } = addressForm('Connect');
  show(h('div', {},
    h('div', { class: 'qr-card' }, qrSvg(pairingQrText(pairing))),
    h('ol', { class: 'steps' },
      h('li', {}, 'On your phone, open Vauleto › Settings › Browser link.'),
      h('li', {}, 'Tap “Pair a browser” and scan this code.'),
      h('li', {}, 'Type the address the phone shows below.')),
    form,
    h('p', { class: 'muted small' }, 'Keep this code private: it lets a phone pair with this browser.')));
  input.focus();
}

function showAddress(error) {
  setStatus('Not connected');
  standardMenu();
  const { form, input } = addressForm('Connect', error);
  show(h('div', { class: 'stack' },
    h('h1', {}, 'Connect to your phone'),
    h('p', { class: 'muted' }, 'On the phone, open Vauleto › Settings › Browser link, turn it on and type the address it shows.'),
    form));
  input.focus();
  input.select();
}

function showConnecting(address, text) {
  setStatus(`Connecting to ${address}`);
  show(h('div', { class: 'center' },
    h('div', { class: 'spinner', 'aria-hidden': 'true' }),
    h('p', { id: 'connect-text' }, text),
    h('button', { class: 'secondary wide', type: 'button', onclick: () => { disconnect(); showAddress(); } }, 'Cancel')));
}

const ERRORS = {
  unreachable: (a) => `Can't reach the phone at ${a}. Is Browser link on, and are both on the same Wi-Fi?`,
  timeout: () => 'The phone did not answer in time.',
  unknown_browser: () => 'The phone does not know this browser any more. Unpair (menu) and pair again.',
  phone_auth_failed: () => 'That phone does not hold this pairing. Unpair (menu) and pair again.',
  bad_confirm: () => 'The phone rejected this browser’s keys. Unpair (menu) and pair again.',
  denied: () => 'The connection was denied on the phone.',
  version: () => 'Update Vauleto on the phone and this extension.',
  address: () => 'Enter the address shown on your phone, e.g. 192.168.1.23:47123',
  closed: () => 'The phone closed the connection.',
};

async function startConnect(input) {
  let target;
  try {
    target = addressToUrl(input);
  } catch (e) {
    showAddress(e.message);
    return;
  }
  disconnect();
  showConnecting(target.address, 'Connecting…');
  closingOnPurpose = false;
  try {
    const s = await connect({
      url: target.url,
      pairing,
      onStatus: (st) => {
        const p = document.getElementById('connect-text');
        if (p && st === 'awaiting_approval') p.textContent = 'Tap “Allow” on your phone.';
      },
      onPush: onPush,
      onPushFile: onPushFile,
      onPushProgress: (p) => renderIncoming(p),
      onClose: () => {
        if (session !== s) return;
        session = null;
        stopKeepAlive();
        if (!closingOnPurpose) showAddress('Disconnected from the phone.');
      },
    });
    session = s;
    lastAddress = target.address;
    if (pairing.state !== 'paired') pairing = { ...pairing, state: 'paired' };
    await save({ pairing, lastAddress });
    startKeepAlive();
    await refreshDocs();
  } catch (e) {
    const code = e instanceof LinkError ? e.code : 'error';
    const msg = (ERRORS[code] || (() => `Connection failed (${code}).`))(target.address);
    if (pairing.state === 'pending' && (code === 'unreachable' || code === 'unknown_browser' || code === 'timeout')) {
      showPairing();
      const err = view.querySelector('.error');
      if (err) { err.textContent = msg; err.hidden = false; }
    } else {
      showAddress(msg);
    }
  }
}

function disconnect() {
  stopKeepAlive();
  if (session) {
    closingOnPurpose = true;
    const s = session;
    session = null;
    s.close();
  }
  docs = [];
  expanded.clear();
  pushed = null;
  renderIncoming();
}

function startKeepAlive() {
  stopKeepAlive();
  keepAlive = setInterval(() => session?.ping().catch(() => {}), 25000);
}
function stopKeepAlive() {
  clearInterval(keepAlive);
  keepAlive = null;
}

async function onPush({ label, value }) {
  const ok = await copySecret(value);
  toast(ok ? `${label || 'Value'} from phone copied` : 'Could not copy the value from your phone');
}

async function refreshDocs() {
  try {
    docs = await session.list();
  } catch (e) {
    showAddress(e.code === 'locked' ? 'Vauleto is locked on the phone.' : 'Could not load documents.');
    return;
  }
  setStatus(`Connected to ${session.phoneName}`, true);
  standardMenu();
  showDocs();
}

function docMeta(d) {
  const n = Array.isArray(d.files) ? d.files.length : 0;
  const scans = n ? `${n} scan${n > 1 ? 's' : ''}` : null;
  return [d.person, ...(Array.isArray(d.tags) ? d.tags : []), scans].filter(Boolean).join(' · ');
}

function matches(d, q) {
  if (!q) return true;
  const hay = [d.title, d.person, ...(d.tags || []), ...(d.fields || []).map((f) => f.label)]
    .filter(Boolean).join('\n').toLowerCase();
  return q.toLowerCase().split(/\s+/).filter(Boolean).every((w) => hay.includes(w));
}

async function copyField(doc, field, button) {
  if (!session) return;
  button?.setAttribute('aria-busy', 'true');
  try {
    const { label, value } = await session.get(doc.id, field.path);
    const ok = await copySecret(value);
    toast(ok ? `Copied ${label || field.label} · clears in 30 s` : 'Could not write to the clipboard');
  } catch (e) {
    const msg = { rate_limited: 'Too many requests, wait a moment', not_found: 'That field changed on the phone, refresh',
      locked: 'Vauleto is locked on the phone' }[e.code] || 'Could not get the value';
    toast(msg);
  } finally {
    button?.removeAttribute('aria-busy');
  }
}

function renderList(listEl) {
  const visible = docs.filter((d) => matches(d, query));
  if (visible.length === 0) {
    listEl.replaceChildren(h('li', { class: 'empty' }, docs.length ? 'No matches' : 'No documents in Vauleto yet'));
    return;
  }
  listEl.replaceChildren(...visible.map((d) => {
    const open = expanded.has(d.id) || (query && visible.length === 1);
    const primary = d.primary ? (d.fields || []).find((f) => f.path === d.primary) : null;
    const meta = docMeta(d);
    const toggle = h('button', {
      class: 'doc-toggle', type: 'button', 'aria-expanded': String(Boolean(open)),
      onclick: () => {
        if (expanded.has(d.id)) expanded.delete(d.id); else expanded.add(d.id);
        renderList(listEl);
      },
    }, h('span', { class: 'doc-title' }, d.title || 'Untitled'), meta ? h('span', { class: 'doc-meta' }, meta) : null);
    const quick = primary ? h('button', {
      class: 'quick', type: 'button', title: `Copy ${primary.label}`,
      onclick: (e) => copyField(d, primary, e.currentTarget),
    }, `Copy ${primary.label}`) : null;
    const fields = open ? h('ul', { class: 'fields' }, (d.fields || []).map((f) => h('li', {},
      h('button', { class: 'field', type: 'button', onclick: (e) => copyField(d, f, e.currentTarget) },
        h('span', { class: 'label' }, f.label), h('span', { class: 'copy' }, 'Copy'))))) : null;
    const files = Array.isArray(d.files) ? d.files : [];
    const scans = open && (files.length || d.filesPending) ? h('ul', { class: 'files' },
      files.map((f) => fileRow(d, f)),
      d.filesPending ? h('li', { class: 'file-meta pending' }, 'Scans still loading on the phone — refresh in a moment') : null) : null;
    return h('li', { class: `doc${open ? ' open' : ''}` }, h('div', { class: 'doc-row' }, toggle, quick), fields, scans);
  }));
}

function showDocs() {
  const listEl = h('ul', { class: 'docs' });
  const search = h('input', {
    type: 'search', placeholder: 'Search documents', 'aria-label': 'Search documents', value: query,
    autocomplete: 'off', spellcheck: 'false',
  });
  search.addEventListener('input', () => {
    query = search.value;
    renderList(listEl);
  });
  search.addEventListener('keydown', (e) => {
    if (e.key !== 'Enter') return;
    const first = listEl.querySelector('.quick, .field');
    if (first) first.click();
  });
  show(h('div', { class: 'search' }, search), listEl);
  renderList(listEl);
  search.focus();
}

// --------------------------------------------------------------- start ----

async function main() {
  if (!globalThis.crypto?.subtle) {
    show(h('p', { class: 'error' }, 'This browser does not support the encryption Vauleto needs.'));
    return;
  }
  const saved = await load();
  pairing = saved.pairing || null;
  lastAddress = saved.lastAddress || '';
  if (!pairing) showWelcome();
  else if (pairing.state !== 'paired') showPairing();
  else if (lastAddress) startConnect(lastAddress);
  else showAddress();
}

window.addEventListener('pagehide', () => {
  disconnect();
  for (const url of blobUrls) URL.revokeObjectURL(url);
  blobUrls.clear();
});
main();
