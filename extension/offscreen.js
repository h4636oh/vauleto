// Chrome offscreen document (see clipboard_clear.js): clears the clipboard on
// request. An offscreen page never has focus, so navigator.clipboard is not
// available; a copy command whose copy event supplies an empty string is.
const ext = globalThis.browser ?? globalThis.chrome;

ext.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (sender.id !== ext.runtime.id || msg?.type !== 'vauleto-clipboard-clear-now') return undefined;
  const onCopy = (e) => { e.clipboardData.setData('text/plain', ''); e.preventDefault(); };
  document.addEventListener('copy', onCopy);
  let ok = false;
  try { ok = document.execCommand('copy'); } catch { ok = false; } finally { document.removeEventListener('copy', onCopy); }
  sendResponse({ ok });
  return undefined;
});
