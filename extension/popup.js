// Vauleto Link popup. State lives in this page only; the connection ends when
// the popup closes. Only pairing data and the phone's last addresses are stored.
// Looks and words follow the Vauleto app (colours, Outfit, pills, Lucide icons).
// The same page also runs in its own window ("popup.html?window", opened by
// background.js): then it uses the room it has, and the toolbar popup defers
// to it, so only one page at a time holds a connection to the phone.
import {
  LinkError, addressToUrl, connect, createPairing, findPhone, guessBrowserName, isCurrentPairing, pairingQrText,
  phoneLabel,
} from './src/protocol.js';
import { encodeQr, qrPath } from './src/qr.js';

const ext = globalThis.browser ?? globalThis.chrome;
const windowMode = new URLSearchParams(location.search).has('window');
document.documentElement.classList.toggle('window', windowMode);
const storage = ext?.storage?.local;
const CLEAR_AFTER_MS = 30000;

const view = document.getElementById('view');
const statusEl = document.getElementById('status');
const toastEl = document.getElementById('toast');
const menuButton = document.getElementById('menu-button');
const menuEl = document.getElementById('menu');

let pairing = null; // {v, extPrivJwk, extPub, secret, name, created, state, phoneName?}
let known = []; // phone addresses that worked, most recent first
let session = null;
let search = null; // AbortController of the running discovery
let docs = [];
let query = '';
const expanded = new Set();
let keepAlive = null;
let closingOnPurpose = false;
let rememberChoice = 'none'; // what the user picked on the PIN screen (see REMEMBER)
let openAsWindow = false; // toolbar button opens the window instead of the popup
let pendingCopy = null; // {label, value} pushed while the window had no focus

// ------------------------------------------------------------ helpers ----

/**
 * The paired phone's name as it last told us ("Pixel 8", kept with the
 * pairing), else "your phone" ([capital]: "Your phone").
 */
function phoneName(capital = false) {
  return phoneLabel(pairing?.phoneName, capital);
}

/** "Pixel 8 is locked", or "Phone locked" while the phone's name is unknown. */
function lockedTitle() {
  return pairing?.phoneName ? `${pairing.phoneName} is locked` : 'Phone locked';
}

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
  statusEl.title = text;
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

/**
 * Stored state. The pairing's private key is a non-extractable CryptoKey in
 * IndexedDB (`pairingKey`); storage.local holds the rest. A pairing from an
 * older version (protocol 1, its key an extractable JWK in storage.local) is
 * reduced to `{outdated: true}` at once: it must be paired again.
 */
async function load() {
  if (!storage) return {};
  const saved = await storage.get(['pairing', 'addresses', 'lastAddress']);
  const p = saved.pairing;
  if (p && !p.outdated) {
    const extPriv = await idbDo('readonly', (st) => st.get('pairingKey')).catch(() => null);
    const full = { ...p, extPriv: extPriv || undefined };
    if (isCurrentPairing(full)) {
      saved.pairing = full;
    } else {
      saved.pairing = { outdated: true, phoneName: p.phoneName };
      await storage.set({ pairing: saved.pairing });
      await idbDo('readwrite', (st) => st.delete('pairingKey')).catch(() => {});
    }
  }
  return saved;
}

async function save(patch) {
  if (!storage) return;
  if (patch.pairing?.extPriv) {
    const { extPriv: _key, ...rest } = patch.pairing;
    patch = { ...patch, pairing: rest };
  }
  await storage.set(patch);
}

// ----------------------------------------------- remembered PIN (tickets) ----
// "Use while locked" (PROTOCOL.md section 9). The PIN is never stored. If the
// user asks to be remembered, the phone issues a random ticket that counts as
// the PIN until it expires (or is revoked on the phone). "Until I close the
// browser" keeps it in storage.session (memory only). Longer choices keep it
// in storage.local, encrypted with a non-extractable AES-GCM key that lives
// in this extension's IndexedDB: page scripts and other extensions cannot
// read it, and script in this page can use it but never export it. Someone
// who copies the whole browser profile (or malware running as you) can still
// use it until it expires; the phone shows every use.

// A remembered ticket lasts at most 7 days (the phone caps it too), even when
// the access on the phone never expires: the PIN is asked at least weekly.
const MAX_TICKET_MS = 7 * 86400 * 1000;
const REMEMBER = {
  none: { label: 'Don’t remember', seconds: 0 },
  session: { label: 'Until I close the browser', seconds: 86400 },
  day: { label: '1 day', seconds: 86400 },
  week: { label: '7 days', seconds: 7 * 86400 },
  expiry: { label: 'Until access ends (at most 7 days)', seconds: -1 },
};

function idb() {
  return new Promise((resolve, reject) => {
    const r = indexedDB.open('vauleto', 1);
    r.onupgradeneeded = () => r.result.createObjectStore('keys');
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}

async function idbDo(mode, fn) {
  const db = await idb();
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction('keys', mode);
      const req = fn(tx.objectStore('keys'));
      tx.oncomplete = () => resolve(req?.result);
      tx.onerror = () => reject(tx.error);
    });
  } finally {
    db.close();
  }
}

async function ticketKey(create) {
  let key = await idbDo('readonly', (st) => st.get('ticket')).catch(() => null);
  if (!key && create) {
    key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
    await idbDo('readwrite', (st) => st.put(key, 'ticket'));
  }
  return key || null;
}

const sessionStore = ext?.storage?.session;
const b64 = (u8) => btoa(String.fromCharCode(...u8));
const unb64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

async function storeTicket(ticket, expires, choice) {
  await forgetTicket();
  if (!ticket || choice === 'none') return;
  const cap = Date.now() + MAX_TICKET_MS;
  const exp = Number.isSafeInteger(expires) ? Math.min(expires, cap) : cap;
  if (choice === 'session') {
    if (sessionStore) await sessionStore.set({ ticket: { t: b64(ticket), exp } });
    return;
  }
  const key = await ticketKey(true);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, ticket));
  await save({ ticket: { iv: b64(iv), data: b64(data), exp } });
}

async function loadTicket() {
  try {
    const now = Date.now();
    const live = (exp) => Number.isSafeInteger(exp) && exp > now && exp <= now + MAX_TICKET_MS;
    const s = sessionStore ? (await sessionStore.get('ticket')).ticket : null;
    if (s && live(s.exp)) return unb64(s.t);
    const l = storage ? (await storage.get('ticket')).ticket : null;
    if (!l || !live(l.exp)) return null;
    const key = await ticketKey(false);
    if (!key) return null;
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: unb64(l.iv) }, key, unb64(l.data)));
  } catch {
    return null;
  }
}

async function forgetTicket() {
  try {
    if (sessionStore) await sessionStore.remove('ticket');
    if (storage) await storage.remove('ticket');
  } catch { /* ignore */ }
}

// ---------------------------------------------------------- clipboard ----
// Copied values are cleared 30 s later by the background (clipboard_clear.js),
// so the clear still happens after this popup closes, which it does when you
// click into a page to paste. The toast promises the clear only when the
// background has confirmed it is scheduled.

let clearArmed = false; // the last copy's clear is scheduled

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

/** Asks the background to clear the clipboard in 30 s (restarting the wait). */
async function armClipboardClear() {
  try {
    const r = await ext.runtime.sendMessage({ type: 'vauleto-clipboard-arm', delayMs: CLEAR_AFTER_MS });
    clearArmed = r?.armed === true;
  } catch {
    clearArmed = false;
  }
  return clearArmed;
}

/** " · clears in 30 s" after a copy whose clear is scheduled, else nothing. */
const clearNote = () => (clearArmed ? ` · clears in ${CLEAR_AFTER_MS / 1000} s` : '');

async function copySecret(value) {
  const ok = await writeClipboard(value);
  if (ok) await armClipboardClear();
  return ok;
}

// The window can be in the background when the phone pushes a value, and the
// clipboard only takes writes from a focused page: the value then waits (in
// memory, until disconnect) and is copied as soon as the window gets focus.
window.addEventListener('focus', async () => {
  if (!pendingCopy) return;
  const { label, value } = pendingCopy;
  pendingCopy = null;
  const ok = await copySecret(value);
  toast(ok ? `${label || 'Value'} from ${phoneName()} copied${clearNote()}` : `Could not copy the value from ${phoneName()}`);
});

// -------------------------------------------------------------- scans ----
// File bytes live only in memory (and in short-lived blob: URLs).

const blobUrls = new Set();
// Window only: thumbnails of photos fetched while connected ("<doc>/<file>" ->
// blob: URL), dropped on disconnect.
const thumbs = new Map();

function dropThumbs() {
  for (const url of thumbs.values()) URL.revokeObjectURL(url);
  thumbs.clear();
}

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
  await armClipboardClear();
}

/** Runs [action] ('copy' | 'download') on a fetched or pushed file, with toast. */
async function fileAction(file, action) {
  if (action === 'copy' && file.kind === 'image') {
    try {
      await copyImage(file);
      toast(`Copied ${file.name}${clearNote()}`);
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
  not_found: () => `That scan changed on ${phoneName()}, refresh`,
  locked: () => `Vauleto is locked on ${phoneName()}`,
  unsupported: () => `Update Vauleto on ${phoneName()} to get scans`,
};

function setThumb(row, url) {
  const box = row.querySelector('.file-thumb');
  if (!box) return;
  box.replaceChildren(h('img', { src: url, alt: '' }));
  row.querySelector('.file-action[data-action=preview]')?.remove();
}

async function fetchAndAct(doc, f, action, row) {
  if (!session || row.dataset.busy) return;
  row.dataset.busy = '1';
  const meta = row.querySelector('.file-meta');
  const before = meta.textContent;
  try {
    const file = await session.getFile(doc.id, f.id, ({ received, size }) => {
      meta.textContent = `Receiving ${size ? Math.floor((received / size) * 100) : 100}%`;
    });
    const key = `${doc.id}/${f.id}`;
    if (windowMode && file.kind === 'image' && !thumbs.has(key)) {
      thumbs.set(key, URL.createObjectURL(new Blob([file.bytes], { type: file.mime })));
      setThumb(row, thumbs.get(key));
    }
    if (action !== 'preview') await fileAction(file, action);
  } catch (e) {
    toast((FILE_ERRORS[e.code] || (() => 'Could not get the scan'))(e));
  } finally {
    meta.textContent = before;
    delete row.dataset.busy;
  }
}

// Lucide icons (ISC licence, lucide.dev), as in the app.
const ICONS = {
  image: '<rect width="18" height="18" x="3" y="3" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/>',
  pdf: '<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/><path d="M10 9H8"/><path d="M16 13H8"/><path d="M16 17H8"/>',
  x: '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>',
  popout: '<path d="M15 3h6v6"/><path d="M10 14 21 3"/><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/>',
  appWindow: '<rect x="2" y="4" width="20" height="16" rx="2"/><path d="M10 4v4"/><path d="M2 8h20"/><path d="M6 4v4"/>',
  eye: '<path d="M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0"/><circle cx="12" cy="12" r="3"/>',
  eyeOff: '<path d="M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49"/><path d="M14.084 14.158a3 3 0 0 1-4.242-4.242"/><path d="M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143"/><path d="m2 2 20 20"/>',
  more: '<circle cx="12" cy="12" r="1"/><circle cx="12" cy="5" r="1"/><circle cx="12" cy="19" r="1"/>',
  search: '<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>',
  copy: '<rect width="14" height="14" x="8" y="8" rx="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>',
  download: '<path d="M12 15V3"/><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><path d="m7 10 5 5 5-5"/>',
  chevron: '<path d="m6 9 6 6 6-6"/>',
  lifeBuoy: '<circle cx="12" cy="12" r="10"/><path d="m4.93 4.93 4.24 4.24"/><path d="m14.83 9.17 4.24-4.24"/><path d="m14.83 14.83 4.24 4.24"/><path d="m9.17 14.83-4.24 4.24"/><circle cx="12" cy="12" r="4"/>',
  shield: '<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"/><path d="m9 12 2 2 4-4"/>',
  phone: '<path d="M18 8V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h8"/><path d="M10 19v-3.96 3.15"/><path d="M7 19h5"/><rect width="6" height="10" x="16" y="12" rx="2"/>',
  refresh: '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>',
  logOut: '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><path d="m16 17 5-5-5-5"/><path d="M21 12H9"/>',
  trash: '<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/>',
  lock: '<rect width="18" height="11" x="3" y="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>',
};
const svgParser = new DOMParser();

/** An inline Lucide icon (decorative: aria-hidden). Markup is our own constants only. */
function icon(name, cls = '') {
  const doc = svgParser.parseFromString(
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">${ICONS[name] || ''}</svg>`, 'image/svg+xml');
  const svg = document.importNode(doc.documentElement, true);
  svg.setAttribute('class', `icon ${cls}`.trim());
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('focusable', 'false');
  return svg;
}
const fileIcon = (kind) => icon(kind === 'pdf' ? 'pdf' : 'image', 'file-icon');
const closeIcon = () => icon('x', 'sm');

/**
 * A round tonal icon-only button. [label] ("Copy PAN", "Download Page 1.jpg")
 * is its accessible name and tooltip.
 */
function actButton(iconName, label, cls, attrs = {}) {
  return h('button', { class: `act ${cls}`, type: 'button', title: label, 'aria-label': label, ...attrs }, icon(iconName, 'sm'));
}
const FILE_ACTIONS = { preview: ['eye', 'Preview'], copy: ['copy', 'Copy'], download: ['download', 'Download'] };
const fileActionButton = (f, action, onclick) =>
  actButton(FILE_ACTIONS[action][0], `${FILE_ACTIONS[action][1]} ${f.name}`, 'file-action', { 'data-action': action, onclick });

function fileMeta(f) {
  const kind = f.kind === 'pdf' ? (f.pages > 1 ? `PDF · ${f.pages} pages` : 'PDF') : 'Photo';
  return `${kind} · ${formatSize(f.size || 0)}`;
}

function fileRow(doc, f) {
  const row = h('li', { class: 'file' });
  const thumb = windowMode ? thumbs.get(`${doc.id}/${f.id}`) : null;
  const actions = f.kind === 'image' ? [...(windowMode && !thumb ? ['preview'] : []), 'copy', 'download'] : ['download'];
  row.append(
    windowMode ? h('span', { class: 'file-thumb' }, thumb ? h('img', { src: thumb, alt: '' }) : fileIcon(f.kind)) : fileIcon(f.kind),
    h('span', { class: 'file-text' }, h('span', { class: 'file-name', title: f.name }, f.name),
      h('span', { class: 'file-meta' }, fileMeta(f))),
    h('span', { class: 'file-actions' }, actions.map((action) => fileActionButton(f, action, () => fetchAndAct(doc, f, action, row)))));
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
      h('span', { class: 'file-meta' }, `From ${phoneName()} · ${formatSize(f.bytes.length)}`)),
    h('span', { class: 'file-actions' },
      f.kind === 'image' ? fileActionButton(f, 'copy', () => fileAction(f, 'copy')) : null,
      fileActionButton(f, 'download', () => fileAction(f, 'download'))),
    h('button', { class: 'icon-button', type: 'button', title: 'Dismiss', 'aria-label': 'Dismiss', onclick: () => { pushed = null; renderIncoming(); } },
      closeIcon()));
}

function onPushFile(file) {
  pushed = file;
  renderIncoming();
  toast(`${phoneName(true)} sent ${file.name}`);
}

// --------------------------------------------------------------- menu ----

menuButton.append(icon('more'));

/** items: [label, onClick, class, icon, checked?]; with checked it is a switch. */
function setMenu(items) {
  menuEl.replaceChildren(...items.map(([label, fn, cls, ic, checked]) =>
    h('button', {
      type: 'button', role: checked === undefined ? 'menuitem' : 'menuitemcheckbox', class: cls,
      'aria-checked': checked === undefined ? undefined : String(checked),
      onclick: (e) => { e.stopPropagation(); fn(e); },
    }, ic ? icon(ic) : null, h('span', {}, label), checked === undefined ? null : h('span', { class: 'switch', 'aria-hidden': 'true' }))));
  menuButton.hidden = items.length === 0;
}

/** "Open as window": the toolbar button opens the window directly (background.js). */
function windowSetting() {
  return ['Open as window', async (e) => {
    openAsWindow = !openAsWindow;
    e.currentTarget.setAttribute('aria-checked', String(openAsWindow));
    await save({ openAsWindow });
    // background.js applies it too (and again at browser start); this makes it immediate.
    await ext?.action?.setPopup({ popup: openAsWindow ? '' : 'popup.html' }).catch(() => {});
    toast(openAsWindow ? 'The toolbar button now opens a window' : 'The toolbar button now opens the popup');
  }, '', 'appWindow', openAsWindow];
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
  if (session) items.push([`Disconnect from ${phoneName()}`, () => { closeMenu(); disconnect(); showOffline(); }, '', 'logOut']);
  items.push(windowSetting());
  let armed = false;
  items.push(['Unpair this browser', (e) => {
    if (!armed) {
      armed = true;
      e.currentTarget.querySelector('span').textContent = 'Click again to unpair';
      return;
    }
    closeMenu();
    unpair();
  }, 'danger', 'trash']);
  setMenu(items);
}

async function unpair() {
  stopSearch();
  disconnect();
  pairing = null;
  known = [];
  await forgetTicket();
  await idbDo('readwrite', (st) => st.delete('ticket')).catch(() => {});
  await idbDo('readwrite', (st) => st.delete('pairingKey')).catch(() => {});
  if (storage) await storage.remove(['pairing', 'addresses', 'lastAddress']);
  showWelcome();
}

// -------------------------------------------------------------- views ----

function showWelcome() {
  setStatus('');
  setMenu([windowSetting()]);
  const btn = h('button', { class: 'primary wide', type: 'button', onclick: startPairing }, 'Pair with phone');
  show(h('div', { class: 'card stack' },
    h('div', { class: 'hero' }, h('img', { src: 'icons/icon.svg', alt: '' })),
    h('h1', { class: 'center' }, 'Copy from your phone'),
    h('p', { class: 'muted center' },
      'Pair this browser with the Vauleto app once. Then copy fields and scans from your phone over your own ' +
      'Wi-Fi, end-to-end encrypted. Nothing goes through the internet.'),
    btn),
  h('p', { class: 'note', style: 'margin-top:12px' }, icon('shield', 'sm'),
    h('span', {}, 'No account, no cloud. The extension talks only to your phone.')));
  btn.focus();
}

async function startPairing(e) {
  e.target.disabled = true;
  try {
    const fresh = { ...(await createPairing(guessBrowserName())), state: 'pending' };
    await idbDo('readwrite', (st) => st.put(fresh.extPriv, 'pairingKey'));
    pairing = fresh;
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
    type: 'text', placeholder: '192.168.1.23:47123', value: known[0] || '', 'aria-label': 'Phone address',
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

/** "Can't find your phone?": tips and, hidden here, the manual address. */
function troubleHelp(error) {
  const { form, input } = addressForm('Connect', error);
  const details = h('details', { class: 'help' },
    h('summary', {}, icon('lifeBuoy'), h('span', {}, 'Can’t find your phone?'), icon('chevron', 'chev')),
    h('ul', { class: 'tips' },
      h('li', {}, 'Unlock Vauleto on the phone and keep Browser link on.'),
      h('li', {}, 'Use the same Wi-Fi on both (guest networks often keep devices apart).'),
      h('li', {}, 'Removed this browser on the phone? Unpair it here (⋯ menu) and pair again.')),
    h('p', { class: 'muted small' }, 'Or type the address from Browser link › Having trouble? on the phone:'),
    form);
  if (error) details.open = true;
  details.addEventListener('toggle', () => { if (details.open) input.focus(); });
  return details;
}

function searchingRow() {
  return h('div', { class: 'searching', role: 'status' },
    h('div', { class: 'spinner small-spinner', 'aria-hidden': 'true' }),
    h('span', { id: 'search-text' }, 'Looking for your phone…'));
}

/**
 * The pairing QR, blurred until clicked and blurred again after 60 s (or when
 * the page is hidden): it holds the pairing secret, so it should not sit on
 * screen for anyone (or any camera) to capture.
 */
function qrReveal(text) {
  const svg = qrSvg(text);
  svg.style.transition = 'filter 0.15s';
  const hint = h('span', {
    style: 'position:absolute;inset:0;display:flex;align-items:center;justify-content:center;text-align:center;' +
      'padding:12px;font-weight:600;color:#111;text-shadow:0 0 6px #fff',
  }, 'Click to show the code');
  const box = h('button', {
    type: 'button', class: 'qr-reveal', 'aria-label': 'Show the pairing code',
    style: 'position:relative;display:block;width:100%;border:0;padding:0;margin:0;background:none;cursor:pointer',
  }, svg, hint);
  let timer = null;
  const hide = () => {
    clearTimeout(timer);
    svg.style.filter = 'blur(12px)';
    hint.style.display = 'flex';
    box.setAttribute('aria-pressed', 'false');
  };
  const reveal = () => {
    clearTimeout(timer);
    svg.style.filter = '';
    hint.style.display = 'none';
    box.setAttribute('aria-pressed', 'true');
    timer = setTimeout(hide, 60000);
  };
  box.addEventListener('click', () => (hint.style.display === 'none' ? hide() : reveal()));
  document.addEventListener('visibilitychange', () => { if (document.hidden) hide(); });
  hide();
  return box;
}

/** A pairing from an older version of the extension: it must be paired again. */
function showOutdated() {
  setStatus('Pair again');
  standardMenu();
  const btn = h('button', { class: 'primary wide', type: 'button', onclick: async (e) => {
    e.target.disabled = true;
    await unpair();
    startPairing({ target: e.target });
  } }, 'Pair again');
  show(h('div', { class: 'card stack' },
    h('h1', {}, 'Pair this browser again'),
    h('p', { class: 'muted' },
      'Vauleto Link was updated with stronger security, and the old pairing no longer works. Pair again: ' +
      'on the phone, remove this browser under Browser link, then scan the new code. Update Vauleto on the phone too.'),
    btn));
  btn.focus();
}

function showPairing(error) {
  setStatus('Not paired yet');
  standardMenu();
  show(h('div', { class: 'card' },
    h('div', { class: 'qr-card' }, h('div', { class: 'qr' }, qrReveal(pairingQrText(pairing)))),
    h('ol', { class: 'steps' },
      h('li', {}, 'On your phone, open Vauleto › Settings › Browser link and turn it on.'),
      h('li', {}, 'Tap “Pair a browser” and scan this code.')),
    h('p', { class: 'muted small' }, 'That’s all: this browser finds your phone and connects by itself.'),
    error ? h('p', { class: 'error' }, error) : null,
    error ? h('button', { class: 'secondary wide', type: 'button', onclick: () => showPairing() }, 'Search again')
      : searchingRow()),
  troubleHelp(),
  h('p', { class: 'note', style: 'margin-top:12px' }, icon('shield', 'sm'),
    h('span', {}, 'Keep this code private: scanning it lets a phone pair with this browser.')));
  if (!error) startSearch();
}

/** Paired, looking for the phone (fast path: its last address). */
function showSearching() {
  setStatus(`Connecting to ${phoneName()}`);
  standardMenu();
  show(h('div', { class: 'card center' },
    h('div', { class: 'spinner', 'aria-hidden': 'true' }),
    h('p', { id: 'search-text', role: 'status' }, `Connecting to ${phoneName()}…`),
    h('p', { class: 'muted small' }, `Keep Vauleto unlocked on ${phoneName()} with Browser link on.`),
    h('button', { class: 'secondary wide', type: 'button', onclick: () => { stopSearch(); showOffline(); } }, 'Cancel')),
  troubleHelp());
  startSearch();
}

/** The vault locked on the phone: wait for it, reconnect by itself. */
function showPhoneLocked() {
  setStatus(lockedTitle());
  standardMenu();
  show(h('div', { class: 'card center' },
    h('div', { class: 'locked-badge', 'aria-hidden': 'true' }, icon('lock')),
    h('h1', {}, lockedTitle()),
    h('p', { class: 'muted' }, `Unlock Vauleto on ${phoneName()}. This reconnects by itself.`),
    searchingRow(),
    h('button', { class: 'secondary wide', type: 'button', onclick: () => { stopSearch(); showOffline(); } }, 'Cancel')),
  troubleHelp());
  const t = document.getElementById('search-text');
  if (t) t.textContent = `Waiting for ${phoneName()}…`;
  startSearch();
}

/**
 * PIN screen for "Use while locked": a plain password field (the PIN may hold
 * letters too; you type it on your own keyboard), Enter unlocks. Resolves {pin, remember} or null (cancel).
 * [info]: {code?: 'wrong_pin'|'try_later'|'bad_ticket'|…, left?, wait?}.
 */
function askPin(info = {}) {
  return new Promise((resolve) => {
    setStatus(lockedTitle());
    standardMenu();
    let done = false;
    const finish = (v) => {
      if (done) return;
      done = true;
      clearInterval(timer);
      resolve(v);
    };
    const input = h('input', {
      type: 'password', class: 'pin-input', name: 'pin', 'aria-label': 'PIN', placeholder: 'PIN', maxlength: '64',
      autocomplete: 'off', autocapitalize: 'off', autocorrect: 'off', spellcheck: 'false', inputmode: 'text',
      enterkeyhint: 'go', autofocus: true,
    });
    const reveal = h('button', {
      type: 'button', class: 'icon-button reveal', 'aria-label': 'Show PIN', title: 'Show PIN', 'aria-pressed': 'false',
      onclick: () => {
        const showing = input.type === 'text';
        input.type = showing ? 'password' : 'text';
        reveal.setAttribute('aria-pressed', String(!showing));
        reveal.title = showing ? 'Show PIN' : 'Hide PIN';
        reveal.replaceChildren(icon(showing ? 'eye' : 'eyeOff'));
        input.focus();
      },
    }, icon('eye'));
    const left = typeof info.left === 'number' ? info.left : null;
    const msgs = {
      wrong_pin: `Wrong PIN.${left !== null ? ` ${left} ${left === 1 ? 'try' : 'tries'} left.` : ''}`,
      try_later: 'Too many tries. Wait a moment.',
      bad_ticket: 'Enter your PIN again.',
      bad_request: 'Enter your PIN.',
    };
    const err = h('p', { class: 'error', role: 'alert', hidden: !info.code }, msgs[info.code] || '');
    const select = h('select', { class: 'remember', 'aria-label': 'Remember on this browser' },
      Object.entries(REMEMBER).map(([k, v]) => {
        const o = h('option', { value: k }, v.label);
        if (k === rememberChoice) o.selected = true;
        return o;
      }));
    const go = h('button', { class: 'primary wide', type: 'submit' }, 'Unlock');
    let until = Date.now() + (info.wait || 0);
    const tick = () => {
      const s = Math.ceil((until - Date.now()) / 1000);
      go.disabled = s > 0;
      go.textContent = s > 0 ? `Wait ${s} s` : 'Unlock';
    };
    const timer = setInterval(tick, 250);
    tick();
    const form = h('form', { class: 'pin-form' },
      h('div', { class: 'pin-field' }, input, reveal), err,
      h('label', { class: 'remember-row' }, h('span', { class: 'muted small' }, 'Remember on this browser'), select),
      go,
      h('button', { class: 'link center-link', type: 'button', onclick: () => finish(null) }, 'Cancel'));
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      if (go.disabled) return;
      if (!input.value) { input.focus(); return; }
      rememberChoice = select.value in REMEMBER ? select.value : 'none';
      save({ rememberChoice });
      finish({ pin: input.value, remember: REMEMBER[rememberChoice].seconds });
    });
    show(h('div', { class: 'card center' },
      h('div', { class: 'locked-badge', 'aria-hidden': 'true' }, icon('lock')),
      h('h1', {}, lockedTitle()),
      h('p', { class: 'muted', id: 'pin-prompt' }, `Enter the PIN for ${phoneName()}: the one you chose for this browser in Vauleto › Browser link.`),
      form),
    h('p', { class: 'note', style: 'margin-top:12px' }, icon('shield', 'sm'),
      h('span', {}, `The PIN goes to ${phoneName()} encrypted and is never stored. ${phoneName(true)} shows every use.`)));
    input.focus();
  });
}

function showOffline(error) {
  setStatus('Not connected');
  standardMenu();
  const again = h('button', { class: 'primary wide', type: 'button', onclick: () => showSearching() },
    icon('refresh', 'sm'), 'Connect again');
  show(h('div', { class: 'card stack' },
    h('h1', {}, 'Not connected'),
    h('p', { class: error ? 'error' : 'muted' }, error || `Open Vauleto on ${phoneName()}, then search again.`),
    again),
  troubleHelp());
  again.focus();
}

function stopSearch() {
  search?.abort();
  search = null;
}

/**
 * Races the remembered addresses, the phone's mDNS name and a sweep of the
 * live subnet (PROTOCOL.md section 2). Tests may set
 * globalThis.vauletoTestDiscovery = {candidates?, mdns?, subnets?} via the
 * debugger so nothing touches the real network.
 */
async function startSearch() {
  stopSearch();
  const ctl = new AbortController();
  search = ctl;
  const test = globalThis.vauletoTestDiscovery;
  const t0 = Date.now();
  const found = await findPhone({
    pairing,
    known,
    candidates: Array.isArray(test?.candidates) ? test.candidates : undefined,
    mdns: test?.mdns,
    subnets: test?.subnets,
    signal: ctl.signal,
    onFound: (info) => { globalThis.vauletoLastFound = info; },
    onRound: (n) => {
      const el = document.getElementById('search-text');
      if (el && n === 2) el.textContent = 'Still looking… Is the phone on the same Wi-Fi?';
    },
  });
  if (search !== ctl || !found) return;
  search = null;
  globalThis.vauletoLastFound = { ...globalThis.vauletoLastFound, totalMs: Date.now() - t0 };
  startConnect(found, { fromSearch: true });
}

function showConnecting(text) {
  setStatus('Connecting');
  show(h('div', { class: 'card center' },
    h('div', { class: 'spinner', 'aria-hidden': 'true' }),
    h('p', { id: 'connect-text' }, text),
    h('button', { class: 'secondary wide', type: 'button', onclick: () => { disconnect(); showOffline(); } }, 'Cancel')));
}

const ERRORS = {
  unreachable: () => `Can’t reach ${phoneName()}. Is Browser link on, and are both on the same Wi-Fi?`,
  timeout: () => `${phoneName(true)} did not answer in time.`,
  unknown_browser: () => 'The phone does not know this browser any more. Unpair (menu) and pair again.',
  phone_auth_failed: () => 'That phone does not hold this pairing. Unpair (menu) and pair again.',
  phone_changed: () => 'This is not the phone this browser was paired with (its key changed). If you reinstalled Vauleto, ' +
    'unpair (menu) and pair again.',
  busy: () => `${phoneName(true)} has too many browsers connected. Close one and try again.`,
  repair: () => 'This pairing is from an older version. Unpair (menu) and pair again.',
  bad_confirm: () => 'The phone rejected this browser’s keys. Unpair (menu) and pair again.',
  denied: () => `The connection was denied on ${phoneName()}.`,
  cancelled: () => `Cancelled. Unlock Vauleto on ${phoneName()}, or connect again to enter the PIN.`,
  pin_locked: () => `Too many wrong PINs: access while locked was turned off on ${phoneName()}. Unlock Vauleto to turn it on again.`,
  expired: () => 'Access while locked has ended. Turn it on again in Vauleto › Browser link.',
  not_enabled: () => `Access while locked is off for this browser. Unlock Vauleto on ${phoneName()}.`,
  revoked: () => `Access while locked was turned off on ${phoneName()}.`,
  idle: () => `Closed after 5 minutes without use while ${phoneName()} is locked.`,
  version: () => 'Update Vauleto on the phone and this extension, then pair again.',
  address: () => 'Enter the address shown on your phone, e.g. 192.168.1.23:47123',
  closed: () => `${phoneName(true)} closed the connection.`,
};

let connectSeq = 0;

/** Connects to "host:port" (found by discovery, or typed under "Can't find your phone?"). */
async function startConnect(input, { fromSearch = false } = {}) {
  let target;
  try {
    target = addressToUrl(input);
  } catch (e) {
    if (pairing.state === 'paired') showOffline(e.message); else showPairing(e.message);
    return;
  }
  stopSearch();
  disconnect();
  const seq = ++connectSeq;
  showConnecting(pairing.state === 'paired' ? 'Connecting…' : 'Found your phone. Connecting…');
  closingOnPurpose = false;
  const ticket = await loadTicket();
  try {
    const s = await connect({
      url: target.url,
      pairing,
      // The phone's key is pinned on the first connection after the scan;
      // a paired browser accepts only that key.
      requirePinned: pairing.state === 'paired',
      ticket,
      onTicketRejected: () => { forgetTicket(); },
      onPin: async (info) => {
        if (seq !== connectSeq) return null;
        return askPin(info);
      },
      onStatus: (st) => {
        if (st === 'checking_pin' || st === 'checking_ticket') {
          showConnecting(st === 'checking_pin' ? `Checking the PIN on ${phoneName()}…` : `${lockedTitle()}. Connecting…`);
          return;
        }
        const p = document.getElementById('connect-text');
        if (p && st === 'awaiting_approval') p.textContent = `Tap “Allow” on ${phoneName()}.`;
        else if (p && st === 'waiting') p.textContent = `Waiting for ${phoneName()}…`;
      },
      // The phone names itself before any PIN is asked; kept with the pairing
      // (renaming the phone shows up on the next connect).
      onDevice: (name) => {
        if (seq !== connectSeq || !pairing || pairing.phoneName === name) return;
        pairing = { ...pairing, phoneName: name };
        save({ pairing });
      },
      onPush: onPush,
      onPushFile: onPushFile,
      onPushProgress: (p) => renderIncoming(p),
      onClose: (e) => {
        if (session !== s) return;
        session = null;
        stopKeepAlive();
        if (closingOnPurpose) return;
        // The vault locked on the phone: wait for it and reconnect (with the
        // PIN, if this browser may use it while locked).
        if (e?.code === 'locked') { showPhoneLocked(); return; }
        showOffline(ERRORS[e?.code]?.() || `Disconnected from ${phoneName()}.`);
      },
    });
    if (seq !== connectSeq) { s.close(); return; } // cancelled meanwhile
    session = s;
    if (s.ticket) await storeTicket(s.ticket, s.ticketExpires, rememberChoice);
    // Remember addresses, not mDNS names (those are looked up afresh anyway).
    if (!/\.local:\d+$/i.test(target.address)) {
      known = [target.address, ...known.filter((a) => a !== target.address)].slice(0, 4);
    }
    if (pairing.state !== 'paired') pairing = { ...pairing, state: 'paired', phoneKey: s.phoneKey };
    // The phone's clock, for discovery tags (only when it is off noticeably).
    if (s.clockOffset !== null) pairing = { ...pairing, clockOffset: Math.abs(s.clockOffset) > 5000 ? s.clockOffset : 0 };
    await save({ pairing, addresses: known });
    if (storage) await storage.remove('lastAddress');
    startKeepAlive();
    await refreshDocs();
  } catch (e) {
    if (seq !== connectSeq) return;
    const code = e instanceof LinkError ? e.code : 'error';
    if (code === 'locked') { showPhoneLocked(); return; }
    if (code === 'pin_locked' || code === 'expired' || code === 'not_enabled') await forgetTicket();
    // Found but the connection did not work out (phone just locked, network
    // hiccup): keep looking quietly.
    if (fromSearch && (code === 'unreachable' || code === 'timeout' || code === 'closed')) {
      if (pairing.state === 'paired') showSearching(); else showPairing();
      return;
    }
    const msg = (ERRORS[code] || (() => `Connection failed (${code}).`))();
    if (pairing.state === 'paired') showOffline(msg); else showPairing(msg);
  }
}

function disconnect() {
  connectSeq++;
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
  pendingCopy = null;
  dropThumbs();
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
  if (!ok && windowMode && !document.hasFocus()) {
    pendingCopy = { label, value };
    toast(`${label || 'Value'} from ${phoneName()}: click this window to copy it`);
    return;
  }
  toast(ok ? `${label || 'Value'} from ${phoneName()} copied${clearNote()}` : `Could not copy the value from ${phoneName()}`);
}

async function refreshDocs() {
  try {
    docs = await session.list();
  } catch (e) {
    if (e.code === 'locked') { disconnect(); showPhoneLocked(); return; }
    showOffline('Could not load documents.');
    return;
  }
  setStatus(session.locked ? `Connected · ${phoneName(true)} is locked` : `Connected to ${phoneName()}`, true);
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
    toast(ok ? `Copied ${label || field.label}${clearNote()}` : 'Could not write to the clipboard');
  } catch (e) {
    const msg = { rate_limited: 'Too many requests, wait a moment', not_found: `That field changed on ${phoneName()}, refresh`,
      locked: `Vauleto is locked on ${phoneName()}` }[e.code] || 'Could not get the value';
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
    }, h('span', { class: 'doc-text' }, h('span', { class: 'doc-title' }, d.title || 'Untitled'),
      meta ? h('span', { class: 'doc-meta' }, meta) : null), icon('chevron', 'sm chev'));
    const quick = primary
      ? actButton('copy', `Copy ${primary.label}`, 'quick', { onclick: (e) => copyField(d, primary, e.currentTarget) }) : null;
    const fields = open ? h('ul', { class: 'fields' }, (d.fields || []).map((f) => h('li', {},
      h('button', { class: 'field', type: 'button', title: `Copy ${f.label}`, 'aria-label': `Copy ${f.label}`, onclick: (e) => copyField(d, f, e.currentTarget) },
        h('span', { class: 'label' }, f.label), h('span', { class: 'copy' }, icon('copy', 'sm')))))) : null;
    const files = Array.isArray(d.files) ? d.files : [];
    const scans = open && (files.length || d.filesPending) ? h('ul', { class: 'files' },
      files.map((f) => fileRow(d, f)),
      d.filesPending ? h('li', { class: 'file-meta pending' }, `Scans still loading on ${phoneName()} — refresh in a moment`) : null) : null;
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
  show(h('div', { class: 'search' }, h('div', { class: 'search-field' }, icon('search', 'sm'), search)), listEl);
  renderList(listEl);
  search.focus();
}

// ------------------------------------------------------------- window ----
// "Open in window" asks background.js to open (or focus) the one Vauleto
// window. This page then lets go of the phone: a real popup closes; the page
// opened as a tab (tests, or by hand) says where Vauleto is now.

const popoutButton = document.getElementById('popout-button');
const canPopOut = !windowMode && typeof ext?.runtime?.sendMessage === 'function' && Boolean(ext?.windows);

async function askWindow(onlyIfOpen) {
  try {
    const r = await ext.runtime.sendMessage({ type: 'vauleto-window', onlyIfOpen });
    return typeof r?.id === 'number' ? r.id : null;
  } catch {
    return null;
  }
}

/** True in the toolbar popup (no tab), false in a window or tab. */
async function inToolbarPopup() {
  try {
    return !(await ext.tabs?.getCurrent?.());
  } catch {
    return false;
  }
}

async function handOverToWindow() {
  stopSearch();
  disconnect();
  if (await inToolbarPopup()) {
    window.close();
    return;
  }
  setStatus('Open in its own window');
  setMenu([windowSetting()]);
  const again = h('button', { class: 'primary wide', type: 'button', onclick: () => askWindow(false) },
    icon('popout', 'sm'), 'Show the window');
  show(h('div', { class: 'card stack center', id: 'in-window' },
    h('div', { class: 'hero' }, h('img', { src: 'icons/icon.svg', alt: '' })),
    h('h1', {}, 'Vauleto is open in its own window'),
    h('p', { class: 'muted' }, 'Use it there. Close the window to use Vauleto here again.'),
    again));
}

async function popOut() {
  // Let go of the phone first, so the window's connection never overlaps ours.
  stopSearch();
  disconnect();
  popoutButton.disabled = true;
  const id = await askWindow(false);
  popoutButton.disabled = false;
  if (id === null) {
    toast('Could not open a window');
    showStart();
    return;
  }
  await handOverToWindow();
}

/** At start: if the Vauleto window is open, focus it instead of connecting here too. */
async function deferToWindow() {
  if (!canPopOut) return false;
  let windowId = null;
  try { windowId = (await sessionStore?.get('windowId'))?.windowId; } catch { /* no window known */ }
  if (typeof windowId !== 'number') return false; // fast path: no window, no wait for background.js
  if ((await askWindow(true)) === null) return false;
  await handOverToWindow();
  return true;
}

if (canPopOut) {
  popoutButton.append(icon('popout'));
  popoutButton.hidden = false;
  popoutButton.addEventListener('click', popOut);
}

// --------------------------------------------------------------- start ----

async function main() {
  if (!globalThis.crypto?.subtle) {
    show(h('p', { class: 'error' }, 'This browser does not support the encryption Vauleto needs.'));
    return;
  }
  const saved = await load();
  pairing = saved.pairing || null;
  if (storage) {
    const r = await storage.get(['rememberChoice', 'openAsWindow']);
    if (r.rememberChoice in REMEMBER) rememberChoice = r.rememberChoice;
    openAsWindow = r.openAsWindow === true;
  }
  known = Array.isArray(saved.addresses) ? saved.addresses.filter((a) => typeof a === 'string').slice(0, 4)
    : saved.lastAddress ? [saved.lastAddress] : [];
  if (await deferToWindow()) return;
  showStart();
}

function showStart() {
  if (!pairing) showWelcome();
  else if (pairing.outdated) showOutdated();
  else if (pairing.state !== 'paired') showPairing();
  else showSearching();
}

window.addEventListener('pagehide', () => {
  stopSearch();
  disconnect();
  for (const url of blobUrls) URL.revokeObjectURL(url);
  blobUrls.clear();
  dropThumbs();
});
main();
