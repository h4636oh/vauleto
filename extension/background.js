// Vauleto Link background (Chrome: service worker; Firefox: event page). It
// holds no keys, values or connection; it only opens the UI in its own window:
//  - when the toolbar button is set to "Open as window" (no popup, so the
//    click arrives here as action.onClicked);
//  - when the popup asks for it ("Open in window", or the popup deferring to a
//    window that is already open).
// There is at most one such window: its id is kept in storage.session (memory
// only) and the window is focused instead of opening another.
globalThis.importScripts?.('clipboard_clear.js'); // Chrome; Firefox lists it in manifest background.scripts
const ext = globalThis.browser ?? globalThis.chrome;
const WINDOW_PAGE = 'popup.html?window';
const SIZE = { width: 420, height: 640 };

async function existingWindow() {
  const { windowId } = await ext.storage.session.get('windowId');
  if (typeof windowId !== 'number') return null;
  try {
    return await ext.windows.get(windowId);
  } catch {
    await ext.storage.session.remove('windowId');
    return null;
  }
}

let opening = null; // one at a time, so two quick clicks never make two windows

/** Focuses the Vauleto window, or opens it (unless onlyIfOpen). Resolves its id or null. */
function openWindow({ onlyIfOpen = false } = {}) {
  if (opening) return opening;
  opening = (async () => {
    const w = await existingWindow();
    if (w) {
      await ext.windows.update(w.id, { focused: true, ...(w.state === 'minimized' ? { state: 'normal' } : {}) });
      return w.id;
    }
    if (onlyIfOpen) return null;
    const created = await ext.windows.create({ url: ext.runtime.getURL(WINDOW_PAGE), type: 'popup', focused: true, ...SIZE });
    await ext.storage.session.set({ windowId: created.id });
    return created.id;
  })().finally(() => { opening = null; });
  return opening;
}

/** "Open as window": the toolbar button opens the window instead of the popup. */
async function applyActionMode() {
  const { openAsWindow } = await ext.storage.local.get('openAsWindow');
  await ext.action.setPopup({ popup: openAsWindow ? '' : 'popup.html' });
}

ext.action.onClicked.addListener(() => { openWindow().catch(() => {}); });
ext.windows.onRemoved.addListener(async (id) => {
  const { windowId } = await ext.storage.session.get('windowId');
  if (windowId === id) await ext.storage.session.remove('windowId');
});
ext.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (sender.id !== ext.runtime.id || msg?.type !== 'vauleto-window') return undefined;
  openWindow({ onlyIfOpen: msg.onlyIfOpen === true })
    .then((id) => sendResponse({ id }), (e) => sendResponse({ error: String(e?.message || e) }));
  return true; // answers asynchronously
});
ext.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && 'openAsWindow' in changes) applyActionMode().catch(() => {});
});
ext.runtime.onStartup.addListener(() => { applyActionMode().catch(() => {}); });
ext.runtime.onInstalled.addListener(() => { applyActionMode().catch(() => {}); });
