<p align="center">
  <img src="docs/logo.png" alt="Vauleto" width="640">
</p>

<p align="center"><b>Your IDs and papers in one place, encrypted on your Android phone.</b><br>
No account. No cloud. No tracking.</p>

<p align="center">
  <a href="https://github.com/h4636oh/vauleto/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/h4636oh/vauleto?include_prereleases&sort=semver"></a>
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/github/license/h4636oh/vauleto"></a>
  <img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&logoColor=white">
</p>

<p align="center"><a href="https://h4636oh.com/vauleto/"><b>h4636oh.com/vauleto</b></a></p>

> **Beta.** Vauleto 0.1.0 is a beta and has not had an independent security audit.
> Keep a backup (Settings › Backup and restore).

| Your documents | A scanned card | Scan and pick fields | Edit |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/home.png" width="200" alt="Document list"> | <img src="docs/screenshots/detail.png" width="200" alt="A driving licence with its scan"> | <img src="docs/screenshots/scan-picker.png" width="200" alt="Picking fields from a scanned card"> | <img src="docs/screenshots/edit.png" width="200" alt="Editing a document"> |
| **Browser link** | **Lock screen** | **Dark theme** | **Dark theme** |
| <img src="docs/screenshots/browser-link.png" width="200" alt="Browser link"> | <img src="docs/screenshots/lock.png" width="200" alt="Lock screen"> | <img src="docs/screenshots/home-dark.png" width="200" alt="Document list, dark"> | <img src="docs/screenshots/detail-dark.png" width="200" alt="A driving licence, dark"> |

<sub>Screenshots use made-up demo data.</sub>

## Features

- **Scan to add.** Take a photo or import an image or PDF. The text is read on
  the phone, and names, numbers and dates fill in. Passport and ID card
  machine-readable zones, QR codes and licence barcodes are read too.
- **Find and copy.** Search everything, filter by person or tag, and copy a
  number with a tap. The clipboard is cleared after 30 seconds.
- **Share only what's needed.** Pick the fields and pages to send, black out
  numbers on a scan, or export a PDF.
- **Expiry reminders** before a document runs out.
- **Present mode.** Show one document at a counter. Leaving it needs you to
  unlock.
- **Encrypted backups** protected by a password, by hand or automatically
  to a folder.
- **Browser link (optional).** Send fields from the phone to Chrome or
  Firefox on your computer over your own Wi-Fi.

## Privacy and security

- Every document is encrypted with AES-256-GCM. The key is kept in the
  Android Keystore and opens only through Vauleto's own fingerprint or
  screen-lock prompt, once per unlock (Android 11+).
- Nothing leaves the phone unless you share or back it up. There is no
  account, server, analytics or ads.
- Backups use Argon2id and AES-256-GCM. Android's cloud backup is off for
  the app.
- Screenshots and the recent-apps preview are blocked.
- Browser link works only on your local network and is end-to-end encrypted
  (X25519 + AES-256-GCM). See [the protocol](extension/PROTOCOL.md).

Scanning uses Google ML Kit, which runs on the phone. Some features need
Google Play services. Details and limits are in [PRIVACY.md](PRIVACY.md).

## Install

### Android app

1. From the [latest release](https://github.com/h4636oh/vauleto/releases),
   download `vauleto-<version>-arm64-v8a.apk`. That suits almost every phone.
   If you are unsure, take the `universal` one.
2. Optionally check it against `SHA256SUMS.txt`:
   ```sh
   sha256sum -c SHA256SUMS.txt --ignore-missing
   ```
3. Open the APK on your phone and allow the install.

Updates install over the old version and keep your documents. To get them
automatically, add this repository to
[Obtainium](https://github.com/ImranR98/Obtainium).

### Browser extension

**Firefox:** open `vauleto-link-<version>-firefox-signed.xpi` from the
latest release and click **Add**.

**Chrome, Edge, Brave:** the extension isn't in the Chrome Web Store, so it is
installed in developer mode:

1. Download `vauleto-link-<version>-chrome.zip` and unzip it to a folder you
   will keep.
2. Open `chrome://extensions` and turn on **Developer mode**.
3. Click **Load unpacked** and choose the folder.

To update, unzip the new version over the same folder and click reload on
the extension's card.

### Pair the browser

1. On the phone: **Settings › Browser link**, turn it on.
2. In the browser: click the Vauleto icon › **Pair with phone**.
3. On the phone: tap **Pair a new browser** and scan the code.

The phone and computer need to be on the same Wi-Fi. More help is in
[extension/README.md](extension/README.md).

## Build from source

Needs Flutter 3.47 (stable), the Android SDK and JDK 17 or newer.

```sh
cd app
flutter pub get
flutter test
flutter build apk --release
bash ../extension/build.sh        # browser extension zips
```

Release builds need a signing key. See
[`app/android/key.properties.example`](app/android/key.properties.example) and
[RELEASING.md](RELEASING.md).

## Bugs and ideas

Open an [issue](https://github.com/h4636oh/vauleto/issues/new/choose). For a
bug, attach the error log from **Settings › Error log › Share log**. Never
attach real documents. Report security problems privately through
[GitHub security advisories](https://github.com/h4636oh/vauleto/security/advisories/new).

## License

[GNU GPL v3.0](LICENSE). The fonts Outfit and Fira Code are under the SIL Open
Font License. The Vauleto wordmark is artwork made from *Zing Script Rust* by
Fontfabric; the font itself is not included.
