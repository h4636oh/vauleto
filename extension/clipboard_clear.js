// Vauleto Link: clears the clipboard 30 s after the popup copied a value.
// Loaded into the background (Chrome service worker: importScripts from
// background.js; Firefox event page: listed before background.js in the
// manifest), so the clear happens even after the popup has closed, which it
// does as soon as you click into a page to paste.
//
// The popup sends {type: 'vauleto-clipboard-arm'} after each copy; that
// (re)starts one alarm (alarms survive the background going to sleep). When it
// fires the clipboard is overwritten with an empty string:
//  - Chrome: a background service worker has no clipboard, so an offscreen
//    document (reason CLIPBOARD) does the write and is closed again.
//  - Firefox: the event page is a document and may write with the
//    clipboardWrite permission.
// The clear is unconditional: checking that the clipboard still holds our value
// would need the clipboardRead permission ("read data you copy and paste"),
// which this extension does not ask for. So something you copied yourself
// within the 30 s is cleared too; the toast says when the clear happens.
(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const ALARM = 'vauleto-clipboard-clear';
  const OFFSCREEN = 'offscreen.html';

  /** Firefox (and any background that is a document): write here. */
  async function clearHere() {
    try {
      await navigator.clipboard.writeText('');
      return;
    } catch { /* fall back to a copy command */ }
    const onCopy = (e) => { e.clipboardData.setData('text/plain', ''); e.preventDefault(); };
    document.addEventListener('copy', onCopy);
    try { document.execCommand('copy'); } finally { document.removeEventListener('copy', onCopy); }
  }

  /** Chrome: write from a short-lived offscreen document. */
  async function clearOffscreen() {
    if (!(await ext.offscreen.hasDocument())) {
      await ext.offscreen.createDocument({
        url: OFFSCREEN, reasons: ['CLIPBOARD'], justification: 'Clear a value Vauleto copied, 30 seconds later',
      });
    }
    try {
      await ext.runtime.sendMessage({ type: 'vauleto-clipboard-clear-now' });
    } finally {
      await ext.offscreen.closeDocument().catch(() => {});
    }
  }

  const clearNow = () => (ext.offscreen ? clearOffscreen() : clearHere());
  const canClear = Boolean(ext?.alarms && (ext.offscreen || globalThis.document));

  ext.alarms?.onAlarm.addListener((alarm) => {
    if (alarm.name === ALARM) clearNow().catch(() => {});
  });
  ext.runtime.onMessage.addListener((msg, sender, sendResponse) => {
    if (sender.id !== ext.runtime.id || msg?.type !== 'vauleto-clipboard-arm') return undefined;
    if (!canClear) {
      sendResponse({ armed: false });
      return undefined;
    }
    // delayMs is the popup's 30 s (tests pass less; browsers raise packed
    // extensions' alarms to their 30 s minimum).
    const delay = Math.max(1000, Number(msg.delayMs) || 30000);
    ext.alarms.create(ALARM, { when: Date.now() + delay })
      .then(() => sendResponse({ armed: true }), () => sendResponse({ armed: false }));
    return true; // answers asynchronously
  });
})();
