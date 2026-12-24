# Vauleto Link (browser extension)

Copy document fields from the Vauleto app on your Android phone into your
computer's browser, over your own Wi-Fi. End-to-end encrypted, no servers, no
accounts, no analytics, no remote code. One codebase for Chrome (≥ 133) and
Firefox (≥ 130); both need WebCrypto X25519.

Permissions: `storage` (the pairing only, never values) and `clipboardWrite`.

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

1. In the browser: click the icon → *Pair with phone*. A QR code appears.
2. On the phone: Vauleto → Settings → *Browser link* → *Pair a browser*, scan
   the code (or pick a picture of it). Turn *Allow browser connections* on.
3. Type the address the phone shows (e.g. `192.168.1.23:47123`) into the
   popup and press *Connect*. Tap *Allow* on the phone.
4. Search, expand a document, click a field: it is copied and a toast
   confirms. Values pushed from the phone ("Send to computer") are copied
   too while the popup is open.
5. Scans (photos and PDFs) are listed under each document with their size.
   Photos: *Copy* (put on the clipboard as PNG; JPEGs are converted) or
   *Download*. PDFs: *Download*. Big files show progress. If the image
   clipboard is not available (older Firefox), *Copy* downloads instead.
   Scans sent from the phone appear at the top of the popup with the same
   actions.

The address is remembered; the popup reconnects when you open it. Each
connection must be allowed on the phone (or tick "Don't ask again until
Vauleto locks"). *Unpair* is in the ⋯ menu.

## Build store packages

```sh
./build.sh          # -> dist/vauleto-link-<version>-chrome.zip and -firefox.zip
```

The two zips have the same content (manifest works in both browsers).

## Tests

```sh
node test/qr_test.mjs                              # QR encoder, decoded by zbarimg
flutter test test/link_crypto_test.dart test/link_e2e_test.dart   # from the app root:
                                                   # crypto vectors + this module vs the real Dart server
VAULETO_CHROME_E2E=1 flutter test test/link_e2e_test.dart          # + real popup in headless Chrome
node test/chrome_check.mjs                         # popup loads in Chrome, QR decodes
npx --yes web-ext lint --source-dir . --ignore-files "test/**" "dist/**" build.sh "*.md"
node test/make_icons.mjs                           # regenerate icons/
```

## Files

- `manifest.json` – Manifest V3 for Chrome and Firefox.
- `popup.html`, `popup.css`, `popup.js` – the UI.
- `src/protocol.js` – pairing, handshake and encrypted framing (see
  `PROTOCOL.md`). Shared with the Node tests.
- `src/qr.js` – self-written QR encoder (byte mode, level M, versions 1–20).
- `test/` – tests and tools; not packaged.

## Privacy and limits

- Downloads use a temporary blob: link and `<a download>`, so no `downloads`
  permission is needed; file bytes are never stored by the extension and the
  link is revoked after 60 s or when the popup closes. There is no "Open in a
  tab": the blob dies with the popup, so download and open the file instead.
- The extension stores only the pairing (its key pair, the pairing secret,
  the browser name) and the last phone address. Field values are kept in
  memory only while the popup is open.
- Clipboard auto-clear after 30 s is best effort: it runs only while the popup
  stays open and focused (the popup closes when you click into a page, and the
  extension has no permission to read the clipboard to check what is there).
  Clipboard history tools may keep copies.
- See `PROTOCOL.md` for security properties and limits.
