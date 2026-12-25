# Vauleto Link (browser extension)

Copy document fields from the Vauleto app on your Android phone into your
computer's browser, over your own Wi-Fi. End-to-end encrypted, no servers, no
accounts, no analytics, no remote code. One codebase for Chrome (≥ 133) and
Firefox (≥ 130); both need WebCrypto X25519.

Permissions: `storage` (the pairing only, never values) and `clipboardWrite`.
(Opening the pop-out window needs no permission.)
No host permissions: discovery uses plain `fetch` to LAN addresses and to the
phone's `.local` name, readable because the phone sends a CORS header to
extension origins.

The popup looks like the app: the Vauleto colours (light/dark with the
system, scrollbars included), the Outfit font (bundled in `fonts/`, SIL Open Font License 1.1, see
`fonts/OFL.txt`; nothing is loaded from the web), 20 px cards, pill buttons
and Lucide icons (ISC licence).

## Install for development

**Chrome / Edge / Brave**

1. Open `chrome://extensions`, turn on *Developer mode*.
2. *Load unpacked* → choose this `extension/` folder.
3. Pin the Vauleto icon.

**Firefox**

1. Open `about:debugging#/runtime/this-firefox`.
2. *Load Temporary Add-on…* → choose `extension/manifest.json`.
   Temporary add-ons are removed when Firefox quits. For a permanent install
   the zip must be signed by Mozilla (submit it to addons.mozilla.org, listed
   or unlisted/self-distributed), or use Firefox Developer Edition / Nightly
   with `xpinstall.signatures.required = false`.

## Use

1. On the phone: Vauleto → Settings → *Browser link*, turn it on.
2. In the browser: click the icon → *Pair with phone*. A QR code appears.
3. On the phone: tap *Pair a browser* and scan the code (or pick a picture of
   it). That's all: the popup finds the phone on your Wi-Fi by itself and
   connects — no further step on either side (scanning is the approval).
4. Search, expand a document, click a field: it is copied and a toast
   confirms. Values pushed from the phone ("Send to computer") are copied
   too while the popup is open.
5. Scans (photos and PDFs) are listed under each document with their size.
   Photos: *Copy* (put on the clipboard as PNG; JPEGs are converted) or
   *Download*. PDFs: *Download*. Big files show progress. If the image
   clipboard is not available (older Firefox), *Copy* downloads instead.
   Scans sent from the phone appear at the top of the popup with the same
   actions.

Finding the phone: the popup races the phone's last address, its mDNS name
(`<label>-<random>.local`, derived from the pairing secret, answered only by
your phone), and a timing trick that spots which subnet the computer is on
(its router refuses a probe within milliseconds) before sweeping just that
/24; slow rounds over common subnets remain as a fallback. The phone answers
only probes that prove they hold this browser's pairing secret; to anyone
else it stays silent. Details and the networks where this can fail are in
`PROTOCOL.md` section 2. If it cannot find the phone, open *Can't find your
phone?* in the popup and type the address shown on the phone under *Browser
link › Having trouble?*.

**More room: the pop-out window.** The *Open in window* button (↗, in the popup header) opens the
same UI in its own window (420 × 640 to start, resize at will). It uses the
space: a wide list, field names and file names never cut short, fields in
columns and scans as tiles with thumbnails (*Preview* fetches a photo; the
thumbnail is dropped on disconnect). There is only ever one such window:
opening it again focuses it, and while it is open the toolbar popup just
brings it to the front, so only one page at a time is connected to the phone.
*Open as window* in the ⋯ menu (off by default) makes the toolbar button open
the window directly. A value pushed from the phone while the window is in the
background is copied as soon as you click the window (the clipboard only takes
writes from a focused page).

The address is remembered; the popup reconnects by itself when you open it
(usually in well under a second). The phone shows "<browser> connected" with
*Disconnect*; for browsers on shared computers turn on *Ask before
connecting* for that browser on the phone to get an Allow prompt each time.
*Unpair* is in the ⋯ menu.

When Vauleto locks on the phone, the popup says *Phone locked* and reconnects
by itself as soon as you unlock it again.

### Use while locked (optional)

Per browser, on the phone: *Browser link › (the browser) › Use while locked*.
You read a warning, choose a PIN for that browser (6+ digits, or letters too),
pick how long it stays on (1 day, 7 days, 30 days or Never) and confirm with
your fingerprint. From then on, when Vauleto is locked, the popup asks for
the PIN (type it on your keyboard, Enter unlocks; the eye shows what you
typed); with the right PIN it works as usual. *Remember on this browser* (until
you close the browser, 1 day, 7 days, or until access ends) skips the PIN
next time: the phone issues a random ticket, never the PIN. Each use while
locked shows a notification on the phone and is listed under *Access while
locked*. 5 wrong PINs turn it off; so do the expiry, removing the browser,
and *Stop all access while locked*. While it is on, the phone shows an
ongoing "Vauleto Link is on" notification with *Stop*; closing Vauleto from
Recents also stops it until the next unlock. How the PIN protects the key,
and what an attacker can and cannot do, is in `PROTOCOL.md` section 9.

## Build store packages

```sh
./build.sh          # -> dist/vauleto-link-<version>-chrome.zip and -firefox.zip
```

The two zips have the same content (manifest works in both browsers).

## Tests

```sh
extension/test/run_all.sh                          # everything below (from the app root;
                                                   # VAULETO_CHROME_E2E=1 adds headless Chrome)
node test/qr_test.mjs                              # QR encoder, decoded by zbarimg
node test/discovery_test.mjs                       # discovery race (known / mDNS / subnet timing / fallback),
                                                   # bounds, proof checks (fake network with timings)
flutter test test/link_crypto_test.dart test/link_e2e_test.dart   # from the app root:
                                                   # crypto vectors + this module vs the real Dart server
flutter test test/link_escrow_test.dart test/link_locked_e2e_test.dart  # "Use while locked": key escrow
                                                   # (fake Keystore) + test/locked_e2e.mjs vs the real server
VAULETO_CHROME_E2E=1 flutter test test/link_e2e_test.dart          # + real popup in headless Chrome: finds the phone
                                                   # by discovery and pairs with nothing typed
node test/chrome_check.mjs                         # popup loads in Chrome, look and scrollbars, pop-out
                                                   # window (one only, popup defers), QR decodes
npx --yes web-ext lint --source-dir . --ignore-files "test/**" "dist/**" build.sh "*.md"
node test/make_icons.mjs                           # regenerate icons/
VAULETO_MDNS_IMAGE=debian:stable-slim test/mdns_resolver_check.sh  # opt-in: phone's mDNS responder (in a
                                                   # container) vs this computer's real resolver and Chrome
```

## Files

- `manifest.json` – Manifest V3 for Chrome and Firefox.
- `popup.html`, `popup.css`, `popup.js` – the UI (popup, and the pop-out
  window as `popup.html?window`).
- `background.js` – opens/focuses the pop-out window and applies *Open as
  window*; holds no keys, values or connection.
- `src/protocol.js` – pairing, handshake and encrypted framing (see
  `PROTOCOL.md`). Shared with the Node tests.
- `src/qr.js` – self-written QR encoder (byte mode, level M, versions 1–20).
- `fonts/` – Outfit (variable TTF) and its licence.
- `icons/` – the Vauleto mark (`icon.svg`) and toolbar PNGs.
- `test/` – tests and tools; not packaged.

## Privacy and limits

- Downloads use a temporary blob: link and `<a download>`, so no `downloads`
  permission is needed; file bytes are never stored by the extension and the
  link is revoked after 60 s or when the popup closes. There is no "Open in a
  tab": the blob dies with the popup, so download and open the file instead.
  In the pop-out window, photos you preview or fetch show as thumbnails
  (blob: URLs in memory, revoked on disconnect or when the window closes).
- The extension stores only the pairing (its key pair, the pairing secret,
  the browser name), the phone's last few addresses and, if you chose to be
  remembered for "Use while locked", a phone-issued ticket (in
  `storage.session`, or in `storage.local` encrypted under a non-extractable
  key in IndexedDB). Never the PIN. Someone who copies the browser profile
  can use a remembered ticket until it expires; the phone shows every use. Field values are kept in
  memory only while the popup is open. The pop-out window's id is kept in
  `storage.session` (memory only), and *Open as window* in `storage.local`.
- Clipboard auto-clear after 30 s is best effort: it runs only while the popup
  (or window) stays open and focused (the popup closes when you click into a page, and the
  extension has no permission to read the clipboard to check what is there).
  Clipboard history tools may keep copies.
- See `PROTOCOL.md` for security properties and limits.
